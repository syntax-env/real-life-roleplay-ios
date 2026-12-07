#import "RealLifeEffectsIOS.h"
#import "ZonaApplePathRedirect.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace zonaapple {
namespace {

constexpr float kPi = 3.14159265358979323846f;
constexpr float kTwoPi = 6.28318530717958647692f;
constexpr uint16_t kMaxZones = 64;
constexpr size_t kMaxBursts = 16;

const auto gEpoch = std::chrono::steady_clock::now();
double nowSeconds() {
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - gEpoch).count();
}

template <typename T>
bool readLE(const uint8_t* data, size_t len, size_t& off, T& out) {
    if (off + sizeof(T) > len) return false;
    std::memcpy(&out, data + off, sizeof(T));
    off += sizeof(T);
    return true;
}

UIColor* colorFromRGBA(uint32_t rgba, float alphaMul = 1.0f) {
    CGFloat r = ((rgba >> 24) & 0xFFu) / 255.0;
    CGFloat g = ((rgba >> 16) & 0xFFu) / 255.0;
    CGFloat b = ((rgba >> 8) & 0xFFu) / 255.0;
    CGFloat a = ((rgba & 0xFFu) / 255.0) * alphaMul;
    return [UIColor colorWithRed:r green:g blue:b alpha:std::max<CGFloat>(0.0, std::min<CGFloat>(1.0, a))];
}

uint32_t defaultTierColor(uint8_t tier) {
    switch (tier) {
        case 1: return 0x6EC8FFFFu; // 1 kill: ice blue
        case 2: return 0x46FF9CFFu; // 2 kills: emerald
        case 3: return 0xFFD246FFu; // 3 kills: gold
        case 4: return 0xFF7A2EFFu; // 4 kills: blaze orange
        case 5: return 0xFF283CFFu; // 5+ ACE: crimson
        default: return 0x6EC8FFFFu;
    }
}

NSString* tierTitle(uint8_t tier) {
    switch (tier) {
        case 1: return @"KILL";
        case 2: return @"DOUBLE KILL";
        case 3: return @"TRIPLE KILL";
        case 4: return @"QUAD KILL";
        case 5: return @"ACE";
        default: return @"KILL";
    }
}

// ============================================================================
// ZoneDome State (Packet 253)
// ============================================================================
struct ZoneState {
    bool active = false;
    uint8_t style = 0; // 0=dome, 1=cyl, 2=sphere, 3=dome_pulse, 4=cyl_pulse
    uint8_t flags = 0x02;
    float x = 0, y = 0, z = 0;
    float radius = 10.0f;
    float startRadius = 10.0f;
    float targetRadius = 10.0f;
    float height = 30.0f;
    uint32_t colorRGBA = 0x1E90FF58u;
    float shrinkDuration = 0.0f;
    double shrinkStartSec = 0.0;
    float pulseSpeed = 1.0f;
};

// ============================================================================
// KillFx / KillStack State (Packet 252)
// ============================================================================
struct KillBannerState {
    bool active = false;
    bool isOverhead = false;
    uint16_t targetPlayerId = 0xFFFF;
    uint8_t tier = 1;
    float scale = 1.0f;
    float zOffset = 0.55f;
    uint32_t colorRGBA = 0x6EC8FFFFu;
    double startSec = 0.0;
    double durationSec = 2.4;
};

struct KillWorldBurst {
    bool active = false;
    float x = 0, y = 0, z = 0;
    uint32_t colorRGBA = 0x6EC8FFFFu;
    double startSec = 0.0;
    double durationSec = 1.15;
};

std::mutex gFxMutex;
std::array<ZoneState, kMaxZones> gZones{};
KillBannerState gBanner{};
std::array<KillWorldBurst, kMaxBursts> gBursts{};
size_t gNextBurstSlot = 0;

// UIKit / CoreAnimation overlay views (main thread only)
CAShapeLayer* gDomeFillLowerLayer = nil;
CAShapeLayer* gDomeFillMidLayer = nil;
CAShapeLayer* gDomeFillUpperLayer = nil;
CAShapeLayer* gDomeStrokeLayer = nil;
CAShapeLayer* gBurstLayer = nil;
UIImageView* gKillImageView = nil;
UILabel* gKillFallbackBadge = nil;
AVAudioPlayer* gKillAudioPlayer = nil;
uint8_t gLastBannerTier = 0;
int gLastBannerFrame = -1;

NSString* resolveAssetFile(NSString* relativePath) {
    NSFileManager* fm = NSFileManager.defaultManager;
    NSURL* dataRoot = ZonaApplePathRedirect.gameDataDirectory;
    if (dataRoot) {
        NSString* ext = [dataRoot URLByAppendingPathComponent:relativePath].path;
        if ([fm fileExistsAtPath:ext]) return ext;
    }
    NSString* bundlePath = [[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"RLAssets"]
                            stringByAppendingPathComponent:relativePath];
    if ([fm fileExistsAtPath:bundlePath]) return bundlePath;
    NSString* bundleDirect = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:relativePath];
    if ([fm fileExistsAtPath:bundleDirect]) return bundleDirect;
    return nil;
}

void playKillSoundMain(uint8_t tier, float volume) {
    NSString* rel = [NSString stringWithFormat:@"resource/sounds/kill_%u.mp3", (unsigned)tier];
    NSString* path = resolveAssetFile(rel);
    if (!path) return;
    NSError* err = nil;
    NSURL* url = [NSURL fileURLWithPath:path];
    AVAudioPlayer* player = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&err];
    if (!player || err) return;
    player.volume = std::max(0.0f, std::min(1.0f, volume));
    [player prepareToPlay];
    [player play];
    gKillAudioPlayer = player;
}

struct CameraBasis {
    GTAVec3 pos;
    float fx, fy, fz;
    float rx, ry, rz;
    float ux, uy, uz;
    float tanHalfH;
    float tanHalfV;
    CGFloat w, h;
};

inline CGPoint projectCamSpace(const CameraBasis& cam, float cx, float cy, float depth) {
    CGFloat sx = (0.5 + 0.5 * (cx / (depth * cam.tanHalfH))) * cam.w;
    CGFloat sy = (0.5 - 0.5 * (cy / (depth * cam.tanHalfV))) * cam.h;
    if (!std::isfinite(sx)) sx = 0.0;
    if (!std::isfinite(sy)) sy = 0.0;
    const CGFloat maxSpan = 4096.0;
    if (sx < -maxSpan) sx = -maxSpan;
    if (sx > cam.w + maxSpan) sx = cam.w + maxSpan;
    if (sy < -maxSpan) sy = -maxSpan;
    if (sy > cam.h + maxSpan) sy = cam.h + maxSpan;
    return CGPointMake(sx, sy);
}

inline GTAVec3 worldToCam(const CameraBasis& cam, float wx, float wy, float wz) {
    const float dx = wx - cam.pos.x;
    const float dy = wy - cam.pos.y;
    const float dz = wz - cam.pos.z;
    return {
        dx * cam.rx + dy * cam.ry + dz * cam.rz,
        dx * cam.ux + dy * cam.uy + dz * cam.uz,
        dx * cam.fx + dy * cam.fy + dz * cam.fz
    };
}

// Clips a 3D quad against camera near plane (z >= kNear) and appends the projected polygon.
void addClippedQuadToPath(CGMutablePathRef path, const CameraBasis& cam,
                          const GTAVec3& w0, const GTAVec3& w1,
                          const GTAVec3& w2, const GTAVec3& w3) {
    constexpr float kNear = 0.25f;
    GTAVec3 inPts[4] = {
        worldToCam(cam, w0.x, w0.y, w0.z),
        worldToCam(cam, w1.x, w1.y, w1.z),
        worldToCam(cam, w2.x, w2.y, w2.z),
        worldToCam(cam, w3.x, w3.y, w3.z),
    };
    GTAVec3 clipped[8];
    int outCount = 0;
    for (int i = 0; i < 4; ++i) {
        const GTAVec3& a = inPts[i];
        const GTAVec3& b = inPts[(i + 1) & 3];
        const bool aIn = (a.z >= kNear);
        const bool bIn = (b.z >= kNear);
        if (aIn) {
            clipped[outCount++] = a;
            if (!bIn) {
                const float t = (kNear - a.z) / (b.z - a.z);
                clipped[outCount++] = { a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, kNear };
            }
        } else if (bIn) {
            const float t = (kNear - a.z) / (b.z - a.z);
            clipped[outCount++] = { a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, kNear };
        }
    }
    if (outCount < 3) return;
    CGPoint p0 = projectCamSpace(cam, clipped[0].x, clipped[0].y, clipped[0].z);
    CGPathMoveToPoint(path, nullptr, p0.x, p0.y);
    for (int i = 1; i < outCount; ++i) {
        CGPoint pi = projectCamSpace(cam, clipped[i].x, clipped[i].y, clipped[i].z);
        CGPathAddLineToPoint(path, nullptr, pi.x, pi.y);
    }
    CGPathCloseSubpath(path);
}

bool projectWorldPoint(const CameraBasis& cam, float wx, float wy, float wz, CGPoint& outPt, float* outDepth = nullptr) {
    const GTAVec3 c = worldToCam(cam, wx, wy, wz);
    if (c.z <= 0.25f) return false;
    outPt = projectCamSpace(cam, c.x, c.y, c.z);
    if (outDepth) *outDepth = c.z;
    return true;
}

void addWorldRingToPath(CGMutablePathRef path, const CameraBasis& cam,
                        float cx, float cy, float cz, float radius, int segments) {
    if (radius <= 0.05f || segments < 8) return;
    constexpr float kNear = 0.25f;
    GTAVec3 prevC = worldToCam(cam, cx + radius, cy, cz);
    for (int i = 1; i <= segments; ++i) {
        const float a = (static_cast<float>(i) / static_cast<float>(segments)) * kTwoPi;
        const GTAVec3 curC = worldToCam(cam, cx + radius * std::cos(a), cy + radius * std::sin(a), cz);
        GTAVec3 p0 = prevC, p1 = curC;
        const bool in0 = (p0.z >= kNear);
        const bool in1 = (p1.z >= kNear);
        if (in0 || in1) {
            if (!in0) {
                const float t = (kNear - p0.z) / (p1.z - p0.z);
                p0 = { p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t, kNear };
            } else if (!in1) {
                const float t = (kNear - p0.z) / (p1.z - p0.z);
                p1 = { p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t, kNear };
            }
            const CGPoint s0 = projectCamSpace(cam, p0.x, p0.y, p0.z);
            const CGPoint s1 = projectCamSpace(cam, p1.x, p1.y, p1.z);
            CGPathMoveToPoint(path, nullptr, s0.x, s0.y);
            CGPathAddLineToPoint(path, nullptr, s1.x, s1.y);
        }
        prevC = curC;
    }
}

} // namespace

RealLifeEffectsIOS& RealLifeEffectsIOS::shared() {
    static RealLifeEffectsIOS instance;
    return instance;
}

void RealLifeEffectsIOS::onZoneDomePacket(const uint8_t* data, size_t length) {
    if (!data || length < 2) return;
    size_t off = 0;
    uint8_t pktId = 0;
    if (!readLE(data, length, off, pktId)) return;
    if (pktId == 40) {
        uint32_t ts = 0;
        if (!readLE(data, length, off, ts) || !readLE(data, length, off, pktId)) return;
    }
    if (pktId != 253) return;
    uint8_t sub = 0;
    if (!readLE(data, length, off, sub)) return;

    std::lock_guard<std::mutex> lock(gFxMutex);
    switch (sub) {
        case 1: { // SUB_UPSERT
            uint16_t zoneId = 0;
            uint8_t style = 0, flags = 0;
            float x = 0, y = 0, z = 0, r = 0, h = 0;
            uint32_t col = 0;
            float targetR = 0, shrinkDur = 0, pulseSpeed = 1.0f;
            if (!readLE(data, length, off, zoneId) || !readLE(data, length, off, style) ||
                !readLE(data, length, off, flags) || !readLE(data, length, off, x) ||
                !readLE(data, length, off, y) || !readLE(data, length, off, z) ||
                !readLE(data, length, off, r) || !readLE(data, length, off, h) ||
                !readLE(data, length, off, col) || !readLE(data, length, off, targetR) ||
                !readLE(data, length, off, shrinkDur) || !readLE(data, length, off, pulseSpeed)) {
                return;
            }
            if (zoneId >= kMaxZones) return;
            auto& zn = gZones[zoneId];
            zn.active = true;
            zn.style = style;
            zn.flags = flags;
            zn.x = x; zn.y = y; zn.z = z;
            zn.radius = r;
            zn.startRadius = r;
            zn.targetRadius = (targetR > 0.0f) ? targetR : r;
            zn.height = (h > 0.5f) ? h : r;
            zn.colorRGBA = col;
            zn.shrinkDuration = (shrinkDur > 0.0f) ? shrinkDur : 0.0f;
            zn.shrinkStartSec = nowSeconds();
            zn.pulseSpeed = pulseSpeed;
            break;
        }
        case 2: { // SUB_SHRINK
            uint16_t zoneId = 0;
            float targetR = 0, shrinkDur = 0;
            if (!readLE(data, length, off, zoneId) || !readLE(data, length, off, targetR) ||
                !readLE(data, length, off, shrinkDur)) return;
            if (zoneId >= kMaxZones || !gZones[zoneId].active) return;
            auto& zn = gZones[zoneId];
            const double now = nowSeconds();
            float curR = zn.radius;
            if (zn.shrinkDuration > 0.001f) {
                float t = std::max(0.0f, std::min(1.0f, static_cast<float>((now - zn.shrinkStartSec) / zn.shrinkDuration)));
                curR = zn.startRadius + (zn.targetRadius - zn.startRadius) * t;
            }
            zn.radius = curR;
            zn.startRadius = curR;
            zn.targetRadius = targetR;
            zn.shrinkDuration = std::max(0.0f, shrinkDur);
            zn.shrinkStartSec = now;
            break;
        }
        case 3: { // SUB_SET_COLOR
            uint16_t zoneId = 0;
            uint32_t col = 0;
            if (!readLE(data, length, off, zoneId) || !readLE(data, length, off, col)) return;
            if (zoneId < kMaxZones && gZones[zoneId].active) gZones[zoneId].colorRGBA = col;
            break;
        }
        case 4: { // SUB_DESTROY
            uint16_t zoneId = 0;
            if (!readLE(data, length, off, zoneId)) return;
            if (zoneId < kMaxZones) gZones[zoneId].active = false;
            break;
        }
        case 5: { // SUB_CLEAR_ALL
            for (auto& zn : gZones) zn.active = false;
            break;
        }
        default: break;
    }
}

void RealLifeEffectsIOS::onKillFxPacket(const uint8_t* data, size_t length) {
    if (!data || length < 2 || data[0] != 252) return;
    size_t off = 1;
    uint8_t sub = 0;
    if (!readLE(data, length, off, sub)) return;

    switch (sub) {
        case 1: { // SUB_TRIGGER
            uint8_t tier = 1, flags = 0x07;
            float x = 0, y = 0, z = 0, scale = 1.0f, vol = 1.0f;
            uint32_t col = 0;
            if (!readLE(data, length, off, tier) || !readLE(data, length, off, flags) ||
                !readLE(data, length, off, x) || !readLE(data, length, off, y) ||
                !readLE(data, length, off, z) || !readLE(data, length, off, col) ||
                !readLE(data, length, off, scale) || !readLE(data, length, off, vol)) return;
            const uint8_t clampedTier = std::max<uint8_t>(1, std::min<uint8_t>(5, tier));
            const uint32_t resolvedCol = col ? col : defaultTierColor(clampedTier);
            const float resolvedScale = (scale > 0.05f) ? std::max(0.3f, std::min(2.5f, scale)) : 1.0f;
            const double now = nowSeconds();
            {
                std::lock_guard<std::mutex> lock(gFxMutex);
                if (flags & 0x01) {
                    gBanner.active = true;
                    gBanner.isOverhead = false;
                    gBanner.targetPlayerId = 0xFFFF;
                    gBanner.tier = clampedTier;
                    gBanner.scale = resolvedScale;
                    gBanner.colorRGBA = resolvedCol;
                    gBanner.startSec = now;
                    gBanner.durationSec = 2.4;
                }
                if (flags & 0x04) {
                    auto& b = gBursts[gNextBurstSlot++ % kMaxBursts];
                    b.active = true;
                    b.x = x; b.y = y; b.z = z;
                    b.colorRGBA = resolvedCol;
                    b.startSec = now;
                    b.durationSec = 1.15;
                }
            }
            if (flags & 0x02) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    playKillSoundMain(clampedTier, vol);
                });
            }
            break;
        }
        case 2: { // SUB_STOP
            std::lock_guard<std::mutex> lock(gFxMutex);
            gBanner.active = false;
            dispatch_async(dispatch_get_main_queue(), ^{ [gKillAudioPlayer stop]; gKillAudioPlayer = nil; });
            break;
        }
        case 3: { // SUB_CLEAR_ALL
            clearAll();
            break;
        }
        case 4: { // SUB_OVERHEAD
            uint16_t targetPid = 0xFFFF;
            uint8_t tier = 5;
            float scale = 1.0f, zOff = 0.55f;
            if (!readLE(data, length, off, targetPid) || !readLE(data, length, off, tier) ||
                !readLE(data, length, off, scale) || !readLE(data, length, off, zOff)) return;
            const uint8_t clampedTier = std::max<uint8_t>(1, std::min<uint8_t>(5, tier));
            std::lock_guard<std::mutex> lock(gFxMutex);
            gBanner.active = true;
            gBanner.isOverhead = true;
            gBanner.targetPlayerId = targetPid;
            gBanner.tier = clampedTier;
            gBanner.scale = (scale > 0.05f) ? std::max(0.3f, std::min(2.5f, scale)) : 1.0f;
            gBanner.zOffset = (zOff > -1.0f && zOff < 4.0f) ? zOff : 0.55f;
            gBanner.colorRGBA = defaultTierColor(clampedTier);
            gBanner.startSec = nowSeconds();
            gBanner.durationSec = 2.6;
            break;
        }
        default: break;
    }
}

void RealLifeEffectsIOS::clearAll() {
    {
        std::lock_guard<std::mutex> lock(gFxMutex);
        for (auto& zn : gZones) zn.active = false;
        gBanner.active = false;
        for (auto& b : gBursts) b.active = false;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [gKillAudioPlayer stop];
        gKillAudioPlayer = nil;
        gDomeFillLowerLayer.path = nil;
        gDomeFillMidLayer.path = nil;
        gDomeFillUpperLayer.path = nil;
        gDomeStrokeLayer.path = nil;
        gBurstLayer.path = nil;
        gKillImageView.hidden = YES;
        gKillFallbackBadge.hidden = YES;
    });
}

void RealLifeEffectsIOS::renderOverlay(UIView* hostLayer,
                                       const GTAVec3& camPos,
                                       const GTAVec3& camLook,
                                       const std::vector<SampRemoteNameTag>& remoteTags,
                                       const GTAVec3& localPos,
                                       bool hasLocalPos) {
    if (!hostLayer) return;
    const CGSize bounds = hostLayer.bounds.size;
    if (bounds.width < 10 || bounds.height < 10) return;

    // Ensure layers/views exist
    if (!gDomeFillLowerLayer) {
        gDomeFillUpperLayer = [CAShapeLayer layer];
        gDomeFillUpperLayer.zPosition = -12;
        [hostLayer.layer insertSublayer:gDomeFillUpperLayer atIndex:0];

        gDomeFillMidLayer = [CAShapeLayer layer];
        gDomeFillMidLayer.zPosition = -11;
        [hostLayer.layer insertSublayer:gDomeFillMidLayer atIndex:1];

        gDomeFillLowerLayer = [CAShapeLayer layer];
        gDomeFillLowerLayer.zPosition = -10;
        [hostLayer.layer insertSublayer:gDomeFillLowerLayer atIndex:2];

        gDomeStrokeLayer = [CAShapeLayer layer];
        gDomeStrokeLayer.fillColor = UIColor.clearColor.CGColor;
        gDomeStrokeLayer.lineWidth = 2.2;
        gDomeStrokeLayer.zPosition = -9;
        [hostLayer.layer insertSublayer:gDomeStrokeLayer atIndex:3];

        gBurstLayer = [CAShapeLayer layer];
        gBurstLayer.fillColor = UIColor.clearColor.CGColor;
        gBurstLayer.lineWidth = 2.2;
        gBurstLayer.zPosition = -8;
        [hostLayer.layer insertSublayer:gBurstLayer atIndex:4];
    }
    if (!gKillImageView) {
        gKillImageView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 180, 180)];
        gKillImageView.contentMode = UIViewContentModeScaleAspectFit;
        gKillImageView.userInteractionEnabled = NO;
        gKillImageView.hidden = YES;
        gKillImageView.layer.zPosition = 50;
        [hostLayer addSubview:gKillImageView];

        gKillFallbackBadge = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 170, 34)];
        gKillFallbackBadge.textAlignment = NSTextAlignmentCenter;
        gKillFallbackBadge.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightBlack];
        gKillFallbackBadge.layer.cornerRadius = 17.0;
        gKillFallbackBadge.layer.masksToBounds = YES;
        gKillFallbackBadge.layer.borderWidth = 1.8;
        gKillFallbackBadge.userInteractionEnabled = NO;
        gKillFallbackBadge.hidden = YES;
        gKillFallbackBadge.layer.zPosition = 51;
        [hostLayer addSubview:gKillFallbackBadge];
    }

    // Snapshot state
    std::vector<ZoneState> activeZones;
    KillBannerState banner{};
    std::vector<KillWorldBurst> activeBursts;
    const double now = nowSeconds();
    {
        std::lock_guard<std::mutex> lock(gFxMutex);
        for (const auto& zn : gZones) {
            if (zn.active) activeZones.push_back(zn);
        }
        if (gBanner.active) {
            if (now - gBanner.startSec >= gBanner.durationSec) {
                gBanner.active = false;
            } else {
                banner = gBanner;
            }
        }
        for (auto& b : gBursts) {
            if (!b.active) continue;
            if (now - b.startSec >= b.durationSec) {
                b.active = false;
            } else {
                activeBursts.push_back(b);
            }
        }
    }

    // Build camera basis
    float fx = camLook.x - camPos.x, fy = camLook.y - camPos.y, fz = camLook.z - camPos.z;
    const float flen = std::sqrt(fx * fx + fy * fy + fz * fz);
    if (flen < 1e-4f) return;
    fx /= flen; fy /= flen; fz /= flen;
    float rx = fy, ry = -fx, rz = 0.0f;
    const float rlen = std::sqrt(rx * rx + ry * ry);
    if (rlen < 1e-4f) { rx = 1.0f; ry = 0.0f; } else { rx /= rlen; ry /= rlen; }
    CameraBasis cam{};
    cam.pos = camPos;
    cam.fx = fx; cam.fy = fy; cam.fz = fz;
    cam.rx = rx; cam.ry = ry; cam.rz = rz;
    cam.ux = ry * fz - rz * fy;
    cam.uy = rz * fx - rx * fz;
    cam.uz = rx * fy - ry * fx;
    cam.w = bounds.width;
    cam.h = bounds.height;
    cam.tanHalfH = 0.7002075f;
    cam.tanHalfV = cam.tanHalfH / std::max(0.5f, static_cast<float>(bounds.width / bounds.height));

    // --- 1. Render ZoneDomes (matches PC & Android ZoneDome.cpp) ---
    if (activeZones.empty()) {
        gDomeFillLowerLayer.path = nil;
        gDomeFillMidLayer.path = nil;
        gDomeFillUpperLayer.path = nil;
        gDomeStrokeLayer.path = nil;
    } else {
        CGMutablePathRef strokePath = CGPathCreateMutable();
        CGMutablePathRef lowerPath  = CGPathCreateMutable();
        CGMutablePathRef midPath    = CGPathCreateMutable();
        CGMutablePathRef upperPath  = CGPathCreateMutable();
        uint32_t primaryCol = activeZones[0].colorRGBA;
        uint8_t primaryFlags = activeZones[0].flags;
        float primaryPulse = 1.0f;
        for (const auto& zn : activeZones) {
            float curR = zn.radius;
            if (zn.shrinkDuration > 0.001f) {
                float t = std::max(0.0f, std::min(1.0f, static_cast<float>((now - zn.shrinkStartSec) / zn.shrinkDuration)));
                curR = zn.startRadius + (zn.targetRadius - zn.startRadius) * t;
            }
            if (curR < 0.25f) continue;
            const bool isPulse = (zn.style == 3 || zn.style == 4);
            const float pulse = isPulse ? (0.78f + 0.22f * std::sin(static_cast<float>(now) * zn.pulseSpeed * 3.2f)) : 1.0f;
            primaryCol = zn.colorRGBA;
            primaryFlags = zn.flags;
            primaryPulse = pulse;

            const bool isCyl = (zn.style == 1 || zn.style == 4);
            const bool isSphere = (zn.style == 2);
            const bool wantWire = (zn.flags & 0x10) != 0; // FLAG_WIRE_GRID
            const float domeH = (zn.height > 0.5f) ? zn.height : curR;

            // Smooth translucent dome/cylinder wall split into 3 altitude bands (lower / mid / upper)
            // with full 3D near-plane clipping so standing inside the zone shows the complete canopy.
            const int kRings = 9;
            const int kSlices = 36;
            const float minAng = isSphere ? (-kPi * 0.5f) : -0.18f; // extend slightly below z like Android (-0.35)
            const float maxAng = kPi * 0.5f;
            for (int r = 0; r < kRings; ++r) {
                const float f0 = static_cast<float>(r) / static_cast<float>(kRings);
                const float f1 = static_cast<float>(r + 1) / static_cast<float>(kRings);
                const float ang0 = minAng + f0 * (maxAng - minAng);
                const float ang1 = minAng + f1 * (maxAng - minAng);
                const float z0 = isCyl ? (zn.z - 2.0f + (domeH + 2.0f) * f0) : (zn.z + domeH * std::sin(ang0));
                const float z1 = isCyl ? (zn.z - 2.0f + (domeH + 2.0f) * f1) : (zn.z + domeH * std::sin(ang1));
                const float r0 = isCyl ? curR : (curR * std::cos(ang0));
                const float r1 = isCyl ? curR : (curR * std::cos(ang1));
                CGMutablePathRef targetBand = (r < 3) ? lowerPath : ((r < 6) ? midPath : upperPath);
                for (int s = 0; s < kSlices; ++s) {
                    const float t0 = (static_cast<float>(s) / static_cast<float>(kSlices)) * kTwoPi;
                    const float t1 = (static_cast<float>(s + 1) / static_cast<float>(kSlices)) * kTwoPi;
                    const float c0 = std::cos(t0), s0 = std::sin(t0);
                    const float c1 = std::cos(t1), s1 = std::sin(t1);
                    addClippedQuadToPath(
                        targetBand, cam,
                        { zn.x + r0 * c0, zn.y + r0 * s0, z0 },
                        { zn.x + r0 * c1, zn.y + r0 * s1, z0 },
                        { zn.x + r1 * c1, zn.y + r1 * s1, z1 },
                        { zn.x + r1 * c0, zn.y + r1 * s0, z1 });
                }
            }

            // Glowing ground base ring (matches Android RenderBaseRing at zn.z - 0.15f)
            addWorldRingToPath(strokePath, cam, zn.x, zn.y, zn.z - 0.15f, curR, 64);

            // Only draw wireframe ribs/rings when FLAG_WIRE_GRID (0x10) is set
            if (wantWire) {
                for (int r = 1; r <= 3; ++r) {
                    const float frac = static_cast<float>(r) / 4.0f;
                    const float ringZ = isCyl ? (zn.z + domeH * frac) : (zn.z + domeH * std::sin(frac * (kPi * 0.5f)));
                    const float ringR = isCyl ? curR : (curR * std::cos(frac * (kPi * 0.5f)));
                    addWorldRingToPath(strokePath, cam, zn.x, zn.y, ringZ, ringR, 40);
                }
            }
        }
        const float serverAlpha = static_cast<float>(primaryCol & 0xFFu) / 255.0f;
        const float baseA = std::max(0.18f, std::min(0.45f, serverAlpha * 1.05f)) * primaryPulse;
        const bool fadeTop = (primaryFlags & 0x04) != 0; // FLAG_FADE_TOP
        gDomeFillLowerLayer.fillRule = kCAFillRuleNonZero;
        gDomeFillLowerLayer.fillColor = colorFromRGBA(primaryCol, baseA).CGColor;
        gDomeFillLowerLayer.path = lowerPath;

        gDomeFillMidLayer.fillRule = kCAFillRuleNonZero;
        gDomeFillMidLayer.fillColor = colorFromRGBA(primaryCol, baseA * (fadeTop ? 0.68f : 0.88f)).CGColor;
        gDomeFillMidLayer.path = midPath;

        gDomeFillUpperLayer.fillRule = kCAFillRuleNonZero;
        gDomeFillUpperLayer.fillColor = colorFromRGBA(primaryCol, baseA * (fadeTop ? 0.38f : 0.72f)).CGColor;
        gDomeFillUpperLayer.path = upperPath;

        gDomeStrokeLayer.lineWidth = 2.4;
        gDomeStrokeLayer.strokeColor = colorFromRGBA(primaryCol, 0.88f * primaryPulse).CGColor;
        gDomeStrokeLayer.shadowColor = colorFromRGBA(primaryCol, 1.0f).CGColor;
        gDomeStrokeLayer.shadowOffset = CGSizeZero;
        gDomeStrokeLayer.shadowRadius = 6.0;
        gDomeStrokeLayer.shadowOpacity = 0.80;
        gDomeStrokeLayer.path = strokePath;

        CGPathRelease(strokePath);
        CGPathRelease(lowerPath);
        CGPathRelease(midPath);
        CGPathRelease(upperPath);
    }

    // --- 2. Render KillFx 3D World Bursts ---
    if (activeBursts.empty()) {
        gBurstLayer.path = nil;
    } else {
        CGMutablePathRef bPath = CGPathCreateMutable();
        uint32_t bCol = activeBursts.back().colorRGBA;
        float bAlpha = 1.0f;
        for (const auto& b : activeBursts) {
            const float t = static_cast<float>((now - b.startSec) / b.durationSec);
            bCol = b.colorRGBA;
            bAlpha = std::max(0.0f, 1.0f - t);
            const float r1 = 0.35f + t * 2.4f;
            const float r2 = 0.15f + t * 1.4f;
            addWorldRingToPath(bPath, cam, b.x, b.y, b.z + 0.10f, r1, 28);
            addWorldRingToPath(bPath, cam, b.x, b.y, b.z + 0.12f, r2, 24);
            // 8 rising sparks
            for (int k = 0; k < 8; ++k) {
                const float ang = (static_cast<float>(k) / 8.0f) * kTwoPi + t * 1.4f;
                const float sr = 0.35f + t * 0.9f;
                const float sz = b.z + 0.25f + t * 2.2f;
                CGPoint p0, p1;
                if (projectWorldPoint(cam, b.x + sr * std::cos(ang), b.y + sr * std::sin(ang), sz, p0) &&
                    projectWorldPoint(cam, b.x + sr * std::cos(ang), b.y + sr * std::sin(ang), sz + 0.32f, p1)) {
                    CGPathMoveToPoint(bPath, nullptr, p0.x, p0.y);
                    CGPathAddLineToPoint(bPath, nullptr, p1.x, p1.y);
                }
            }
        }
        gBurstLayer.strokeColor = colorFromRGBA(bCol, bAlpha).CGColor;
        gBurstLayer.path = bPath;
        CGPathRelease(bPath);
    }

    // --- 3. Render KillStack 2D Banner / Overhead Emblem ---
    if (!banner.active) {
        gKillImageView.hidden = YES;
        gKillFallbackBadge.hidden = YES;
        gLastBannerFrame = -1;
        return;
    }

    const double elapsed = now - banner.startSec;
    const float fade = (elapsed > banner.durationSec - 0.35)
        ? std::max(0.0f, static_cast<float>((banner.durationSec - elapsed) / 0.35))
        : 1.0f;
    const int frameIdx = std::max(1, std::min(60, 1 + static_cast<int>(elapsed * 30.0)));

    CGPoint centerPt = CGPointMake(bounds.width * 0.5, bounds.height - 96.0);
    if (banner.isOverhead) {
        GTAVec3 targetWorld{};
        bool found = false;
        if (banner.targetPlayerId == 0xFFFF && hasLocalPos) {
            targetWorld = localPos;
            found = true;
        } else {
            for (const auto& tag : remoteTags) {
                if (tag.playerId == banner.targetPlayerId) {
                    targetWorld = {tag.x, tag.y, tag.z};
                    found = true;
                    break;
                }
            }
        }
        if (!found || !projectWorldPoint(cam, targetWorld.x, targetWorld.y, targetWorld.z + 1.15f + banner.zOffset, centerPt)) {
            gKillImageView.hidden = YES;
            gKillFallbackBadge.hidden = YES;
            return;
        }
    }

    if (gLastBannerTier != banner.tier || gLastBannerFrame != frameIdx) {
        gLastBannerTier = banner.tier;
        gLastBannerFrame = frameIdx;
        NSString* rel = [NSString stringWithFormat:@"killstack/%u/frame_%03d.png", (unsigned)banner.tier, frameIdx];
        NSString* path = resolveAssetFile(rel);
        UIImage* img = path ? [UIImage imageWithContentsOfFile:path] : nil;
        if (img) {
            gKillImageView.image = img;
        } else if (frameIdx == 1) {
            gKillImageView.image = nil;
        }
    }

    if (gKillImageView.image) {
        const CGFloat sz = (banner.isOverhead ? 92.0 : 156.0) * banner.scale;
        gKillImageView.bounds = CGRectMake(0, 0, sz, sz);
        gKillImageView.layer.position = centerPt;
        gKillImageView.alpha = fade;
        gKillImageView.hidden = NO;
        gKillFallbackBadge.hidden = YES;
    } else {
        // Sleek vector KillStack badge fallback when killstack PNG frames are not yet installed
        gKillFallbackBadge.text = [NSString stringWithFormat:@"★ %@ ★", tierTitle(banner.tier)];
        gKillFallbackBadge.textColor = UIColor.whiteColor;
        gKillFallbackBadge.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.14 alpha:0.86];
        gKillFallbackBadge.layer.borderColor = colorFromRGBA(banner.colorRGBA, 1.0f).CGColor;
        gKillFallbackBadge.layer.position = centerPt;
        gKillFallbackBadge.alpha = fade;
        gKillFallbackBadge.hidden = NO;
        gKillImageView.hidden = YES;
    }
}

} // namespace zonaapple
