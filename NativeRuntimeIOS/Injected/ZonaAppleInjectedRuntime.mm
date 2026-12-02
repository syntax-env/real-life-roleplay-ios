#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>

#import "ZonaAppleDataSync.h"
#import "ZonaApplePathRedirect.h"
#import "RealLifeCefOverlay.h"
#import "OmpCefClient.h"
#import "RealLifeFlutterBridge.h"
#include "SampIOSSession.h"
#include "GTAIOSBridge.h"
#include "GTAIOSMappedEngine.h"

static NSString * const RLNicknameKey = @"RealLifeRP.nickname";
static NSString * const RLCustomAPIURLKey = @"RealLifeRP.apiBaseURL";
static NSString * const RLCustomServerKey = @"RealLifeRP.serverAddr";
static const NSUInteger kMaxChatLines = 80;

static NSDictionary *RLConfig(void) {
    static NSDictionary *config;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:@"ZonaAppleRuntime" withExtension:@"json"];
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        config = [json isKindOfClass:NSDictionary.class] ? json : @{};
    });
    return config;
}
static NSString *RLString(NSString *key, NSString *fallback) {
    id value = RLConfig()[key];
    return [value isKindOfClass:NSString.class] && [value length] ? value : fallback;
}
static NSInteger RLInteger(NSString *key, NSInteger fallback) {
    id value = RLConfig()[key];
    return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : fallback;
}
static NSString *RLAPIBase(void) {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:RLCustomAPIURLKey];
    if (saved.length > 0) return saved;
    return RLString(@"api_base_url", @"http://192.168.100.210:3332");
}
static NSString *RLServerHost(void) { return RLString(@"server_host", @"192.168.100.210"); }
static NSInteger RLServerPort(void) { return RLInteger(@"server_port", 7777); }

static NSString *RLDecodeSampString(const std::string& raw) {
    if (raw.empty()) return @"";
    NSString *utf8 = [[NSString alloc] initWithBytes:raw.data() length:raw.size() encoding:NSUTF8StringEncoding];
    if (utf8) return utf8;
    NSString *cp1252 = [[NSString alloc] initWithBytes:raw.data() length:raw.size() encoding:NSWindowsCP1252StringEncoding];
    return cp1252 ?: @"";
}

static UIColor *RLColorFromRGBA(uint32_t rgba) {
    CGFloat r = ((rgba >> 24) & 0xFF) / 255.0;
    CGFloat g = ((rgba >> 16) & 0xFF) / 255.0;
    CGFloat b = ((rgba >> 8) & 0xFF) / 255.0;
    CGFloat a = (rgba & 0xFF) / 255.0;
    if (a < 0.15) a = 1.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

static BOOL RLParseHexColor(NSString *hex, UIColor **outColor) {
    if (hex.length != 6) return NO;
    unsigned int rgb = 0;
    for (NSUInteger i = 0; i < 6; ++i) {
        unichar c = [hex characterAtIndex:i];
        unsigned int v = 0;
        if (c >= '0' && c <= '9') v = (unsigned int)(c - '0');
        else if (c >= 'a' && c <= 'f') v = (unsigned int)(10 + c - 'a');
        else if (c >= 'A' && c <= 'F') v = (unsigned int)(10 + c - 'A');
        else return NO;
        rgb = (rgb << 4) | v;
    }
    if (outColor) {
        *outColor = [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                                    green:((rgb >> 8) & 0xFF) / 255.0
                                     blue:(rgb & 0xFF) / 255.0
                                    alpha:1.0];
    }
    return YES;
}

static NSAttributedString *RLAttributedSampText(NSString *text, UIColor *defaultColor, UIFont *font) {
    NSMutableAttributedString *result = [NSMutableAttributedString new];
    if (!text.length) return result;

    UIColor *currentColor = defaultColor ?: UIColor.whiteColor;
    NSUInteger len = text.length;
    NSUInteger i = 0;
    NSUInteger chunkStart = 0;

    auto flushChunk = [&](NSUInteger end) {
        if (end <= chunkStart) return;
        NSString *piece = [text substringWithRange:NSMakeRange(chunkStart, end - chunkStart)];
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:piece attributes:@{
            NSForegroundColorAttributeName: currentColor,
            NSFontAttributeName: font
        }]];
    };

    while (i < len) {
        if ([text characterAtIndex:i] == '{' && i + 7 < len && [text characterAtIndex:i + 7] == '}') {
            NSString *hex = [text substringWithRange:NSMakeRange(i + 1, 6)];
            UIColor *parsed = nil;
            if (RLParseHexColor(hex, &parsed)) {
                flushChunk(i);
                currentColor = parsed;
                i += 8;
                chunkStart = i;
                continue;
            }
        }
        ++i;
    }
    flushChunk(len);
    return result;
}

static NSString *RLStripSampColors(NSString *text) {
    if (!text.length) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:text.length];
    NSUInteger len = text.length;
    NSUInteger i = 0;
    while (i < len) {
        if ([text characterAtIndex:i] == '{' && i + 7 < len && [text characterAtIndex:i + 7] == '}') {
            NSString *hex = [text substringWithRange:NSMakeRange(i + 1, 6)];
            if (RLParseHexColor(hex, NULL)) {
                i += 8;
                continue;
            }
        }
        [out appendFormat:@"%C", [text characterAtIndex:i]];
        ++i;
    }
    return out;
}

@interface ZonaAppleRuntimeUI : NSObject <UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, weak) UIWindow *hostWindow;

// Main RL connection panel
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, strong) UIButton *floatingButton;
@property(nonatomic, strong) UIButton *chatToggleButton;
@property(nonatomic, strong) UITextField *serverField;
@property(nonatomic, strong) UITextField *nicknameField;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIProgressView *progressView;
@property(nonatomic, strong) UIButton *connectButton;
@property(nonatomic, strong) UIButton *syncButton;
@property(nonatomic, strong) ZonaAppleDataSync *dataSync;

// In-game SA-MP Chat overlay
@property(nonatomic, strong) UIView *chatContainer;
@property(nonatomic, strong) UITextView *chatTextView;
@property(nonatomic, strong) NSMutableArray<NSAttributedString *> *chatLines;
@property(nonatomic, strong) UIView *chatInputBar;
@property(nonatomic, strong) UITextField *chatInputField;
@property(nonatomic, strong) NSLayoutConstraint *chatInputBottomConstraint;

// In-game SA-MP Dialog modal
@property(nonatomic, strong) UIView *dialogBackdrop;
@property(nonatomic, strong) UIView *dialogCard;
@property(nonatomic, strong) UILabel *dialogTitleLabel;
@property(nonatomic, strong) UILabel *dialogHeaderLabel;
@property(nonatomic, strong) UITextView *dialogMessageView;
@property(nonatomic, strong) UITableView *dialogTableView;
@property(nonatomic, strong) UITextField *dialogInputField;
@property(nonatomic, strong) UIButton *dialogButton1;
@property(nonatomic, strong) UIButton *dialogButton2;
@property(nonatomic, strong) NSLayoutConstraint *dialogCardCenterYConstraint;

@property(nonatomic, assign) int16_t activeDialogId;
@property(nonatomic, assign) uint8_t activeDialogStyle;
@property(nonatomic, strong) NSArray<NSString *> *dialogListRows;
@property(nonatomic, assign) NSInteger selectedDialogRow;
@property(nonatomic, assign) NSInteger lastTappedRow;
@property(nonatomic, assign) NSTimeInterval lastTapTimestamp;

// FPS counter & SA-MP GameText center banner
@property(nonatomic, strong) UILabel *fpsLabel;
@property(nonatomic, strong) UILabel *gameTextLabel;
@property(nonatomic, strong) CADisplayLink *fpsLink;
@property(nonatomic, assign) CFTimeInterval fpsLastTimestamp;
@property(nonatomic, assign) NSInteger fpsFrameCount;
@property(nonatomic, strong) NSTimer *bootDriverTimer;
@property(nonatomic, assign) BOOL loadingSceneApplied;
@property(nonatomic, assign) BOOL serverCameraTookOver;
@property(nonatomic, assign) NSInteger gameTextGeneration;

+ (instancetype)shared;
- (void)installWhenReady;
- (void)startBoot3DWorldDriver;
- (void)showGameText:(NSString *)rawText durationMs:(NSInteger)durationMs;
- (void)markServerCameraActive;
@end

@implementation ZonaAppleRuntimeUI {
    std::unique_ptr<zonaapple::SampIOSSession> _session;
}

+ (instancetype)shared {
    static ZonaAppleRuntimeUI *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [ZonaAppleRuntimeUI new]; });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _session = std::make_unique<zonaapple::SampIOSSession>();
        _dataSync = [ZonaAppleDataSync new];
        _chatLines = [NSMutableArray array];
        _activeDialogId = -1;
        _selectedDialogRow = 0;
        _lastTappedRow = -1;

        __weak ZonaAppleRuntimeUI *weakSelf = self;
        _session->setChatCallback([weakSelf](const zonaapple::SampChatMessage& msg) {
            NSString *text = RLDecodeSampString(msg.text);
            uint32_t rgba = msg.rgbaColor;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf appendChatText:text rgba:rgba];
            });
        });
        _session->setDialogCallback([weakSelf](const zonaapple::SampDialog& dlg) {
            int16_t dlgId = dlg.id;
            uint8_t style = dlg.style;
            NSString *title = RLDecodeSampString(dlg.title);
            NSString *button1 = RLDecodeSampString(dlg.button1);
            NSString *button2 = RLDecodeSampString(dlg.button2);
            NSString *info = RLDecodeSampString(dlg.info);
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf showDialogId:dlgId style:style title:title info:info button1:button1 button2:button2];
            });
        });
        _session->setCustomPacketCallback([weakSelf](const zonaapple::SampCustomPacket& pkt) {
            if (pkt.packetId != 220 || pkt.payload.size() < 5) return;
            std::string raw(reinterpret_cast<const char*>(pkt.payload.data() + 1), pkt.payload.size() - 1);
            if (pkt.payload.size() >= 6) {
                uint32_t prefLen = static_cast<uint32_t>(pkt.payload[1]) |
                                   (static_cast<uint32_t>(pkt.payload[2]) << 8) |
                                   (static_cast<uint32_t>(pkt.payload[3]) << 16) |
                                   (static_cast<uint32_t>(pkt.payload[4]) << 24);
                if (prefLen == pkt.payload.size() - 5) {
                    raw.assign(reinterpret_cast<const char*>(pkt.payload.data() + 5), prefLen);
                }
            }
            NSData *data = [NSData dataWithBytes:raw.data() length:raw.size()];
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![obj isKindOfClass:NSDictionary.class]) return;
            NSDictionary *d = (NSDictionary *)obj;
            NSString *cmd = [d[@"cmd"] isKindOfClass:NSString.class] ? d[@"cmd"] : @"";
            NSInteger bid = [d[@"id"] respondsToSelector:@selector(integerValue)] ? [d[@"id"] integerValue] : 9401;
            if ([cmd isEqualToString:@"create"]) {
                NSString *url = [d[@"url"] isKindOfClass:NSString.class] ? d[@"url"] : @"";
                [[RealLifeCefOverlay shared] createBrowser:bid url:url focused:YES hidden:NO inWindow:nil];
            } else if ([cmd isEqualToString:@"destroy"]) {
                [[RealLifeCefOverlay shared] destroyBrowser:bid];
            } else if ([cmd isEqualToString:@"emit"]) {
                NSString *ev = [d[@"event"] isKindOfClass:NSString.class] ? d[@"event"] : @"";
                NSString *argsJson = [d[@"args"] isKindOfClass:NSString.class] ? d[@"args"] : @"[]";
                [[RealLifeCefOverlay shared] emitToBrowser:bid eventName:ev argsJson:argsJson];
            }
            (void)weakSelf;
        });
        [[RealLifeCefOverlay shared] setEventHandler:^(NSInteger browserId, NSString *eventName, NSArray *args) {
            ZonaAppleRuntimeUI *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_session || !strongSelf->_session->running()) return;
            NSDictionary *pkt = @{ @"browserId": @(browserId), @"event": eventName ?: @"", @"args": args ?: @[] };
            NSData *jsonData = [NSJSONSerialization dataWithJSONObject:pkt options:0 error:nil];
            if (jsonData) {
                std::string str(reinterpret_cast<const char*>(jsonData.bytes), jsonData.length);
                strongSelf->_session->sendCefEvent(str);
            }
        }];

        [[OmpCefClient shared] setOnStatusMessage:^(NSString *msg) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf appendChatText:msg rgba:0x66CCFFFFu];
            });
        }];

        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillShowNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [self.fpsLink invalidate];
    [self.bootDriverTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (UIWindow *)targetWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState != UISceneActivationStateUnattached) {
            for (UIWindow *window in windowScene.windows) if (window.isKeyWindow) return window;
            if (windowScene.windows.firstObject) return windowScene.windows.firstObject;
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return UIApplication.sharedApplication.keyWindow;
#pragma clang diagnostic pop
}

- (void)installWhenReady {
    dispatch_async(dispatch_get_main_queue(), ^{ [self tryInstall:0]; });
}

- (void)tryInstall:(NSInteger)attempt {
    if (self.panel.superview || self.floatingButton.superview) return;
    UIWindow *window = [self targetWindow];
    if (!window && attempt < 80) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self tryInstall:attempt + 1]; });
        return;
    }
    if (!window) return;
    self.hostWindow = window;
    if ([[RealLifeFlutterBridge shared] mountOverlayInWindow:window]) {
        return;
    }
    [self buildUIInWindow:window];
}

- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight {
    UILabel *label = [UILabel new];
    label.text = text;
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.numberOfLines = 0;
    return label;
}

- (UIButton *)button:(NSString *)title action:(SEL)action color:(UIColor *)color {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    button.backgroundColor = color ?: [UIColor colorWithRed:0.10 green:0.42 blue:0.95 alpha:1.0];
    button.layer.cornerRadius = 10;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UITextField *)styledFieldWithPlaceholder:(NSString *)placeholder {
    UITextField *field = [UITextField new];
    field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.65 alpha:1]
    }];
    field.textColor = UIColor.whiteColor;
    field.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1];
    field.layer.cornerRadius = 10;
    field.layer.borderWidth = 1;
    field.layer.borderColor = [UIColor colorWithWhite:0.28 alpha:1].CGColor;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.returnKeyType = UIReturnKeyDone;
    field.delegate = self;
    UIView *padding = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    field.leftView = padding;
    field.leftViewMode = UITextFieldViewModeAlways;
    return field;
}

- (void)buildUIInWindow:(UIWindow *)window {
    UILayoutGuide *safe = window.safeAreaLayoutGuide;

    // --- 1. In-Game Chat Overlay (top-left) ---
    self.chatContainer = [UIView new];
    self.chatContainer.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.46];
    self.chatContainer.layer.cornerRadius = 10;
    self.chatContainer.translatesAutoresizingMaskIntoConstraints = NO;
    self.chatContainer.hidden = YES;
    [window addSubview:self.chatContainer];

    self.chatTextView = [UITextView new];
    self.chatTextView.backgroundColor = UIColor.clearColor;
    self.chatTextView.editable = NO;
    self.chatTextView.selectable = NO;
    self.chatTextView.showsVerticalScrollIndicator = YES;
    self.chatTextView.textContainerInset = UIEdgeInsetsMake(6, 8, 6, 8);
    self.chatTextView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chatContainer addSubview:self.chatTextView];

    UITapGestureRecognizer *chatTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openChatInput)];
    [self.chatContainer addGestureRecognizer:chatTap];

    // --- 2. Chat / Command Input Bar ---
    self.chatInputBar = [UIView new];
    self.chatInputBar.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.95];
    self.chatInputBar.layer.cornerRadius = 12;
    self.chatInputBar.layer.borderWidth = 1;
    self.chatInputBar.layer.borderColor = [UIColor colorWithRed:0.18 green:0.53 blue:1.0 alpha:0.7].CGColor;
    self.chatInputBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.chatInputBar.hidden = YES;
    [window addSubview:self.chatInputBar];

    self.chatInputField = [self styledFieldWithPlaceholder:@"Type message or /command..."];
    self.chatInputField.returnKeyType = UIReturnKeySend;
    self.chatInputField.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *sendBtn = [self button:@"Send" action:@selector(sendChatInput) color:[UIColor colorWithRed:0.10 green:0.50 blue:0.95 alpha:1.0]];
    UIButton *closeChatBtn = [self button:@"×" action:@selector(closeChatInput) color:[UIColor colorWithWhite:0.22 alpha:1.0]];
    sendBtn.translatesAutoresizingMaskIntoConstraints = NO;
    closeChatBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chatInputBar addSubview:self.chatInputField];
    [self.chatInputBar addSubview:sendBtn];
    [self.chatInputBar addSubview:closeChatBtn];

    // --- 3. Floating Buttons (top-right: CHAT + RL) ---
    self.floatingButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.floatingButton setTitle:@"RL" forState:UIControlStateNormal];
    [self.floatingButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.floatingButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightHeavy];
    self.floatingButton.backgroundColor = [UIColor colorWithRed:0.08 green:0.28 blue:0.74 alpha:0.93];
    self.floatingButton.layer.cornerRadius = 22;
    self.floatingButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.floatingButton addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:self.floatingButton];

    self.chatToggleButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.chatToggleButton setTitle:@"CHAT" forState:UIControlStateNormal];
    [self.chatToggleButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.chatToggleButton.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    self.chatToggleButton.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.88];
    self.chatToggleButton.layer.cornerRadius = 18;
    self.chatToggleButton.layer.borderWidth = 1;
    self.chatToggleButton.layer.borderColor = [UIColor colorWithWhite:0.4 alpha:0.6].CGColor;
    self.chatToggleButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chatToggleButton addTarget:self action:@selector(handleChatButtonTap) forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:self.chatToggleButton];

    // --- 4. Main Real Life Roleplay Panel ---
    self.panel = [UIView new];
    self.panel.backgroundColor = [UIColor colorWithWhite:0.055 alpha:0.94];
    self.panel.layer.cornerRadius = 18;
    self.panel.layer.borderWidth = 1;
    self.panel.layer.borderColor = [UIColor colorWithRed:0.18 green:0.53 blue:1 alpha:0.6].CGColor;
    self.panel.translatesAutoresizingMaskIntoConstraints = NO;
    [window addSubview:self.panel];

    UILabel *title = [self label:@"Real Life Roleplay • SA-MP" size:17 weight:UIFontWeightBold];
    self.serverField = [self styledFieldWithPlaceholder:@"Server IP:Port (e.g. 192.168.100.210:7777)"];
    self.serverField.keyboardType = UIKeyboardTypeURL;
    NSString *savedServer = [NSUserDefaults.standardUserDefaults stringForKey:RLCustomServerKey];
    self.serverField.text = savedServer.length > 0
        ? savedServer
        : [NSString stringWithFormat:@"%@:%ld", RLServerHost(), (long)RLServerPort()];

    self.nicknameField = [self styledFieldWithPlaceholder:@"Your nickname (e.g. John_Doe)"];
    self.nicknameField.text = [NSUserDefaults.standardUserDefaults stringForKey:RLNicknameKey] ?: @"";

    self.syncButton = [self button:@"Sync Data" action:@selector(syncData) color:[UIColor colorWithWhite:0.22 alpha:1.0]];
    self.connectButton = [self button:@"Connect" action:@selector(connectOrDisconnect) color:[UIColor colorWithRed:0.10 green:0.45 blue:0.95 alpha:1.0]];

    self.progressView = [UIProgressView new];
    self.progressView.progress = 0;

    self.statusLabel = [self label:@"Initializing runtime..." size:11 weight:UIFontWeightRegular];
    self.statusLabel.textColor = [UIColor colorWithWhite:0.82 alpha:1];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"×" forState:UIControlStateNormal];
    [close setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:24 weight:UIFontWeightMedium];
    [close addTarget:self action:@selector(hidePanel) forControlEvents:UIControlEventTouchUpInside];

    for (UIView *v in @[title, self.serverField, self.nicknameField, self.syncButton, self.connectButton, self.progressView, self.statusLabel, close]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.panel addSubview:v];
    }

    self.chatContainer.layer.zPosition = 9999;
    self.floatingButton.layer.zPosition = 10000;
    self.chatToggleButton.layer.zPosition = 10000;
    self.panel.layer.zPosition = 10001;
    self.chatInputBar.layer.zPosition = 10002;

    // --- 4b. Compact FPS pill (matches SA-MP Mobile HUD) & GameText Banner ---
    self.fpsLabel = [UILabel new];
    self.fpsLabel.text = @"FPS --";
    self.fpsLabel.textColor = [UIColor colorWithWhite:0.96 alpha:0.92];
    self.fpsLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.52];
    self.fpsLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
    self.fpsLabel.textAlignment = NSTextAlignmentCenter;
    self.fpsLabel.layer.cornerRadius = 6;
    self.fpsLabel.clipsToBounds = YES;
    self.fpsLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.fpsLabel.layer.zPosition = 9998;
    [window addSubview:self.fpsLabel];

    self.gameTextLabel = [UILabel new];
    self.gameTextLabel.text = @"";
    self.gameTextLabel.textColor = UIColor.whiteColor;
    self.gameTextLabel.font = [UIFont systemFontOfSize:24 weight:UIFontWeightHeavy];
    self.gameTextLabel.textAlignment = NSTextAlignmentCenter;
    self.gameTextLabel.numberOfLines = 4;
    self.gameTextLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.85];
    self.gameTextLabel.shadowOffset = CGSizeMake(1.5, 1.5);
    self.gameTextLabel.userInteractionEnabled = NO;
    self.gameTextLabel.hidden = YES;
    self.gameTextLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.gameTextLabel.layer.zPosition = 9998;
    [window addSubview:self.gameTextLabel];

    if (!self.fpsLink) {
        self.fpsLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onFpsDisplayLink:)];
        [self.fpsLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }

    // --- 5. SA-MP Dialog Modal ---
    self.dialogBackdrop = [UIView new];
    self.dialogBackdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
    self.dialogBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
    self.dialogBackdrop.hidden = YES;
    self.dialogBackdrop.layer.zPosition = 10003;
    [window addSubview:self.dialogBackdrop];

    self.dialogCard = [UIView new];
    self.dialogCard.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.97];
    self.dialogCard.layer.cornerRadius = 16;
    self.dialogCard.layer.borderWidth = 1;
    self.dialogCard.layer.borderColor = [UIColor colorWithRed:0.22 green:0.54 blue:1.0 alpha:0.75].CGColor;
    self.dialogCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dialogBackdrop addSubview:self.dialogCard];

    self.dialogTitleLabel = [self label:@"" size:16 weight:UIFontWeightBold];
    self.dialogTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    self.dialogHeaderLabel = [self label:@"" size:12 weight:UIFontWeightSemibold];
    self.dialogHeaderLabel.textColor = [UIColor colorWithRed:0.55 green:0.78 blue:1.0 alpha:1.0];
    self.dialogHeaderLabel.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
    self.dialogHeaderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.dialogHeaderLabel.hidden = YES;

    self.dialogMessageView = [UITextView new];
    self.dialogMessageView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.dialogMessageView.layer.cornerRadius = 10;
    self.dialogMessageView.editable = NO;
    self.dialogMessageView.selectable = NO;
    self.dialogMessageView.textContainerInset = UIEdgeInsetsMake(8, 10, 8, 10);
    self.dialogMessageView.translatesAutoresizingMaskIntoConstraints = NO;

    self.dialogTableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.dialogTableView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.dialogTableView.layer.cornerRadius = 10;
    self.dialogTableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    self.dialogTableView.dataSource = self;
    self.dialogTableView.delegate = self;
    self.dialogTableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.dialogTableView.hidden = YES;

    self.dialogInputField = [self styledFieldWithPlaceholder:@"Enter text..."];
    self.dialogInputField.returnKeyType = UIReturnKeyDone;
    self.dialogInputField.translatesAutoresizingMaskIntoConstraints = NO;
    self.dialogInputField.hidden = YES;

    self.dialogButton1 = [self button:@"OK" action:@selector(dialogConfirm) color:[UIColor colorWithRed:0.10 green:0.46 blue:0.95 alpha:1.0]];
    self.dialogButton2 = [self button:@"Cancel" action:@selector(dialogCancel) color:[UIColor colorWithWhite:0.24 alpha:1.0]];
    self.dialogButton1.translatesAutoresizingMaskIntoConstraints = NO;
    self.dialogButton2.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *dialogButtons = [[UIStackView alloc] initWithArrangedSubviews:@[self.dialogButton1, self.dialogButton2]];
    dialogButtons.axis = UILayoutConstraintAxisHorizontal;
    dialogButtons.spacing = 10;
    dialogButtons.distribution = UIStackViewDistributionFillEqually;
    dialogButtons.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *dialogStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.dialogTitleLabel,
        self.dialogHeaderLabel,
        self.dialogMessageView,
        self.dialogTableView,
        self.dialogInputField,
        dialogButtons
    ]];
    dialogStack.axis = UILayoutConstraintAxisVertical;
    dialogStack.spacing = 10;
    dialogStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dialogCard addSubview:dialogStack];

    self.chatInputBottomConstraint = [self.chatInputBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12];
    self.dialogCardCenterYConstraint = [self.dialogCard.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:0];

    [NSLayoutConstraint activateConstraints:@[
        // Chat overlay
        [self.chatContainer.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [self.chatContainer.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [self.chatContainer.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.46],
        [self.chatContainer.heightAnchor constraintEqualToConstant:145],
        [self.chatTextView.leadingAnchor constraintEqualToAnchor:self.chatContainer.leadingAnchor],
        [self.chatTextView.trailingAnchor constraintEqualToAnchor:self.chatContainer.trailingAnchor],
        [self.chatTextView.topAnchor constraintEqualToAnchor:self.chatContainer.topAnchor],
        [self.chatTextView.bottomAnchor constraintEqualToAnchor:self.chatContainer.bottomAnchor],

        // FPS pill & GameText banner
        [self.fpsLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [self.fpsLabel.topAnchor constraintEqualToAnchor:self.chatContainer.bottomAnchor constant:8],
        [self.fpsLabel.widthAnchor constraintEqualToConstant:58],
        [self.fpsLabel.heightAnchor constraintEqualToConstant:22],
        [self.gameTextLabel.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.gameTextLabel.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:-28],
        [self.gameTextLabel.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor multiplier:0.78],

        // Chat input bar
        [self.chatInputBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.chatInputBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        self.chatInputBottomConstraint,
        [self.chatInputBar.heightAnchor constraintEqualToConstant:48],
        [self.chatInputField.leadingAnchor constraintEqualToAnchor:self.chatInputBar.leadingAnchor constant:8],
        [self.chatInputField.topAnchor constraintEqualToAnchor:self.chatInputBar.topAnchor constant:6],
        [self.chatInputField.bottomAnchor constraintEqualToAnchor:self.chatInputBar.bottomAnchor constant:-6],
        [sendBtn.leadingAnchor constraintEqualToAnchor:self.chatInputField.trailingAnchor constant:8],
        [sendBtn.topAnchor constraintEqualToAnchor:self.chatInputBar.topAnchor constant:6],
        [sendBtn.bottomAnchor constraintEqualToAnchor:self.chatInputBar.bottomAnchor constant:-6],
        [sendBtn.widthAnchor constraintEqualToConstant:66],
        [closeChatBtn.leadingAnchor constraintEqualToAnchor:sendBtn.trailingAnchor constant:6],
        [closeChatBtn.trailingAnchor constraintEqualToAnchor:self.chatInputBar.trailingAnchor constant:-8],
        [closeChatBtn.topAnchor constraintEqualToAnchor:self.chatInputBar.topAnchor constant:6],
        [closeChatBtn.bottomAnchor constraintEqualToAnchor:self.chatInputBar.bottomAnchor constant:-6],
        [closeChatBtn.widthAnchor constraintEqualToConstant:36],

        // Top-right floating buttons
        [self.floatingButton.widthAnchor constraintEqualToConstant:44],
        [self.floatingButton.heightAnchor constraintEqualToConstant:44],
        [self.floatingButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.floatingButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],

        [self.chatToggleButton.trailingAnchor constraintEqualToAnchor:self.floatingButton.leadingAnchor constant:-8],
        [self.chatToggleButton.centerYAnchor constraintEqualToAnchor:self.floatingButton.centerYAnchor],
        [self.chatToggleButton.widthAnchor constraintEqualToConstant:58],
        [self.chatToggleButton.heightAnchor constraintEqualToConstant:36],

        // Main panel
        [self.panel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.panel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:60],
        [self.panel.widthAnchor constraintLessThanOrEqualToConstant:330],
        [self.panel.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.88],
        [title.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor constant:16],
        [title.topAnchor constraintEqualToAnchor:self.panel.topAnchor constant:14],
        [close.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-12],
        [close.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [self.serverField.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [self.serverField.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-16],
        [self.serverField.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:8],
        [self.serverField.heightAnchor constraintEqualToConstant:34],
        [self.nicknameField.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [self.nicknameField.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-16],
        [self.nicknameField.topAnchor constraintEqualToAnchor:self.serverField.bottomAnchor constant:8],
        [self.nicknameField.heightAnchor constraintEqualToConstant:38],
        [self.syncButton.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [self.syncButton.topAnchor constraintEqualToAnchor:self.nicknameField.bottomAnchor constant:10],
        [self.syncButton.heightAnchor constraintEqualToConstant:38],
        [self.connectButton.leadingAnchor constraintEqualToAnchor:self.syncButton.trailingAnchor constant:8],
        [self.connectButton.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-16],
        [self.connectButton.topAnchor constraintEqualToAnchor:self.syncButton.topAnchor],
        [self.connectButton.heightAnchor constraintEqualToAnchor:self.syncButton.heightAnchor],
        [self.syncButton.widthAnchor constraintEqualToAnchor:self.connectButton.widthAnchor],
        [self.progressView.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [self.progressView.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-16],
        [self.progressView.topAnchor constraintEqualToAnchor:self.syncButton.bottomAnchor constant:12],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-16],
        [self.statusLabel.topAnchor constraintEqualToAnchor:self.progressView.bottomAnchor constant:9],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:self.panel.bottomAnchor constant:-14],

        // Dialog modal
        [self.dialogBackdrop.leadingAnchor constraintEqualToAnchor:window.leadingAnchor],
        [self.dialogBackdrop.trailingAnchor constraintEqualToAnchor:window.trailingAnchor],
        [self.dialogBackdrop.topAnchor constraintEqualToAnchor:window.topAnchor],
        [self.dialogBackdrop.bottomAnchor constraintEqualToAnchor:window.bottomAnchor],
        [self.dialogCard.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        self.dialogCardCenterYConstraint,
        [self.dialogCard.widthAnchor constraintLessThanOrEqualToConstant:440],
        [self.dialogCard.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.80],
        [dialogStack.leadingAnchor constraintEqualToAnchor:self.dialogCard.leadingAnchor constant:16],
        [dialogStack.trailingAnchor constraintEqualToAnchor:self.dialogCard.trailingAnchor constant:-16],
        [dialogStack.topAnchor constraintEqualToAnchor:self.dialogCard.topAnchor constant:14],
        [dialogStack.bottomAnchor constraintEqualToAnchor:self.dialogCard.bottomAnchor constant:-14],
        [self.dialogMessageView.heightAnchor constraintEqualToConstant:110],
        [self.dialogTableView.heightAnchor constraintEqualToConstant:155],
        [self.dialogInputField.heightAnchor constraintEqualToConstant:38],
        [dialogButtons.heightAnchor constraintEqualToConstant:38]
    ]];

    const auto info = zonaapple::GTAIOSBridge::shared().inspect();
    NSString *engineStatus = [NSString stringWithUTF8String:info.diagnostic.c_str()];
    NSString *dataStatus = [ZonaAppleDataSync gameDataDiagnostic];
    self.statusLabel.text = [NSString stringWithFormat:@"%@\n%@", engineStatus, dataStatus];
    if (!info.isGTAHost) self.connectButton.enabled = NO;
    [self startBoot3DWorldDriver];
}

- (void)onFpsDisplayLink:(CADisplayLink *)link {
    if (self.fpsLastTimestamp == 0) {
        self.fpsLastTimestamp = link.timestamp;
        return;
    }
    self.fpsFrameCount++;
    CFTimeInterval dt = link.timestamp - self.fpsLastTimestamp;
    if (dt >= 0.5) {
        NSInteger fps = (NSInteger)llround((double)self.fpsFrameCount / dt);
        self.fpsLabel.text = [NSString stringWithFormat:@"FPS %ld", (long)fps];
        self.fpsFrameCount = 0;
        self.fpsLastTimestamp = link.timestamp;
    }
}

- (void)startBoot3DWorldDriver {
    if (self.bootDriverTimer) return;
    __weak ZonaAppleRuntimeUI *weakSelf = self;
    self.bootDriverTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer * _Nonnull timer) {
        ZonaAppleRuntimeUI *strongSelf = weakSelf;
        if (!strongSelf) { [timer invalidate]; return; }

        auto& engine = zonaapple::GTAIOSMappedEngine::shared();
        const uint32_t gs = engine.gameState();
        if (gs == 3 || gs == 5 || gs == 8) {
            engine.triggerSkipMainMenuToWorld();
            return;
        }
        if (gs == 10 && engine.findPlayerPed(-1) != nullptr) {
            // Ensure IOSViewController's native splash overlay is dismissed so 3D EAGLView is visible.
            UIWindow *win = strongSelf.hostWindow ?: [strongSelf targetWindow];
            UIViewController *rootVC = win.rootViewController;
            SEL hideSplashSel = sel_registerName("hideSplashScreen");
            if (rootVC && [rootVC respondsToSelector:hideSplashSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [rootVC performSelector:hideSplashSel];
#pragma clang diagnostic pop
            }
            if (!strongSelf.loadingSceneApplied && !strongSelf.serverCameraTookOver) {
                engine.dismissMobileMenuScreens();
                strongSelf.loadingSceneApplied = YES;
                engine.applySampLoadingScene();
                [strongSelf appendChatText:@"SA-MP 0.3.DL-R1 Started" rgba:0xA9C4E4FFu];
            } else if (!strongSelf.serverCameraTookOver) {
                engine.dismissMobileMenuScreens();
                engine.suppressSinglePlayerTraffic();
            }
        }
    }];
}

- (void)markServerCameraActive {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.serverCameraTookOver = YES;
    });
}

- (void)showGameText:(NSString *)rawText durationMs:(NSInteger)durationMs {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!rawText.length) {
            self.gameTextLabel.hidden = YES;
            return;
        }
        // Convert GTA ~n~ newlines and strip ~x~ color codes cleanly.
        NSMutableString *clean = [NSMutableString stringWithCapacity:rawText.length];
        NSUInteger len = rawText.length;
        for (NSUInteger i = 0; i < len; ++i) {
            unichar c = [rawText characterAtIndex:i];
            if (c == '~' && i + 2 < len && [rawText characterAtIndex:i + 2] == '~') {
                unichar code = [rawText characterAtIndex:i + 1];
                if (code == 'n' || code == 'N') [clean appendString:@"\n"];
                i += 2;
                continue;
            }
            [clean appendFormat:@"%C", c];
        }
        self.gameTextLabel.text = clean;
        self.gameTextLabel.hidden = NO;
        NSInteger gen = ++self.gameTextGeneration;
        NSTimeInterval sec = MAX(1.0, MIN(12.0, (double)durationMs / 1000.0));
        __weak ZonaAppleRuntimeUI *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf && weakSelf.gameTextGeneration == gen) {
                weakSelf.gameTextLabel.hidden = YES;
            }
        });
    });
}

#pragma mark - Keyboard Handling

- (void)keyboardWillChange:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    CGRect endFrame = [info[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    NSTimeInterval duration = [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    CGFloat keyboardHeight = endFrame.size.height;
    CGFloat safeBottom = self.hostWindow.safeAreaInsets.bottom;
    CGFloat lift = MAX(0, keyboardHeight - safeBottom);

    self.chatInputBottomConstraint.constant = -(lift + 8);
    if (!self.dialogBackdrop.hidden) {
        self.dialogCardCenterYConstraint.constant = -MIN(lift * 0.45, 95);
    }
    [UIView animateWithDuration:duration > 0 ? duration : 0.25 animations:^{
        [self.hostWindow layoutIfNeeded];
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    self.chatInputBottomConstraint.constant = -12;
    self.dialogCardCenterYConstraint.constant = 0;
    [UIView animateWithDuration:duration > 0 ? duration : 0.25 animations:^{
        [self.hostWindow layoutIfNeeded];
    }];
}

#pragma mark - TextField Delegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == self.chatInputField) {
        [self sendChatInput];
        return YES;
    }
    if (textField == self.dialogInputField) {
        [self dialogConfirm];
        return YES;
    }
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - Panel Actions

- (void)togglePanel {
    self.panel.hidden = !self.panel.hidden;
    if (!self.panel.hidden) {
        [self.hostWindow bringSubviewToFront:self.panel];
        [self.hostWindow bringSubviewToFront:self.floatingButton];
        [self.hostWindow bringSubviewToFront:self.chatToggleButton];
    }
}

- (void)hidePanel {
    self.panel.hidden = YES;
    [self.nicknameField resignFirstResponder];
}

- (void)syncData {
    self.syncButton.enabled = NO;
    self.statusLabel.text = @"Fetching manifest...";
    __weak ZonaAppleRuntimeUI *weakSelf = self;
    [self.dataSync syncFromAPI:[NSURL URLWithString:RLAPIBase()] progress:^(double progress, NSString *message) {
        weakSelf.progressView.progress = (float)progress;
        weakSelf.statusLabel.text = message;
    } completion:^(BOOL success, NSString *message) {
        weakSelf.syncButton.enabled = YES;
        weakSelf.progressView.progress = success ? 1.0f : weakSelf.progressView.progress;
        weakSelf.statusLabel.text = message;
    }];
}

- (void)updateConnectButtonForRunning:(BOOL)running {
    if (running) {
        [self.connectButton setTitle:@"Disconnect" forState:UIControlStateNormal];
        self.connectButton.backgroundColor = [UIColor colorWithRed:0.78 green:0.18 blue:0.20 alpha:1.0];
        self.connectButton.enabled = YES;
    } else {
        [self.connectButton setTitle:@"Connect" forState:UIControlStateNormal];
        self.connectButton.backgroundColor = [UIColor colorWithRed:0.10 green:0.45 blue:0.95 alpha:1.0];
        self.connectButton.enabled = YES;
    }
}

- (void)connectOrDisconnect {
    if (_session->running()) {
        self.connectButton.enabled = NO;
        self.statusLabel.text = @"Disconnecting...";
        _session->stop();
        [self hideDialog];
        [self closeChatInput];
        [self updateConnectButtonForRunning:NO];
        self.statusLabel.text = @"Disconnected.";
        return;
    }

    NSString *nick = [self.nicknameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (nick.length < 3 || nick.length > 24) {
        self.statusLabel.text = @"Nickname must be between 3 and 24 characters.";
        return;
    }
    if (![ZonaAppleDataSync isGameDataReady]) {
        self.statusLabel.text = [NSString stringWithFormat:@"Before connecting: %@", [ZonaAppleDataSync gameDataDiagnostic]];
        return;
    }
    [self.serverField resignFirstResponder];
    [self.nicknameField resignFirstResponder];

    NSString *serverText = [self.serverField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *targetHost = RLServerHost();
    NSInteger targetPort = RLServerPort();
    if (serverText.length > 0) {
        NSArray<NSString *> *parts = [serverText componentsSeparatedByString:@":"];
        if (parts.firstObject.length > 0) targetHost = parts.firstObject;
        if (parts.count >= 2 && parts[1].integerValue > 0 && parts[1].integerValue <= 65535) {
            targetPort = parts[1].integerValue;
        }
        [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithFormat:@"%@:%ld", targetHost, (long)targetPort] forKey:RLCustomServerKey];
    }
    [NSUserDefaults.standardUserDefaults setObject:nick forKey:RLNicknameKey];
    [NSUserDefaults.standardUserDefaults synchronize];

    self.statusLabel.text = @"Starting RakNet...";
    self.chatContainer.hidden = NO;

    __weak ZonaAppleRuntimeUI *weakSelf = self;
    const bool started = _session->start(targetHost.UTF8String, (unsigned short)targetPort, nick.UTF8String, "",
        [weakSelf](const zonaapple::SampStatus& status) {
            NSString *text = [NSString stringWithUTF8String:status.message.c_str()];
            dispatch_async(dispatch_get_main_queue(), ^{
                ZonaAppleRuntimeUI *strongSelf = weakSelf;
                if (!strongSelf) return;
                strongSelf.statusLabel.text = text;
                const bool terminal = status.phase == zonaapple::SampPhase::ConnectionFailed ||
                                      status.phase == zonaapple::SampPhase::ServerFull ||
                                      status.phase == zonaapple::SampPhase::Banned ||
                                      status.phase == zonaapple::SampPhase::InvalidPassword ||
                                      status.phase == zonaapple::SampPhase::Disconnected;
                if (terminal) {
                    [strongSelf hideDialog];
                    [strongSelf updateConnectButtonForRunning:NO];
                } else {
                    [strongSelf updateConnectButtonForRunning:YES];
                }

                if (status.gameplayActive) {
                    strongSelf.statusLabel.text = [NSString stringWithFormat:@"Connected • on-foot active • %d remote player(s)", status.remotePlayers];
                    strongSelf.panel.hidden = YES;
                } else if (status.initGameReceived) {
                    const auto info = zonaapple::GTAIOSBridge::shared().inspect();
                    if (info.remotePedBridgeReady && info.onFootSyncReady) {
                        strongSelf.statusLabel.text = @"InitGame OK. Bridge ready; waiting for gamemode login/spawn.";
                    } else {
                        strongSelf.statusLabel.text = @"InitGame OK, but GTA engine map failed validation on this build.";
                    }
                }
            });
        });

    if (started) {
        [self updateConnectButtonForRunning:YES];
    } else {
        self.statusLabel.text = @"A SA-MP session is already running.";
    }
}

#pragma mark - In-Game Chat

- (void)handleChatButtonTap {
    if (self.chatContainer.hidden) {
        self.chatContainer.hidden = NO;
        [self openChatInput];
    } else if (self.chatInputBar.hidden) {
        [self openChatInput];
    } else {
        [self closeChatInput];
        self.chatContainer.hidden = YES;
    }
}

- (void)openChatInput {
    self.chatContainer.hidden = NO;
    self.chatInputBar.hidden = NO;
    [self.hostWindow bringSubviewToFront:self.chatInputBar];
    [self.chatInputField becomeFirstResponder];
}

- (void)closeChatInput {
    [self.chatInputField resignFirstResponder];
    self.chatInputBar.hidden = YES;
}

- (void)sendChatInput {
    NSString *trimmed = [self.chatInputField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.chatInputField.text = @"";
    [self closeChatInput];
    if (!trimmed.length) return;

    if (!_session->running()) {
        [self appendChatText:@"Not connected to server. Tap RL to connect." rgba:0xFFAA44FF];
        return;
    }
    const char *utf8 = trimmed.UTF8String;
    if (utf8 && *utf8) {
        _session->sendChatOrCommand(utf8);
    }
}

- (void)appendChatText:(NSString *)text rgba:(uint32_t)rgba {
    if (!text.length) return;
    UIFont *font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    NSAttributedString *line = RLAttributedSampText(text, RLColorFromRGBA(rgba), font);
    [self.chatLines addObject:line];
    while (self.chatLines.count > kMaxChatLines) {
        [self.chatLines removeObjectAtIndex:0];
    }

    NSMutableAttributedString *combined = [NSMutableAttributedString new];
    NSAttributedString *newline = [[NSAttributedString alloc] initWithString:@"\n"];
    for (NSUInteger idx = 0; idx < self.chatLines.count; ++idx) {
        if (idx > 0) [combined appendAttributedString:newline];
        [combined appendAttributedString:self.chatLines[idx]];
    }
    self.chatTextView.attributedText = combined;
    self.chatContainer.hidden = NO;

    if (combined.length > 0) {
        [self.chatTextView scrollRangeToVisible:NSMakeRange(combined.length - 1, 1)];
    }
}

#pragma mark - In-Game SA-MP Dialogs

- (void)showDialogId:(int16_t)dialogId
               style:(uint8_t)style
               title:(NSString *)title
                info:(NSString *)info
             button1:(NSString *)button1
             button2:(NSString *)button2 {
    if (dialogId < 0) {
        [self hideDialog];
        return;
    }

    self.activeDialogId = dialogId;
    self.activeDialogStyle = style;
    self.selectedDialogRow = 0;
    self.lastTappedRow = -1;
    self.panel.hidden = YES;
    [self closeChatInput];

    self.dialogTitleLabel.attributedText = RLAttributedSampText(
        title.length ? title : @"Real Life Roleplay",
        UIColor.whiteColor,
        [UIFont systemFontOfSize:16 weight:UIFontWeightBold]
    );

    [self.dialogButton1 setTitle:(button1.length ? button1 : @"OK") forState:UIControlStateNormal];
    if (button2.length > 0) {
        [self.dialogButton2 setTitle:button2 forState:UIControlStateNormal];
        self.dialogButton2.hidden = NO;
    } else {
        self.dialogButton2.hidden = YES;
    }

    BOOL isList = (style == 2 || style == 4 || style == 5);
    BOOL isInput = (style == 1 || style == 3);
    BOOL isPassword = (style == 3);

    self.dialogHeaderLabel.hidden = YES;
    self.dialogMessageView.hidden = isList;
    self.dialogTableView.hidden = !isList;
    self.dialogInputField.hidden = !isInput;
    self.dialogInputField.text = @"";
    self.dialogInputField.secureTextEntry = isPassword;
    self.dialogInputField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:(isPassword ? @"Enter password..." : @"Enter text...") attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.65 alpha:1]
    }];

    if (isList) {
        NSString *normalized = [info stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        NSArray<NSString *> *rawLines = [normalized componentsSeparatedByString:@"\n"];
        NSMutableArray<NSString *> *rows = [NSMutableArray array];
        for (NSString *line in rawLines) {
            if (line.length > 0) [rows addObject:line];
        }
        if (style == 5 && rows.count > 0) {
            NSString *header = [rows.firstObject stringByReplacingOccurrencesOfString:@"\t" withString:@"   |   "];
            self.dialogHeaderLabel.attributedText = RLAttributedSampText(
                header,
                [UIColor colorWithRed:0.60 green:0.82 blue:1.0 alpha:1.0],
                [UIFont systemFontOfSize:12 weight:UIFontWeightBold]
            );
            self.dialogHeaderLabel.hidden = NO;
            [rows removeObjectAtIndex:0];
        }
        self.dialogListRows = rows;
        [self.dialogTableView reloadData];
        if (rows.count > 0) {
            [self.dialogTableView selectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                                              animated:NO
                                        scrollPosition:UITableViewScrollPositionTop];
        }
    } else {
        self.dialogListRows = @[];
        self.dialogMessageView.attributedText = RLAttributedSampText(
            info,
            [UIColor colorWithWhite:0.92 alpha:1.0],
            [UIFont systemFontOfSize:13 weight:UIFontWeightRegular]
        );
        [self.dialogMessageView setContentOffset:CGPointZero animated:NO];
    }

    self.dialogBackdrop.hidden = NO;
    [self.hostWindow bringSubviewToFront:self.dialogBackdrop];
    if (isInput) {
        [self.dialogInputField becomeFirstResponder];
    }
}

- (void)hideDialog {
    self.activeDialogId = -1;
    self.dialogListRows = @[];
    [self.dialogInputField resignFirstResponder];
    self.dialogBackdrop.hidden = YES;
}

- (void)submitDialogWithButton:(uint8_t)buttonId {
    if (self.activeDialogId < 0) return;

    int16_t dialogId = self.activeDialogId;
    uint8_t style = self.activeDialogStyle;
    int16_t listItem = -1;
    NSString *inputText = @"";

    if (style == 1 || style == 3) {
        inputText = self.dialogInputField.text ?: @"";
    } else if (style == 2 || style == 4 || style == 5) {
        if (self.selectedDialogRow >= 0 && (NSUInteger)self.selectedDialogRow < self.dialogListRows.count) {
            listItem = (int16_t)self.selectedDialogRow;
            NSString *row = self.dialogListRows[self.selectedDialogRow];
            NSString *firstCol = [[row componentsSeparatedByString:@"\t"] firstObject] ?: row;
            inputText = RLStripSampColors(firstCol);
        } else {
            listItem = 0;
        }
    }

    [self hideDialog];
    const char *utf8 = inputText.UTF8String;
    _session->sendDialogResponse(dialogId, buttonId, listItem, utf8 ? utf8 : "");
}

- (void)dialogConfirm { [self submitDialogWithButton:1]; }
- (void)dialogCancel { [self submitDialogWithButton:0]; }

#pragma mark - Dialog UITableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.dialogListRows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RLDialogRow"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RLDialogRow"];
        cell.backgroundColor = UIColor.clearColor;
        UIView *selectedBg = [UIView new];
        selectedBg.backgroundColor = [UIColor colorWithRed:0.12 green:0.44 blue:0.95 alpha:0.45];
        cell.selectedBackgroundView = selectedBg;
        cell.textLabel.numberOfLines = 1;
    }
    NSString *raw = self.dialogListRows[(NSUInteger)indexPath.row];
    NSString *display = [raw stringByReplacingOccurrencesOfString:@"\t" withString:@"   |   "];
    cell.textLabel.attributedText = RLAttributedSampText(
        display,
        [UIColor colorWithWhite:0.94 alpha:1.0],
        [UIFont systemFontOfSize:13 weight:UIFontWeightMedium]
    );
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (indexPath.row == self.lastTappedRow && (now - self.lastTapTimestamp) < 0.45) {
        self.selectedDialogRow = indexPath.row;
        [self dialogConfirm];
        return;
    }
    self.selectedDialogRow = indexPath.row;
    self.lastTappedRow = indexPath.row;
    self.lastTapTimestamp = now;
}

@end

#pragma mark - Pre-Boot Auto-Updater Gate (Slim IPA Mode)

typedef void (*RLSetDelegateIMP)(id, SEL, id<UIApplicationDelegate>);

static RLSetDelegateIMP gOrigSetDelegate = NULL;
static BOOL gDelegateReplaced = NO;

static char gRLCrashLogPath[1024] = {0};
static volatile const char *gRLBootStage = "preboot";

static NSURL *RLCrashLogURL(void) {
    NSURL *base = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    NSURL *dir = [base URLByAppendingPathComponent:@"ZonaApple" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"last_crash.txt"];
}

static void RLWriteCrashReportText(const char *kind, int sig, void *faultAddr, const char *detail) {
    if (!gRLCrashLogPath[0]) return;
    int fd = open(gRLCrashLogPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return;

    char buf[4096];
    int pos = std::snprintf(buf, sizeof(buf),
        "CRASH: %s (sig=%d) fault=%p\nStage: %s\n",
        kind ? kind : "unknown", sig, faultAddr,
        gRLBootStage ? (const char *)gRLBootStage : "?");
    if (detail && *detail && pos > 0 && (size_t)pos < sizeof(buf) - 64) {
        pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, "Detail: %s\n", detail);
    }

    void *frames[16];
    int nframes = backtrace(frames, 16);
    if (pos > 0 && (size_t)pos < sizeof(buf) - 64) {
        pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, "Stack (%d):\n", nframes);
    }
    for (int i = 0; i < nframes && pos > 0 && (size_t)pos < sizeof(buf) - 160; ++i) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_fname) {
            const char *leaf = std::strrchr(info.dli_fname, '/');
            leaf = leaf ? leaf + 1 : info.dli_fname;
            uintptr_t off = (uintptr_t)frames[i] - (uintptr_t)info.dli_fbase;
            pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos,
                " #%d %s+0x%lx (%s)\n", i, leaf, (unsigned long)off,
                info.dli_sname ? info.dli_sname : "?");
        } else {
            pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, " #%d %p\n", i, frames[i]);
        }
    }

    char filesBuf[1600];
    filesBuf[0] = '\0';
    ZACopyRecentFileLog(filesBuf, sizeof(filesBuf));
    if (filesBuf[0] && pos > 0 && (size_t)pos < sizeof(buf) - 64) {
        pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, "Recent files:\n%s", filesBuf);
    }

    if (pos > 0) {
        if ((size_t)pos > sizeof(buf)) pos = (int)sizeof(buf);
        (void)write(fd, buf, (size_t)pos);
    }
    close(fd);
}

static void RLSignalHandler(int sig, siginfo_t *info, void *uap) {
    (void)uap;
    const char *name = "SIGNAL";
    switch (sig) {
        case SIGSEGV: name = "SIGSEGV"; break;
        case SIGBUS:  name = "SIGBUS"; break;
        case SIGABRT: name = "SIGABRT"; break;
        case SIGILL:  name = "SIGILL"; break;
        case SIGTRAP: name = "SIGTRAP"; break;
        case SIGFPE:  name = "SIGFPE"; break;
    }
    RLWriteCrashReportText(name, sig, info ? info->si_addr : nullptr, nullptr);
    signal(sig, SIG_DFL);
    raise(sig);
}

static void RLUncaughtExceptionHandler(NSException *exception) {
    NSString *msg = [NSString stringWithFormat:@"%@: %@\n%@",
                     exception.name ?: @"NSException",
                     exception.reason ?: @"(no reason)",
                     [[exception.callStackSymbols subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)8, exception.callStackSymbols.count))] componentsJoinedByString:@"\n"]];
    RLWriteCrashReportText("NSException", 0, nullptr, msg.UTF8String);
}

static uintptr_t RLGtasaImageBase(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; ++i) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        const char *slash = std::strrchr(name, '/');
        const char *leaf = slash ? slash + 1 : name;
        if (std::strcmp(leaf, "gtasa") == 0) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return count ? (uintptr_t)_dyld_get_image_header(0) : 0;
}

static void RLRockstarNoOp0(id self, SEL _cmd) { (void)self; (void)_cmd; }
static void RLRockstarNoOp1(id self, SEL _cmd, id a) { (void)self; (void)_cmd; (void)a; }
static BOOL RLRockstarInTrial(id self, SEL _cmd) { (void)self; (void)_cmd; return NO; }

static void RLInvokeRockstarStateDone(void) {
    // 1. Set GTA:SA's native boot completion flags (0x43ab30 -> +0x6771b8, 0x43ab44 -> +0x6771b9)
    //    so gGameState leaves Case 3 / Case 5 instead of stalling on a black screen.
    // 2. Notify gtasa's native C++ stateChanged callback (RVA 0x3a3b0 in v2.2.21) with empty userId.
    dispatch_async(dispatch_get_main_queue(), ^{
        zonaapple::GTAIOSMappedEngine::shared().unblockRockstarBootFlags();
        uintptr_t base = RLGtasaImageBase();
        if (!base) return;
        const uint32_t *prologue = (const uint32_t *)(base + 0x3a3b0);
        if (*prologue == 0xd10243ffu) {
            typedef void (*RLStateCallbackFn)(const char *);
            RLStateCallbackFn cb = (RLStateCallbackFn)(base + 0x3a3b0);
            cb("");
        }
    });
}

extern "C" void RLShowGameText(const char *text, int durationMs) {
    @autoreleasepool {
        NSString *s = text ? [NSString stringWithUTF8String:text] : @"";
        [[ZonaAppleRuntimeUI shared] showGameText:s durationMs:durationMs];
    }
}

extern "C" void RLNotifyServerCameraActive(void) {
    @autoreleasepool {
        [[ZonaAppleRuntimeUI shared] markServerCameraActive];
    }
}

static void RLRockstarSetup(id self, SEL _cmd, id a, id b) {
    (void)self; (void)_cmd; (void)a; (void)b;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RLInvokeRockstarStateDone();
    });
}

static void RLRockstarShowInitial(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    RLInvokeRockstarStateDone();
}

static void RLRockstarShowCloudDisabled(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    uintptr_t base = RLGtasaImageBase();
    if (!base) return;
    const uint32_t *prologue = (const uint32_t *)(base + 0x3abf8);
    if (*prologue == 0xa9be4ff4u) {
        typedef void (*RLCloudCallbackFn)(void);
        RLCloudCallbackFn cb = (RLCloudCallbackFn)(base + 0x3abf8);
        dispatch_async(dispatch_get_main_queue(), ^{
            cb();
        });
    }
}

static void RLRockstarShowGate(id self, SEL _cmd, int gate) {
    (void)self; (void)_cmd;
    // Immediately report gate=passed(true) via gtasa's native C++ gate callback (RVA 0x3a9ac in v2.2.21).
    uintptr_t base = RLGtasaImageBase();
    if (!base) return;
    const uint32_t *prologue = (const uint32_t *)(base + 0x3a9ac);
    if (*prologue == 0xd10183ffu) {
        typedef void (*RLGateCallbackFn)(int, bool);
        RLGateCallbackFn cb = (RLGateCallbackFn)(base + 0x3a9ac);
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(gate, true);
        });
    }
}

static void RLInstallRockstarMobileBypass(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SEL setupSel = sel_registerName("rockstarSetup:options:");
        Class targetCls = NSClassFromString(@"_TtC5gtasaP33_96E35FC45676EDB0B02285BAED4CCAB620ImplPlatformServices");
        if (!targetCls || !class_getInstanceMethod(targetCls, setupSel)) {
            targetCls = Nil;
            unsigned int count = 0;
            Class *classes = objc_copyClassList(&count);
            if (classes) {
                for (unsigned int i = 0; i < count; ++i) {
                    const char *cname = class_getName(classes[i]);
                    if (cname && std::strstr(cname, "ImplPlatformServices") != nullptr) {
                        if (class_getInstanceMethod(classes[i], setupSel)) {
                            targetCls = classes[i];
                            break;
                        }
                    }
                }
                free(classes);
            }
        }
        if (!targetCls) return;

        auto replace = [&](const char *selName, IMP imp) {
            Method m = class_getInstanceMethod(targetCls, sel_registerName(selName));
            if (m) method_setImplementation(m, imp);
        };

        // Bypass RockstarMobile.Rockstar.setup() which crashes with Swift `try!` SIGTRAP
        // on sideloaded/ESign builds lacking the 'rockstar' shared keychain entitlement.
        replace("rockstarSetup:options:", (IMP)RLRockstarSetup);
        replace("rockstarInTrial", (IMP)RLRockstarInTrial);
        replace("rockstarShowGate:", (IMP)RLRockstarShowGate);
        replace("rockstarShowInitial", (IMP)RLRockstarShowInitial);
        replace("rockstarSignIn", (IMP)RLRockstarShowInitial);
        replace("rockstarSignOut", (IMP)RLRockstarShowInitial);
        replace("rockstarDeleteAccount", (IMP)RLRockstarNoOp0);
        replace("rockstarSetLocalePriority:", (IMP)RLRockstarNoOp1);
        replace("rockstarShowCloudDisabled", (IMP)RLRockstarShowCloudDisabled);
        replace("rockstarRequestReview", (IMP)RLRockstarNoOp0);
    });
}

static void RLInstallCrashHandlers(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *url = RLCrashLogURL();
        const char *fsPath = url.fileSystemRepresentation;
        if (fsPath) {
            std::strncpy(gRLCrashLogPath, fsPath, sizeof(gRLCrashLogPath) - 1);
            gRLCrashLogPath[sizeof(gRLCrashLogPath) - 1] = '\0';
        }
        NSSetUncaughtExceptionHandler(&RLUncaughtExceptionHandler);
        struct sigaction sa;
        std::memset(&sa, 0, sizeof(sa));
        sa.sa_sigaction = RLSignalHandler;
        sa.sa_flags = SA_SIGINFO | SA_RESETHAND;
        const int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGTRAP, SIGFPE };
        for (int s : sigs) {
            sigaction(s, &sa, nullptr);
        }
    });
}

@interface RLPrebootUpdaterController : UIViewController <UITextFieldDelegate>
@property(nonatomic, strong) ZonaAppleDataSync *dataSync;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *subtitleLabel;
@property(nonatomic, strong) UITextField *apiField;
@property(nonatomic, strong) UIProgressView *progressView;
@property(nonatomic, strong) UILabel *percentLabel;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UITextView *crashLogView;
@property(nonatomic, strong) UIButton *crashCopyButton;
@property(nonatomic, strong) UIButton *retryButton;
@property(nonatomic, strong) UIButton *launchButton;
@property(nonatomic, assign) BOOL startedInitialCheck;
@property(nonatomic, copy) void (^onReadyToBootGame)(void);
@end

@implementation RLPrebootUpdaterController

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.dataSync = [ZonaAppleDataSync new];
    self.view.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.10 alpha:1.0];

    UIView *card = [UIView new];
    card.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.16 alpha:0.96];
    card.layer.cornerRadius = 18;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [UIColor colorWithRed:0.18 green:0.53 blue:1.0 alpha:0.55].CGColor;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];

    self.titleLabel = [UILabel new];
    self.titleLabel.text = @"REAL LIFE ROLEPLAY";
    self.titleLabel.textColor = UIColor.whiteColor;
    self.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBlack];
    self.titleLabel.textAlignment = NSTextAlignmentCenter;

    self.subtitleLabel = [UILabel new];
    self.subtitleLabel.text = @"Game Data Auto-Updater • SA-MP iOS";
    self.subtitleLabel.textColor = [UIColor colorWithRed:0.55 green:0.76 blue:1.0 alpha:1.0];
    self.subtitleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.subtitleLabel.textAlignment = NSTextAlignmentCenter;

    self.apiField = [UITextField new];
    self.apiField.text = RLAPIBase();
    self.apiField.textColor = UIColor.whiteColor;
    self.apiField.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.apiField.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    self.apiField.layer.cornerRadius = 10;
    self.apiField.layer.borderWidth = 1;
    self.apiField.layer.borderColor = [UIColor colorWithWhite:0.28 alpha:1.0].CGColor;
    self.apiField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.apiField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.apiField.keyboardType = UIKeyboardTypeURL;
    self.apiField.returnKeyType = UIReturnKeyDone;
    self.apiField.delegate = self;
    UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    self.apiField.leftView = pad;
    self.apiField.leftViewMode = UITextFieldViewModeAlways;

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.progressTintColor = [UIColor colorWithRed:0.14 green:0.54 blue:1.0 alpha:1.0];
    self.progressView.trackTintColor = [UIColor colorWithWhite:0.20 alpha:1.0];
    self.progressView.progress = 0.0f;

    self.percentLabel = [UILabel new];
    self.percentLabel.text = @"0%";
    self.percentLabel.textColor = UIColor.whiteColor;
    self.percentLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightBold];
    self.percentLabel.textAlignment = NSTextAlignmentCenter;

    self.statusLabel = [UILabel new];
    self.statusLabel.text = @"Checking game data...";
    self.statusLabel.textColor = [UIColor colorWithWhite:0.84 alpha:1.0];
    self.statusLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 3;

    self.crashLogView = [UITextView new];
    self.crashLogView.backgroundColor = [UIColor colorWithRed:0.14 green:0.05 blue:0.06 alpha:1.0];
    self.crashLogView.textColor = [UIColor colorWithRed:1.0 green:0.82 blue:0.82 alpha:1.0];
    self.crashLogView.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    self.crashLogView.editable = NO;
    self.crashLogView.selectable = YES;
    self.crashLogView.layer.cornerRadius = 8;
    self.crashLogView.layer.borderWidth = 1;
    self.crashLogView.layer.borderColor = [UIColor colorWithRed:0.95 green:0.30 blue:0.30 alpha:0.6].CGColor;
    self.crashLogView.hidden = YES;

    self.crashCopyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.crashCopyButton setTitle:@"Copy Crash" forState:UIControlStateNormal];
    [self.crashCopyButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.crashCopyButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    self.crashCopyButton.backgroundColor = [UIColor colorWithRed:0.75 green:0.22 blue:0.22 alpha:1.0];
    self.crashCopyButton.layer.cornerRadius = 10;
    self.crashCopyButton.hidden = YES;
    [self.crashCopyButton addTarget:self action:@selector(handleCopyCrashLog) forControlEvents:UIControlEventTouchUpInside];

    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.retryButton setTitle:@"Download / Retry" forState:UIControlStateNormal];
    [self.retryButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.retryButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    self.retryButton.backgroundColor = [UIColor colorWithRed:0.10 green:0.46 blue:0.95 alpha:1.0];
    self.retryButton.layer.cornerRadius = 10;
    self.retryButton.hidden = YES;
    [self.retryButton addTarget:self action:@selector(startSync) forControlEvents:UIControlEventTouchUpInside];

    self.launchButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.launchButton setTitle:@"Launch Game" forState:UIControlStateNormal];
    [self.launchButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.launchButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    self.launchButton.backgroundColor = [UIColor colorWithRed:0.12 green:0.62 blue:0.34 alpha:1.0];
    self.launchButton.layer.cornerRadius = 10;
    self.launchButton.hidden = YES;
    [self.launchButton addTarget:self action:@selector(launchGameNow) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.crashCopyButton, self.retryButton, self.launchButton]];
    buttons.axis = UILayoutConstraintAxisHorizontal;
    buttons.spacing = 8;
    buttons.distribution = UIStackViewDistributionFillEqually;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.titleLabel, self.subtitleLabel, self.apiField,
        self.progressView, self.percentLabel, self.statusLabel,
        self.crashLogView, buttons
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [card.widthAnchor constraintLessThanOrEqualToConstant:520],
        [card.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.90],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
        [self.apiField.heightAnchor constraintEqualToConstant:34],
        [self.crashLogView.heightAnchor constraintEqualToConstant:115],
        [buttons.heightAnchor constraintEqualToConstant:38]
    ]];
}

- (void)handleCopyCrashLog {
    if (self.crashLogView.text.length > 0) {
        UIPasteboard.generalPasteboard.string = self.crashLogView.text;
        self.statusLabel.text = @"Crash log copied to clipboard! Paste it to debug.";
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.startedInitialCheck) return;
    self.startedInitialCheck = YES;

    NSURL *crashURL = RLCrashLogURL();
    NSString *prevCrash = [NSString stringWithContentsOfURL:crashURL encoding:NSUTF8StringEncoding error:nil];
    if (prevCrash.length > 0) {
        self.crashLogView.text = prevCrash;
        self.crashLogView.hidden = NO;
        self.crashCopyButton.hidden = NO;
        self.retryButton.hidden = NO;
        self.launchButton.hidden = ![ZonaAppleDataSync isGameDataReady];
        self.progressView.progress = [ZonaAppleDataSync isGameDataReady] ? 1.0f : 0.0f;
        self.percentLabel.text = [ZonaAppleDataSync isGameDataReady] ? @"100%" : @"0%";
        self.statusLabel.text = @"Previous boot crashed — screenshot/copy log below, or tap Launch Game to retry.";
        return;
    }

    [self runStartupCheck];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (NSURL *)resolvedAPIURL {
    NSString *trimmed = [self.apiField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length > 0) {
        [NSUserDefaults.standardUserDefaults setObject:trimmed forKey:RLCustomAPIURLKey];
        [NSUserDefaults.standardUserDefaults synchronize];
    }
    NSString *target = trimmed.length > 0 ? trimmed : RLAPIBase();
    return [NSURL URLWithString:target];
}

- (void)runStartupCheck {
    NSURL *apiURL = [self resolvedAPIURL];
    if (!apiURL) {
        self.statusLabel.text = @"Invalid API URL. Enter your server address (e.g. http://192.168.100.210:3332).";
        self.retryButton.hidden = NO;
        self.launchButton.hidden = ![ZonaAppleDataSync isGameDataReady];
        return;
    }

    self.retryButton.hidden = YES;
    self.launchButton.hidden = YES;
    self.statusLabel.text = @"Checking for game data updates...";

    __weak RLPrebootUpdaterController *weakSelf = self;
    [self.dataSync checkUpdateAvailableFromAPI:apiURL completion:^(BOOL needsUpdate, NSString * _Nullable remoteRevision, NSString *summary) {
        RLPrebootUpdaterController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.statusLabel.text = summary;
        if (!needsUpdate && [ZonaAppleDataSync isGameDataReady]) {
            strongSelf.progressView.progress = 1.0f;
            strongSelf.percentLabel.text = @"100%";
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf launchGameNow];
            });
            return;
        }
        [strongSelf startSync];
    }];
}

- (void)startSync {
    [self.apiField resignFirstResponder];
    NSURL *apiURL = [self resolvedAPIURL];
    if (!apiURL) {
        self.statusLabel.text = @"Invalid API URL.";
        self.retryButton.hidden = NO;
        return;
    }

    self.retryButton.hidden = YES;
    self.launchButton.hidden = YES;
    self.apiField.enabled = NO;
    UIApplication.sharedApplication.idleTimerDisabled = YES;

    __weak RLPrebootUpdaterController *weakSelf = self;
    [self.dataSync syncFromAPI:apiURL progress:^(double progress, NSString *message) {
        RLPrebootUpdaterController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.progressView.progress = (float)progress;
        strongSelf.percentLabel.text = [NSString stringWithFormat:@"%d%%", (int)(progress * 100.0 + 0.5)];
        strongSelf.statusLabel.text = message;
    } completion:^(BOOL success, NSString *message) {
        RLPrebootUpdaterController *strongSelf = weakSelf;
        if (!strongSelf) return;
        UIApplication.sharedApplication.idleTimerDisabled = NO;
        strongSelf.apiField.enabled = YES;
        strongSelf.statusLabel.text = message;
        if (success && [ZonaAppleDataSync isGameDataReady]) {
            strongSelf.progressView.progress = 1.0f;
            strongSelf.percentLabel.text = @"100%";
            strongSelf.statusLabel.text = @"Game data ready! Launching Real Life Roleplay...";
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf launchGameNow];
            });
        } else {
            strongSelf.retryButton.hidden = NO;
            strongSelf.launchButton.hidden = ![ZonaAppleDataSync isGameDataReady];
        }
    }];
}

- (void)launchGameNow {
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [[NSFileManager defaultManager] removeItemAtURL:RLCrashLogURL() error:nil];
    if (self.onReadyToBootGame) {
        void (^cb)(void) = self.onReadyToBootGame;
        self.onReadyToBootGame = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            cb();
        });
    }
}

@end

@interface RLPrebootGate : NSObject <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) UIWindow *gameWindow;
@property(nonatomic, strong) id<UIApplicationDelegate> realDelegate;
@property(nonatomic, weak) UIApplication *capturedApp;
@property(nonatomic, copy) NSDictionary *capturedLaunchOptions;
@property(nonatomic, assign) BOOL gameBooted;
+ (instancetype)shared;
- (void)bootRealGame;
@end

@implementation RLPrebootGate

+ (instancetype)shared {
    static RLPrebootGate *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [RLPrebootGate new]; });
    return instance;
}

- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    return UIInterfaceOrientationMaskLandscape;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.capturedApp = application;
    self.capturedLaunchOptions = launchOptions;

    RLPrebootUpdaterController *vc = [RLPrebootUpdaterController new];
    __weak RLPrebootGate *weakSelf = self;
    vc.onReadyToBootGame = ^{
        [weakSelf bootRealGame];
    };

    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.10 alpha:1.0];
    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)bootRealGame {
    if (self.gameBooted) return;
    self.gameBooted = YES;

    RLInstallCrashHandlers();
    gRLBootStage = "bypassRockstarMobile";
    RLInstallRockstarMobileBypass();
    gRLBootStage = "installLimitAdjuster";
    zonaapple::GTAIOSMappedEngine::shared().installModelLimitAdjusterHooks();
    gRLBootStage = "activateRedirect";

    // Activate GTA/SA-MP filesystem redirection only now that UIKit & downloaded data are ready.
    [ZonaApplePathRedirect activateRedirect];

    id<UIApplicationDelegate> delegate = self.realDelegate;
    UIApplication *app = self.capturedApp ?: UIApplication.sharedApplication;
    NSDictionary *launchOptions = self.capturedLaunchOptions;

    gRLBootStage = "restoreDelegate";
    if (delegate && gOrigSetDelegate) {
        gOrigSetDelegate(app, @selector(setDelegate:), delegate);
    }

    gRLBootStage = "createGameWindow";
    UIWindow *gameWindow = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.gameWindow = gameWindow;
    if ([delegate respondsToSelector:@selector(setWindow:)]) {
        [(id)delegate setWindow:gameWindow];
    }

    gRLBootStage = "loadStoryboard";
    NSString *sbName = NSBundle.mainBundle.infoDictionary[@"ZAOriginalMainStoryboard"];
    if ([sbName isKindOfClass:NSString.class] && sbName.length > 0) {
        UIStoryboard *sb = [UIStoryboard storyboardWithName:sbName bundle:NSBundle.mainBundle];
        UIViewController *initialVC = [sb instantiateInitialViewController];
        gameWindow.rootViewController = initialVC;
        SEL setVCSel = sel_registerName("setViewController:");
        if ([delegate respondsToSelector:setVCSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [(id)delegate performSelector:setVCSel withObject:initialVC];
#pragma clang diagnostic pop
        }
        [initialVC loadViewIfNeeded];
    }

    // Switch keyWindow to gameWindow and hide the preboot window BEFORE calling
    // GTA's didFinishLaunching so IOSViewController's EAGLView/IBOutlets are live.
    // Defer releasing oldWindow to the next runloop tick so UIKit's UpdateCycle
    // never touches a deallocated window mid-pass.
    gRLBootStage = "makeGameWindowKey";
    UIWindow *oldWindow = self.window;
    self.window = nil;
    [gameWindow makeKeyAndVisible];
    oldWindow.hidden = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        oldWindow.rootViewController = nil;
    });

    gRLBootStage = "willFinishLaunching";
    if ([delegate respondsToSelector:@selector(application:willFinishLaunchingWithOptions:)]) {
        [delegate application:app willFinishLaunchingWithOptions:launchOptions];
    }
    gRLBootStage = "didFinishLaunching";
    if ([delegate respondsToSelector:@selector(application:didFinishLaunchingWithOptions:)]) {
        [delegate application:app didFinishLaunchingWithOptions:launchOptions];
    }

    gRLBootStage = "syncDelegateWindow";
    if ([delegate respondsToSelector:@selector(window)]) {
        UIWindow *delegateWin = [(id)delegate window];
        if (delegateWin && delegateWin != gameWindow) {
            self.gameWindow = delegateWin;
            [delegateWin makeKeyAndVisible];
        }
    }

    gRLBootStage = "didBecomeActive";
    if ([delegate respondsToSelector:@selector(applicationDidBecomeActive:)]) {
        [delegate applicationDidBecomeActive:app];
    }

    // IMPORTANT: Do NOT nil out self.realDelegate! UIApplication.delegate is weak/assign,
    // so RLPrebootGate MUST retain IOSAppDelegate for the lifetime of the app (just as
    // UIApplicationMain does), otherwise UIKitCore UpdateCycle crashes with SIGSEGV!
    self.capturedLaunchOptions = nil;

    gRLBootStage = "installRuntimeUI";
    [[ZonaAppleRuntimeUI shared] installWhenReady];
    gRLBootStage = "running";
}

@end

static void RLHookedSetDelegate(id self, SEL _cmd, id<UIApplicationDelegate> delegate) {
    if (!delegate || delegate == [RLPrebootGate shared] || gDelegateReplaced) {
        if (gOrigSetDelegate) gOrigSetDelegate(self, _cmd, delegate);
        return;
    }
    gDelegateReplaced = YES;
    [RLPrebootGate shared].realDelegate = delegate;
    if (gOrigSetDelegate) {
        gOrigSetDelegate(self, _cmd, [RLPrebootGate shared]);
    }
}

static BOOL RLNeedsPrebootUpdaterGate(void) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary ?: @{};
    NSString *sb = info[@"ZAOriginalMainStoryboard"];
    if ([sb isKindOfClass:NSString.class] && sb.length > 0) return YES;
    return [info[@"ZASlimIPA"] respondsToSelector:@selector(boolValue)] && [info[@"ZASlimIPA"] boolValue];
}

extern "C" __attribute__((visibility("default"))) const char *zonaapple_runtime_build(void) {
    return "Real Life Roleplay GTA-host runtime 1.0.0 / SA-MP 0.3.7-R4 + Flutter + W^X Hooks";
}

extern "C" __attribute__((visibility("default"))) int zonaapple_runtime_gameplay_ready(void) {
    return zonaapple::GTAIOSBridge::shared().inspect().gameplayBridgeReady ? 1 : 0;
}

__attribute__((constructor)) static void ZonaAppleInjectedBootstrap(void) {
    @autoreleasepool {
        if (RLNeedsPrebootUpdaterGate()) {
            Method m = class_getInstanceMethod(UIApplication.class, @selector(setDelegate:));
            if (m) {
                gOrigSetDelegate = (RLSetDelegateIMP)method_getImplementation(m);
                method_setImplementation(m, (IMP)RLHookedSetDelegate);
                return;
            }
        }
        RLInstallRockstarMobileBypass();
        [ZonaApplePathRedirect activateRedirect];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[ZonaAppleRuntimeUI shared] installWhenReady];
        });
    }
}
