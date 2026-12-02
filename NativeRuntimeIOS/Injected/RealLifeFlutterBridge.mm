#import "RealLifeFlutterBridge.h"
#import "RealLifeCefOverlay.h"
#import <objc/message.h>
#import <objc/runtime.h>

#include <cstdio>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>

#include "GTAIOSMappedEngine.h"
#include "GTAIOSStaticHooks.h"
#include "SampIOSSession.h"

namespace {

std::string jsonEscape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 16);
    for (unsigned char c : s) {
        switch (c) {
            case '"':  out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b";  break;
            case '\f': out += "\\f";  break;
            case '\n': out += "\\n";  break;
            case '\r': out += "\\r";  break;
            case '\t': out += "\\t";  break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
        }
    }
    return out;
}

const char* phaseName(zonaapple::SampPhase phase) {
    using P = zonaapple::SampPhase;
    switch (phase) {
        case P::Idle: return "idle";
        case P::Connecting: return "connecting";
        case P::Authenticated: return "authenticated";
        case P::JoinSent: return "join_sent";
        case P::InitGameReceived: return "init_game";
        case P::ClassRequested: return "class_requested";
        case P::SpawnRequested: return "spawn_requested";
        case P::GameplayActive: return "gameplay_active";
        case P::ConnectionFailed: return "connection_failed";
        case P::ServerFull: return "server_full";
        case P::Banned: return "banned";
        case P::InvalidPassword: return "invalid_password";
        case P::Disconnected: return "disconnected";
        case P::Stopped: return "stopped";
    }
    return "idle";
}

struct FlutterSampHandle {
    std::unique_ptr<zonaapple::SampIOSSession> session;
    std::mutex queueMutex;
    std::deque<std::string> eventQueue;
    std::string gameDataDir;

    void pushEvent(std::string json) {
        std::lock_guard<std::mutex> lock(queueMutex);
        if (eventQueue.size() >= 256) eventQueue.pop_front();
        eventQueue.push_back(std::move(json));
    }

    void handleIncomingCefPacket(const std::vector<uint8_t>& payload) {
        if (payload.size() < 5) return;
        // Support UTF-8 JSON command envelopes over packet 220 (e.g. {"cmd":"create","id":9401,"url":"..."}).
        std::string raw(reinterpret_cast<const char*>(payload.data() + 1), payload.size() - 1);
        // Strip optional 4-byte little-endian length prefix if present
        if (payload.size() >= 6) {
            uint32_t prefLen = static_cast<uint32_t>(payload[1]) |
                               (static_cast<uint32_t>(payload[2]) << 8) |
                               (static_cast<uint32_t>(payload[3]) << 16) |
                               (static_cast<uint32_t>(payload[4]) << 24);
            if (prefLen == payload.size() - 5) {
                raw.assign(reinterpret_cast<const char*>(payload.data() + 5), prefLen);
            }
        }
        pushEvent("{\"type\":\"cef\",\"payload\":\"" + jsonEscape(raw) + "\"}");

        @autoreleasepool {
            NSData *data = [NSData dataWithBytes:raw.data() length:raw.size()];
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:NSDictionary.class]) {
                NSDictionary *d = (NSDictionary *)obj;
                NSString *cmd = [d[@"cmd"] isKindOfClass:NSString.class] ? d[@"cmd"] : @"";
                NSInteger bid = [d[@"id"] respondsToSelector:@selector(integerValue)] ? [d[@"id"] integerValue] : 9401;
                if ([cmd isEqualToString:@"create"]) {
                    NSString *url = [d[@"url"] isKindOfClass:NSString.class] ? d[@"url"] : @"";
                    BOOL focused = d[@"focused"] ? [d[@"focused"] boolValue] : YES;
                    BOOL hidden = d[@"hidden"] ? [d[@"hidden"] boolValue] : NO;
                    [[RealLifeCefOverlay shared] createBrowser:bid url:url focused:focused hidden:hidden inWindow:nil];
                } else if ([cmd isEqualToString:@"destroy"]) {
                    [[RealLifeCefOverlay shared] destroyBrowser:bid];
                } else if ([cmd isEqualToString:@"hide"]) {
                    [[RealLifeCefOverlay shared] setBrowserHidden:bid hidden:YES];
                } else if ([cmd isEqualToString:@"show"]) {
                    [[RealLifeCefOverlay shared] setBrowserHidden:bid hidden:NO];
                } else if ([cmd isEqualToString:@"emit"]) {
                    NSString *ev = [d[@"event"] isKindOfClass:NSString.class] ? d[@"event"] : @"";
                    NSString *argsJson = [d[@"args"] isKindOfClass:NSString.class] ? d[@"args"] : @"[]";
                    [[RealLifeCefOverlay shared] emitToBrowser:bid eventName:ev argsJson:argsJson];
                }
            }
        }
    }
};

static std::string hexString(const uint8_t* data, size_t len) {
    static const char* kHex = "0123456789ABCDEF";
    const size_t capped = len > 512 ? 512 : len;
    std::string out;
    out.reserve(capped * 2);
    for (size_t i = 0; i < capped; ++i) {
        out.push_back(kHex[(data[i] >> 4) & 0xF]);
        out.push_back(kHex[data[i] & 0xF]);
    }
    return out;
}

} // namespace

@interface RealLifeFlutterBridge ()
@property(nonatomic, strong) id flutterEngine;
@property(nonatomic, strong) UIViewController *flutterVC;
@property(nonatomic, assign) BOOL mounted;
@end

@implementation RealLifeFlutterBridge

+ (instancetype)shared {
    static RealLifeFlutterBridge *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [RealLifeFlutterBridge new]; });
    return instance;
}

- (BOOL)isFlutterOverlayAvailable {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary ?: @{};
    if (info[@"RLEnableFlutterUI"] && ![info[@"RLEnableFlutterUI"] boolValue]) {
        return NO;
    }
    Class engineCls = NSClassFromString(@"FlutterEngine");
    Class vcCls = NSClassFromString(@"FlutterViewController");
    if (!engineCls || !vcCls) return NO;
    // Verify custom Real Life App.framework is bundled (not just Rockstar's empty stub)
    NSString *marker = [NSBundle.mainBundle pathForResource:@"RLFlutterEnabled" ofType:@"flag"];
    return marker != nil || [info[@"RLEnableFlutterUI"] boolValue];
}

- (BOOL)mountOverlayInWindow:(UIWindow *)window {
    if (self.mounted) return YES;
    if (![self isFlutterOverlayAvailable] || !window) return NO;

    Class engineCls = NSClassFromString(@"FlutterEngine");
    Class vcCls = NSClassFromString(@"FlutterViewController");
    if (!engineCls || !vcCls) return NO;

    // Create FlutterEngine("reallife_overlay") and run default entrypoint
    id engine = ((id(*)(id, SEL, NSString*))objc_msgSend)([engineCls alloc], sel_registerName("initWithName:"), @"reallife_overlay");
    if (!engine) return NO;
    ((BOOL(*)(id, SEL))objc_msgSend)(engine, sel_registerName("run"));

    UIViewController *vc = ((id(*)(id, SEL, id, NSString*, NSBundle*))objc_msgSend)(
        [vcCls alloc], sel_registerName("initWithEngine:nibName:bundle:"), engine, nil, nil);
    if (!vc) return NO;

    vc.view.frame = window.bounds;
    vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    vc.view.opaque = NO;
    vc.view.backgroundColor = UIColor.clearColor;
    if ([vc respondsToSelector:sel_registerName("setViewOpaque:")]) {
        ((void(*)(id, SEL, BOOL))objc_msgSend)(vc, sel_registerName("setViewOpaque:"), NO);
    }

    [window addSubview:vc.view];
    self.flutterEngine = engine;
    self.flutterVC = vc;
    self.mounted = YES;
    return YES;
}

- (void)setOverlayInteractive:(BOOL)interactive {
    if (self.flutterVC) {
        self.flutterVC.view.userInteractionEnabled = interactive;
    }
}

@end

// ============================================================================
// C FFI Exports for Flutter (RealLifeCrossPlatform/flutter_app/lib/ffi/samp_bindings.dart)
// ============================================================================
extern "C" {

const char* samp_core_version(void) {
    return "Real Life iOS GTA-Host 1.0.0 (SA-MP 0.3.7-R4 + Vehicles/Objects/CEF/253/254 + W^X Hooks)";
}

void* samp_create(const char* game_data_dir) {
    auto* h = new FlutterSampHandle();
    h->session = std::make_unique<zonaapple::SampIOSSession>();
    h->gameDataDir = game_data_dir ? game_data_dir : "";

    // Forward WKWebView window.cef.emit(...) back to open.mp server over Packet 220
    [[RealLifeCefOverlay shared] setEventHandler:^(NSInteger browserId, NSString *eventName, NSArray *args) {
        NSDictionary *pkt = @{ @"browserId": @(browserId), @"event": eventName ?: @"", @"args": args ?: @[] };
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:pkt options:0 error:nil];
        if (jsonData && h->session && h->session->running()) {
            std::string str(reinterpret_cast<const char*>(jsonData.bytes), jsonData.length);
            h->session->sendCefEvent(str);
        }
    }];

    h->session->setChatCallback([h](const zonaapple::SampChatMessage& msg) {
        std::ostringstream oss;
        oss << "{\"type\":\"chat\",\"rgba\":" << msg.rgbaColor
            << ",\"text\":\"" << jsonEscape(msg.text) << "\"}";
        h->pushEvent(oss.str());
    });

    h->session->setDialogCallback([h](const zonaapple::SampDialog& dlg) {
        std::ostringstream oss;
        oss << "{\"type\":\"dialog_show\",\"id\":" << dlg.id
            << ",\"style\":" << static_cast<int>(dlg.style)
            << ",\"title\":\"" << jsonEscape(dlg.title)
            << "\",\"button1\":\"" << jsonEscape(dlg.button1)
            << "\",\"button2\":\"" << jsonEscape(dlg.button2)
            << "\",\"info\":\"" << jsonEscape(dlg.info) << "\"}";
        h->pushEvent(oss.str());
    });

    h->session->setCustomPacketCallback([h](const zonaapple::SampCustomPacket& pkt) {
        if (pkt.packetId == 220) {
            h->handleIncomingCefPacket(pkt.payload);
        } else if (pkt.packetId == 253) {
            h->pushEvent("{\"type\":\"zonedome\",\"hex\":\"" + hexString(pkt.payload.data(), pkt.payload.size()) + "\"}");
        } else if (pkt.packetId == 254) {
            h->pushEvent("{\"type\":\"clothes\",\"hex\":\"" + hexString(pkt.payload.data(), pkt.payload.size()) + "\"}");
        }
    });

    return h;
}

void samp_destroy(void* handle) {
    if (!handle) return;
    auto* h = static_cast<FlutterSampHandle*>(handle);
    [[RealLifeCefOverlay shared] destroyAllBrowsers];
    if (h->session) h->session->stop();
    delete h;
}

bool samp_connect(void* handle, const char* host, uint16_t port, const char* nickname, const char* password) {
    if (!handle || !host || !nickname) return false;
    auto* h = static_cast<FlutterSampHandle*>(handle);
    return h->session->start(
        host,
        port,
        nickname,
        password ? password : "",
        [h](const zonaapple::SampStatus& st) {
            std::ostringstream oss;
            oss << "{\"type\":\"status\",\"phase\":\"" << phaseName(st.phase)
                << "\",\"message\":\"" << jsonEscape(st.message)
                << "\",\"connected\":" << (st.transportConnected ? "true" : "false")
                << ",\"spawned\":" << (st.localSpawned ? "true" : "false")
                << ",\"ping\":" << st.ping
                << ",\"remotePlayers\":" << st.remotePlayers
                << ",\"vehicles\":" << st.vehicles
                << ",\"objects\":" << st.objects << "}";
            h->pushEvent(oss.str());
        });
}

void samp_disconnect(void* handle) {
    if (!handle) return;
    auto* h = static_cast<FlutterSampHandle*>(handle);
    [[RealLifeCefOverlay shared] destroyAllBrowsers];
    h->session->stop();
}

bool samp_is_running(void* handle) {
    if (!handle) return false;
    return static_cast<FlutterSampHandle*>(handle)->session->running();
}

void samp_tick(void* handle) {
    (void)handle; // SampIOSSession runs its own RakNet thread & marshals GTA calls onto main queue.
}

bool samp_send_chat(void* handle, const char* text) {
    if (!handle || !text) return false;
    return static_cast<FlutterSampHandle*>(handle)->session->sendChatOrCommand(text);
}

bool samp_send_command(void* handle, const char* cmd) {
    if (!handle || !cmd) return false;
    std::string s(cmd);
    if (!s.empty() && s[0] != '/') s.insert(s.begin(), '/');
    return static_cast<FlutterSampHandle*>(handle)->session->sendChatOrCommand(s);
}

bool samp_send_dialog_response(void* handle, int16_t dialog_id, uint8_t button_id, int16_t list_item, const char* input_text) {
    if (!handle) return false;
    return static_cast<FlutterSampHandle*>(handle)->session->sendDialogResponse(
        dialog_id, button_id, list_item, input_text ? input_text : "");
}

bool samp_request_spawn(void* handle) {
    if (!handle) return false;
    return static_cast<FlutterSampHandle*>(handle)->session->requestSpawn();
}

bool samp_request_scoreboard(void* handle) {
    if (!handle) return false;
    return static_cast<FlutterSampHandle*>(handle)->session->sendChatOrCommand("/id");
}

bool samp_send_cef_event(void* handle, const char* payload) {
    if (!handle || !payload) return false;
    return static_cast<FlutterSampHandle*>(handle)->session->sendCefEvent(payload);
}

bool samp_select_weapon(void* handle, uint8_t weapon_id) {
    (void)handle;
    dispatch_async(dispatch_get_main_queue(), ^{
        auto& eng = zonaapple::GTAIOSMappedEngine::shared();
        if (void* ped = eng.findPlayerPed(-1)) {
            eng.setCurrentWeapon(ped, static_cast<int>(weapon_id));
        }
    });
    return true;
}

bool samp_toggle_vehicle_lock(void* handle) {
    if (!handle) return false;
    return static_cast<FlutterSampHandle*>(handle)->session->sendChatOrCommand("/lock");
}

bool samp_enter_as_passenger(void* handle) {
    (void)handle;
    return true;
}

int32_t samp_poll_event_json(void* handle, char* out_buf, int32_t cap) {
    if (!handle || !out_buf || cap <= 1) return 0;
    auto* h = static_cast<FlutterSampHandle*>(handle);
    std::string ev;
    {
        std::lock_guard<std::mutex> lock(h->queueMutex);
        if (h->eventQueue.empty()) return 0;
        ev = std::move(h->eventQueue.front());
        h->eventQueue.pop_front();
    }
    const int32_t n = static_cast<int32_t>(ev.size() < static_cast<size_t>(cap - 1) ? ev.size() : static_cast<size_t>(cap - 1));
    std::memcpy(out_buf, ev.data(), static_cast<size_t>(n));
    out_buf[n] = '\0';
    return n;
}

} // extern "C"
