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
GTAVec3 gLastCamPos{0.0f, 0.0f, 0.0f};
bool gHasLastCamPos = false;
KillBannerState gBanner{};
std::array<KillWorldBurst, kMaxBursts> gBursts{};
size_t gNextBurstSlot = 0;

// Songkran Water Gun 3D Liquid Droplet FX (Packet 249 — synced 1:1 with PC/Android)
constexpr uint8_t kPktSongkranFxId         = 249;
constexpr uint8_t kSongkranSubSprayJet     = 1;
constexpr uint8_t kSongkranSubSplashBurst  = 2;
constexpr size_t  kMaxWaterDropsIOS        = 768;

struct LiquidDropIOS {
    bool    active   = false;
    float   x = 0.0f, y = 0.0f, z = 0.0f;
    float   vx = 0.0f, vy = 0.0f, vz = 0.0f;
    float   width    = 0.032f;
    float   stretch  = 0.38f;
    float   age      = 0.0f;
    float   life     = 0.65f;
    float   gravity  = 4.8f;
    float   maxAlpha = 230.0f;
    uint8_t r = 205, g = 242, b = 255;
};

std::array<LiquidDropIOS, kMaxWaterDropsIOS> gWaterDropsIOS{};
size_t   gWaterDropNextIOS = 0;
double   gWaterLastTickIOS = 0.0;
uint32_t gWaterRngIOS      = 0x5A17C0DEu;

inline float waterRand01IOS() {
    uint32_t x = gWaterRngIOS;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    gWaterRngIOS = x;
    return static_cast<float>(x & 0x00FFFFFFu) / 16777215.0f;
}
inline float waterRandRangeIOS(float lo, float hi) { return lo + (hi - lo) * waterRand01IOS(); }

LiquidDropIOS& allocWaterDropIOS() {
    for (size_t n = 0; n < kMaxWaterDropsIOS; ++n) {
        size_t idx = (gWaterDropNextIOS + n) % kMaxWaterDropsIOS;
        if (!gWaterDropsIOS[idx].active) {
            gWaterDropNextIOS = (idx + 1) % kMaxWaterDropsIOS;
            return gWaterDropsIOS[idx];
        }
    }
    size_t idx = gWaterDropNextIOS;
    gWaterDropNextIOS = (gWaterDropNextIOS + 1) % kMaxWaterDropsIOS;
    return gWaterDropsIOS[idx];
}

// ============================================================================
// 1:1 Port of Android/PC 3D RenderWare ZoneDome (Geodesic Sphere + Cylinder + BaseRing)
// ============================================================================
struct RwIm3DVertexIOS {
    float x, y, z;
    float nx, ny, nz;
    uint32_t color;
    float u, v;
};
static_assert(sizeof(RwIm3DVertexIOS) == 36, "RwIm3DVertexIOS must be 36 bytes");

constexpr uint32_t kRwStateTextureRaster     = 1;
constexpr uint32_t kRwStateZTestEnable       = 6;
constexpr uint32_t kRwStateShadeMode         = 7;
constexpr uint32_t kRwStateZWriteEnable      = 8;
constexpr uint32_t kRwStateSrcBlend          = 10;
constexpr uint32_t kRwStateDestBlend         = 11;
constexpr uint32_t kRwStateVertexAlphaEnable = 12;
constexpr uint32_t kRwStateFogEnable         = 14;
constexpr uint32_t kRwStateCullMode          = 20;

constexpr uintptr_t kRwShadeModeGouraud      = 2;
constexpr uintptr_t kRwBlendOne              = 2;
constexpr uintptr_t kRwBlendSrcAlpha         = 5;
constexpr uintptr_t kRwBlendInvSrcAlpha      = 6;
constexpr uintptr_t kRwCullNone              = 1;
constexpr uintptr_t kRwCullBack              = 2;
constexpr uintptr_t kRwCullFront             = 3;
constexpr uint32_t  kRwIm3DVertexRGBA        = 0x04;
constexpr uint32_t  kRwPrimTypeTriList       = 3;

constexpr uint8_t kZoneStyleDome             = 0;
constexpr uint8_t kZoneStyleCylinder         = 1;
constexpr uint8_t kZoneStyleSphere           = 2;
constexpr uint8_t kZoneStyleDomePulse        = 3;
constexpr uint8_t kZoneStyleCylinderPulse    = 4;

constexpr uint8_t kZoneFlagAdditive          = 0x01;
constexpr uint8_t kZoneFlagDoubleSided       = 0x02;
constexpr uint8_t kZoneFlagBaseRing          = 0x04;
constexpr uint8_t kZoneFlagFadeTop           = 0x08;

struct UnitVec3 { float x, y, z; };
struct UnitTri { UnitVec3 a, b, c; };

inline UnitVec3 normalizeUnit(const UnitVec3& v) {
    const float len = std::sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    if (len < 1e-6f) return { 0.0f, 0.0f, 1.0f };
    const float inv = 1.0f / len;
    return { v.x * inv, v.y * inv, v.z * inv };
}

inline UnitVec3 midpointOnSphere(const UnitVec3& p, const UnitVec3& q) {
    return normalizeUnit({ p.x + q.x, p.y + q.y, p.z + q.z });
}

inline UnitVec3 crossUnit(const UnitVec3& u, const UnitVec3& v) {
    return { u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x };
}

inline float dotUnit(const UnitVec3& u, const UnitVec3& v) {
    return u.x * v.x + u.y * v.y + u.z * v.z;
}

const std::vector<UnitTri>& getGeodesicUnitSphere() {
    static const std::vector<UnitTri> sTris = []() {
        const UnitVec3 px{ 1.0f, 0.0f, 0.0f }, nx{ -1.0f, 0.0f, 0.0f };
        const UnitVec3 py{ 0.0f, 1.0f, 0.0f }, ny{ 0.0f, -1.0f, 0.0f };
        const UnitVec3 pz{ 0.0f, 0.0f, 1.0f }, nz{ 0.0f, 0.0f, -1.0f };
        std::vector<UnitTri> cur = {
            { px, py, pz }, { py, nx, pz }, { nx, ny, pz }, { ny, px, pz },
            { py, px, nz }, { nx, py, nz }, { ny, nx, nz }, { px, ny, nz },
        };
        for (int iter = 0; iter < 4; ++iter) {
            std::vector<UnitTri> next;
            next.reserve(cur.size() * 4);
            for (const UnitTri& t : cur) {
                const UnitVec3 ab = midpointOnSphere(t.a, t.b);
                const UnitVec3 bc = midpointOnSphere(t.b, t.c);
                const UnitVec3 ca = midpointOnSphere(t.c, t.a);
                next.push_back({ t.a, ab, ca });
                next.push_back({ t.b, bc, ab });
                next.push_back({ t.c, ca, bc });
                next.push_back({ ab, bc, ca });
            }
            cur.swap(next);
        }
        for (UnitTri& t : cur) {
            const UnitVec3 e1{ t.b.x - t.a.x, t.b.y - t.a.y, t.b.z - t.a.z };
            const UnitVec3 e2{ t.c.x - t.a.x, t.c.y - t.a.y, t.c.z - t.a.z };
            const UnitVec3 c{ t.a.x + t.b.x + t.c.x, t.a.y + t.b.y + t.c.y, t.a.z + t.b.z + t.c.z };
            if (dotUnit(crossUnit(e1, e2), c) < 0.0f) std::swap(t.b, t.c);
        }
        return cur;
    }();
    return sTris;
}

inline uint8_t clampByte(float v) {
    if (v <= 0.0f) return 0;
    if (v >= 255.0f) return 255;
    return static_cast<uint8_t>(v + 0.5f);
}

inline uint32_t packRwColor(uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    // OpenGL ES2 RenderWare reads vertex color bytes [R, G, B, A] -> 0xAABBGGRR
    return (static_cast<uint32_t>(a) << 24) |
           (static_cast<uint32_t>(b) << 16) |
           (static_cast<uint32_t>(g) << 8)  |
           static_cast<uint32_t>(r);
}

inline uint32_t computeDomeVertexColor(uint32_t colorRGBA, float heightFrac, uint8_t flags,
                                       bool isPulse, float pulsePhase) {
    const float r = static_cast<float>((colorRGBA >> 24) & 0xFFu);
    const float g = static_cast<float>((colorRGBA >> 16) & 0xFFu);
    const float b = static_cast<float>((colorRGBA >> 8)  & 0xFFu);
    float a       = static_cast<float>( colorRGBA        & 0xFFu);

    const float tNorm = std::max(0.0f, std::min(1.0f, heightFrac));
    const bool additive = (flags & kZoneFlagAdditive) != 0;
    if (additive) a *= 0.45f;

    float alphaScale = 1.0f;
    if (flags & kZoneFlagFadeTop) alphaScale = 1.0f - 0.65f * tNorm;

    float hotMix = 0.0f;
    if (isPulse) {
        const float d = tNorm - pulsePhase;
        const float band = std::exp(-(d * d) / 0.010f);
        alphaScale += 0.25f * band;
        hotMix = 0.18f * band;
    }

    const float outR = r + (255.0f - r) * hotMix;
    const float outG = g + (255.0f - g) * hotMix;
    const float outB = b + (255.0f - b) * hotMix;
    const float outA = std::min(a * alphaScale, additive ? 120.0f : 210.0f);
    return packRwColor(clampByte(outR), clampByte(outG), clampByte(outB), clampByte(outA));
}

void flushIm3DTriBatch(const GTAIOSMappedEngine& eng, RwIm3DVertexIOS* verts, int vCount) {
    if (vCount < 3) return;
    if (eng.rwIm3DTransform(verts, static_cast<uint32_t>(vCount), nullptr, kRwIm3DVertexRGBA)) {
        eng.rwIm3DRenderPrimitive(kRwPrimTypeTriList);
        eng.rwIm3DEnd();
    }
}

void buildOrthonormalBasisIOS(float dx, float dy, float dz,
                              float& rx, float& ry, float& rz,
                              float& ux, float& uy, float& uz) {
    float upX = 0.0f, upY = 0.0f, upZ = 1.0f;
    if (std::fabs(dz) > 0.92f) { upX = 1.0f; upY = 0.0f; upZ = 0.0f; }
    rx = dy * upZ - dz * upY;
    ry = dz * upX - dx * upZ;
    rz = dx * upY - dy * upX;
    float rLen = std::sqrt(rx * rx + ry * ry + rz * rz);
    if (rLen > 1e-5f) { rx /= rLen; ry /= rLen; rz /= rLen; }
    else { rx = 1.0f; ry = 0.0f; rz = 0.0f; }
    ux = ry * dz - rz * dy;
    uy = rz * dx - rx * dz;
    uz = rx * dy - ry * dx;
}

void renderWaterDrops3DIOS(const GTAIOSMappedEngine& eng, const std::vector<LiquidDropIOS>& drops,
                           const GTAVec3& camPos, bool hasCam) {
    constexpr int kBatchCap = 576;
    static RwIm3DVertexIOS sVerts[kBatchCap];
    int vCount = 0;

    for (const auto& p : drops) {
        const float toX = hasCam ? (camPos.x - p.x) : 0.0f;
        const float toY = hasCam ? (camPos.y - p.y) : 1.0f;
        const float toZ = hasCam ? (camPos.z - p.z) : 0.0f;
        if (hasCam) {
            const float distSq = toX * toX + toY * toY + toZ * toZ;
            if (distSq > 130.0f * 130.0f || distSq < 0.04f) continue;
        }

        const float t = std::max(0.0f, std::min(1.0f, p.age / p.life));
        const uint8_t alpha = clampByte(p.maxAlpha * (1.0f - t * t));
        if (alpha < 4) continue;

        const uint32_t col = packRwColor(p.r, p.g, p.b, alpha);

        float vLen = std::sqrt(p.vx * p.vx + p.vy * p.vy + p.vz * p.vz);
        float dirX = 0.0f, dirY = 0.0f, dirZ = -1.0f;
        if (vLen > 0.1f) { dirX = p.vx / vLen; dirY = p.vy / vLen; dirZ = p.vz / vLen; }

        float sx = dirY * toZ - dirZ * toY;
        float sy = dirZ * toX - dirX * toZ;
        float sz = dirX * toY - dirY * toX;
        float sLen = std::sqrt(sx * sx + sy * sy + sz * sz);
        if (sLen > 1e-4f) { sx /= sLen; sy /= sLen; sz /= sLen; }
        else { float rx, ry, rz, ux, uy, uz; buildOrthonormalBasisIOS(dirX, dirY, dirZ, rx, ry, rz, ux, uy, uz); sx = rx; sy = ry; sz = rz; }

        const float halfW = p.width * (1.0f - 0.25f * t);
        const float halfL = p.stretch * 0.5f;
        const float bx = sx * halfW, by = sy * halfW, bz = sz * halfW;
        const float lx = dirX * halfL, ly = dirY * halfL, lz = dirZ * halfL;

        auto pushV = [&](float vx, float vy, float vz) {
            RwIm3DVertexIOS& v = sVerts[vCount++];
            v.x = vx; v.y = vy; v.z = vz; v.nx = 0.0f; v.ny = 0.0f; v.nz = 1.0f;
            v.color = col; v.u = 0.0f; v.v = 0.0f;
        };

        // Tapered diamond liquid streak (crisp tip + tail)
        pushV(p.x + lx, p.y + ly, p.z + lz);
        pushV(p.x + bx, p.y + by, p.z + bz);
        pushV(p.x - lx, p.y - ly, p.z - lz);

        pushV(p.x + lx, p.y + ly, p.z + lz);
        pushV(p.x - lx, p.y - ly, p.z - lz);
        pushV(p.x - bx, p.y - by, p.z - bz);

        if (vCount + 6 > kBatchCap) {
            flushIm3DTriBatch(eng, sVerts, vCount);
            vCount = 0;
        }
    }
    if (vCount > 0) flushIm3DTriBatch(eng, sVerts, vCount);
}

void renderGeodesicDome3D(const GTAIOSMappedEngine& eng, const ZoneState& zn,
                          float curRadius, float domeHeight,
                          float pulsePhase, bool isPulse, bool fullSphere) {
    constexpr int kMaxBatchVerts = 96 * 3;
    static RwIm3DVertexIOS sVerts[kMaxBatchVerts];
    const auto& unitTris = getGeodesicUnitSphere();
    const float minUnitZ = fullSphere ? -1.1f : -0.35f;

    int vCount = 0;
    for (const UnitTri& t : unitTris) {
        if (t.a.z < minUnitZ && t.b.z < minUnitZ && t.c.z < minUnitZ) continue;
        const UnitVec3 pts[3] = { t.a, t.b, t.c };
        for (int k = 0; k < 3; ++k) {
            const UnitVec3& u = pts[k];
            const float hFrac = fullSphere ? std::fabs(u.z) : std::max(0.0f, u.z);
            RwIm3DVertexIOS& v = sVerts[vCount++];
            v.x = zn.x + u.x * curRadius;
            v.y = zn.y + u.y * curRadius;
            v.z = zn.z + u.z * domeHeight;
            v.nx = u.x; v.ny = u.y; v.nz = u.z;
            v.color = computeDomeVertexColor(zn.colorRGBA, hFrac, zn.flags, isPulse, pulsePhase);
            v.u = 0.0f; v.v = 0.0f;
        }
        if (vCount >= kMaxBatchVerts) {
            flushIm3DTriBatch(eng, sVerts, vCount);
            vCount = 0;
        }
    }
    if (vCount > 0) flushIm3DTriBatch(eng, sVerts, vCount);
}

void renderSmoothCylinder3D(const GTAIOSMappedEngine& eng, const ZoneState& zn,
                            float curRadius, float cylHeight,
                            float pulsePhase, bool isPulse) {
    constexpr int kSlices = 64;
    constexpr int kRings  = 12;
    constexpr int kMaxBatchVerts = 288;
    static RwIm3DVertexIOS sVerts[kMaxBatchVerts];

    const float zBase = zn.z - 2.0f;
    const float totalH = cylHeight + 2.0f;

    int vCount = 0;
    for (int ring = 0; ring < kRings; ++ring) {
        const float v0 = static_cast<float>(ring) / static_cast<float>(kRings);
        const float v1 = static_cast<float>(ring + 1) / static_cast<float>(kRings);
        const float z0 = zBase + totalH * v0;
        const float z1 = zBase + totalH * v1;
        const uint32_t col0 = computeDomeVertexColor(zn.colorRGBA, v0, zn.flags, isPulse, pulsePhase);
        const uint32_t col1 = computeDomeVertexColor(zn.colorRGBA, v1, zn.flags, isPulse, pulsePhase);

        for (int s = 0; s < kSlices; ++s) {
            const float t0 = (static_cast<float>(s) / static_cast<float>(kSlices)) * kTwoPi;
            const float t1 = (static_cast<float>(s + 1) / static_cast<float>(kSlices)) * kTwoPi;
            const float c0 = std::cos(t0), s0 = std::sin(t0);
            const float c1 = std::cos(t1), s1 = std::sin(t1);
            const float x0 = zn.x + curRadius * c0, y0 = zn.y + curRadius * s0;
            const float x1 = zn.x + curRadius * c1, y1 = zn.y + curRadius * s1;

            auto pushV = [&](float x, float y, float z, float nx, float ny, uint32_t col) {
                RwIm3DVertexIOS& v = sVerts[vCount++];
                v.x = x; v.y = y; v.z = z;
                v.nx = nx; v.ny = ny; v.nz = 0.0f;
                v.color = col; v.u = 0.0f; v.v = 0.0f;
            };
            pushV(x0, y0, z0, c0, s0, col0);
            pushV(x1, y1, z0, c1, s1, col0);
            pushV(x0, y0, z1, c0, s0, col1);
            pushV(x1, y1, z0, c1, s1, col0);
            pushV(x1, y1, z1, c1, s1, col1);
            pushV(x0, y0, z1, c0, s0, col1);

            if (vCount + 6 > kMaxBatchVerts) {
                flushIm3DTriBatch(eng, sVerts, vCount);
                vCount = 0;
            }
        }
    }
    if (vCount > 0) flushIm3DTriBatch(eng, sVerts, vCount);
}

void renderBaseRing3D(const GTAIOSMappedEngine& eng, const ZoneState& zn, float curRadius) {
    constexpr int kSlices = 64;
    constexpr int kMaxBatchVerts = 288;
    static RwIm3DVertexIOS sVerts[kMaxBatchVerts];

    const uint8_t r = static_cast<uint8_t>((zn.colorRGBA >> 24) & 0xFFu);
    const uint8_t g = static_cast<uint8_t>((zn.colorRGBA >> 16) & 0xFFu);
    const uint8_t b = static_cast<uint8_t>((zn.colorRGBA >> 8)  & 0xFFu);
    const float   a = static_cast<float>(   zn.colorRGBA        & 0xFFu);

    const uint32_t colBot = packRwColor(
        clampByte(r + (255.0f - r) * 0.20f),
        clampByte(g + (255.0f - g) * 0.20f),
        clampByte(b + (255.0f - b) * 0.20f),
        clampByte(std::min(a * 1.15f, 180.0f)));
    const uint32_t colTop = packRwColor(r, g, b, 0);

    const float z0 = zn.z - 0.15f;
    const float z1 = zn.z + 0.75f;

    int vCount = 0;
    for (int s = 0; s < kSlices; ++s) {
        const float t0 = (static_cast<float>(s) / static_cast<float>(kSlices)) * kTwoPi;
        const float t1 = (static_cast<float>(s + 1) / static_cast<float>(kSlices)) * kTwoPi;
        const float x0 = zn.x + curRadius * std::cos(t0), y0 = zn.y + curRadius * std::sin(t0);
        const float x1 = zn.x + curRadius * std::cos(t1), y1 = zn.y + curRadius * std::sin(t1);

        auto pushV = [&](float x, float y, float z, uint32_t col) {
            RwIm3DVertexIOS& v = sVerts[vCount++];
            v.x = x; v.y = y; v.z = z;
            v.nx = 0.0f; v.ny = 0.0f; v.nz = 1.0f;
            v.color = col; v.u = 0.0f; v.v = 0.0f;
        };
        pushV(x0, y0, z0, colBot);
        pushV(x1, y1, z0, colBot);
        pushV(x0, y0, z1, colTop);
        pushV(x1, y1, z0, colBot);
        pushV(x1, y1, z1, colTop);
        pushV(x0, y0, z1, colTop);

        if (vCount + 6 > kMaxBatchVerts) {
            flushIm3DTriBatch(eng, sVerts, vCount);
            vCount = 0;
        }
    }
    if (vCount > 0) flushIm3DTriBatch(eng, sVerts, vCount);
}

struct BulletTracer3D {
    bool active = false;
    float ox = 0.0f, oy = 0.0f, oz = 0.0f;
    float hx = 0.0f, hy = 0.0f, hz = 0.0f;
    uint8_t hitType = 0;
    double startSec = 0.0;
};

constexpr size_t kMaxBulletTracers = 32;
std::array<BulletTracer3D, kMaxBulletTracers> gBulletTracers{};
size_t gBulletTracerNext = 0;

void renderBulletTracer3D(const GTAIOSMappedEngine& eng, const BulletTracer3D& tr, float fade) {
    const float dx = tr.hx - tr.ox;
    const float dy = tr.hy - tr.oy;
    const float dz = tr.hz - tr.oz;
    const float len = std::sqrt(dx * dx + dy * dy + dz * dz);
    if (len < 0.05f || len > 350.0f) return;

    // Build two perpendicular ribbon quads so the tracer is visible from any camera angle
    float px = -dy, py = dx, pz = 0.0f;
    float plen = std::sqrt(px * px + py * py);
    if (plen < 1e-4f) { px = 1.0f; py = 0.0f; pz = 0.0f; plen = 1.0f; }
    const float halfW = 0.018f;
    px = (px / plen) * halfW;
    py = (py / plen) * halfW;

    const uint8_t alphaHead = clampByte(220.0f * fade);
    const uint8_t alphaTail = clampByte(45.0f * fade);
    const uint32_t colHead = (tr.hitType == 1)
        ? packRwColor(255, 95, 70, alphaHead)
        : packRwColor(255, 230, 140, alphaHead);
    const uint32_t colTail = packRwColor(255, 190, 90, alphaTail);

    RwIm3DVertexIOS verts[12]{};
    auto setV = [&](int i, float x, float y, float z, uint32_t c) {
        verts[i].x = x; verts[i].y = y; verts[i].z = z;
        verts[i].nx = 0.0f; verts[i].ny = 0.0f; verts[i].nz = 1.0f;
        verts[i].color = c; verts[i].u = 0.0f; verts[i].v = 0.0f;
    };
    // Horizontal ribbon
    setV(0, tr.ox - px, tr.oy - py, tr.oz, colTail);
    setV(1, tr.ox + px, tr.oy + py, tr.oz, colTail);
    setV(2, tr.hx + px, tr.hy + py, tr.hz, colHead);
    setV(3, tr.ox - px, tr.oy - py, tr.oz, colTail);
    setV(4, tr.hx + px, tr.hy + py, tr.hz, colHead);
    setV(5, tr.hx - px, tr.hy - py, tr.hz, colHead);
    // Vertical ribbon
    setV(6,  tr.ox, tr.oy, tr.oz - halfW, colTail);
    setV(7,  tr.ox, tr.oy, tr.oz + halfW, colTail);
    setV(8,  tr.hx, tr.hy, tr.hz + halfW, colHead);
    setV(9,  tr.ox, tr.oy, tr.oz - halfW, colTail);
    setV(10, tr.hx, tr.hy, tr.hz + halfW, colHead);
    setV(11, tr.hx, tr.hy, tr.hz - halfW, colHead);

    flushIm3DTriBatch(eng, verts, 12);
}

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
    CGPoint pts[8];
    for (int i = 0; i < outCount; ++i) {
        pts[i] = projectCamSpace(cam, clipped[i].x, clipped[i].y, clipped[i].z);
    }
    // Enforce uniform 2D winding (area2 > 0) so front and back dome faces never
    // cancel each other out under kCAFillRuleNonZero (which creates hollow cutouts).
    double area2 = 0.0;
    for (int i = 0; i < outCount; ++i) {
        const CGPoint& a = pts[i];
        const CGPoint& b = pts[(i + 1) % outCount];
        area2 += (a.x * b.y - b.x * a.y);
    }
    if (std::fabs(area2) < 0.5) return;
    if (area2 > 0.0) {
        CGPathMoveToPoint(path, nullptr, pts[0].x, pts[0].y);
        for (int i = 1; i < outCount; ++i) CGPathAddLineToPoint(path, nullptr, pts[i].x, pts[i].y);
    } else {
        CGPathMoveToPoint(path, nullptr, pts[outCount - 1].x, pts[outCount - 1].y);
        for (int i = outCount - 2; i >= 0; --i) CGPathAddLineToPoint(path, nullptr, pts[i].x, pts[i].y);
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

void RealLifeEffectsIOS::addBulletTracer(float ox, float oy, float oz, float hx, float hy, float hz, uint8_t hitType) {
    if (!std::isfinite(ox) || !std::isfinite(oy) || !std::isfinite(oz) ||
        !std::isfinite(hx) || !std::isfinite(hy) || !std::isfinite(hz)) return;
    std::lock_guard<std::mutex> lock(gFxMutex);
    auto& tr = gBulletTracers[gBulletTracerNext++ % kMaxBulletTracers];
    tr.active = true;
    tr.ox = ox; tr.oy = oy; tr.oz = oz;
    tr.hx = hx; tr.hy = hy; tr.hz = hz;
    tr.hitType = hitType;
    tr.startSec = nowSeconds();
}

void RealLifeEffectsIOS::onSongkranFxPacket(const uint8_t* data, size_t length) {
    if (!data || length < 2 || data[0] != kPktSongkranFxId) return;

    constexpr float kTwoPiLocal = 6.28318530717958647692f;
    const uint8_t sub = data[1];
    size_t offset = 2;

    if (sub == kSongkranSubSprayJet) {
        uint16_t shooterId = 0xFFFF;
        float sx = 0.0f, sy = 0.0f, sz = 0.0f, dx = 0.0f, dy = 1.0f, dz = 0.0f, range = 18.0f;
        if (!readLE(data, length, offset, shooterId)) return;
        if (!readLE(data, length, offset, sx)) return;
        if (!readLE(data, length, offset, sy)) return;
        if (!readLE(data, length, offset, sz)) return;
        if (!readLE(data, length, offset, dx)) return;
        if (!readLE(data, length, offset, dy)) return;
        if (!readLE(data, length, offset, dz)) return;
        if (!readLE(data, length, offset, range)) return;

        float len = std::sqrt(dx * dx + dy * dy + dz * dz);
        if (len < 1e-4f) return;
        const float fx = dx / len, fy = dy / len, fz = dz / len;
        float rx, ry, rz, ux, uy, uz;
        buildOrthonormalBasisIOS(fx, fy, fz, rx, ry, rz, ux, uy, uz);

        const float clampedRange = std::max(5.0f, std::min(24.0f, range));
        const float baseSpeed = std::max(22.0f, std::min(36.0f, clampedRange * 1.9f));

        std::lock_guard<std::mutex> lock(gFxMutex);
        for (int i = 0; i < 76; ++i) {
            LiquidDropIOS& p = allocWaterDropIOS();
            const bool isCore = (i < 40);
            const float stagger = isCore ? (static_cast<float>(i) * 0.085f) : waterRandRangeIOS(0.0f, 3.0f);
            const float ang = waterRandRangeIOS(0.0f, kTwoPiLocal);
            const float cone = isCore ? waterRandRangeIOS(0.003f, 0.022f) : waterRandRangeIOS(0.022f, 0.095f);
            const float spd = baseSpeed * (isCore ? waterRandRangeIOS(0.92f, 1.08f) : waterRandRangeIOS(0.68f, 1.12f));
            const float spX = (rx * std::cos(ang) + ux * std::sin(ang)) * cone;
            const float spY = (ry * std::cos(ang) + uy * std::sin(ang)) * cone;
            const float spZ = (rz * std::cos(ang) + uz * std::sin(ang)) * cone;
            p.active = true;
            p.x = sx + fx * stagger; p.y = sy + fy * stagger; p.z = sz + fz * stagger;
            p.vx = (fx + spX) * spd; p.vy = (fy + spY) * spd; p.vz = (fz + spZ) * spd + waterRandRangeIOS(0.35f, 1.1f);
            p.age = 0.0f;
            p.life = isCore ? waterRandRangeIOS(0.55f, 0.90f) : waterRandRangeIOS(0.45f, 0.80f);
            p.gravity = 4.8f;
            p.width = isCore ? waterRandRangeIOS(0.032f, 0.052f) : waterRandRangeIOS(0.018f, 0.036f);
            p.stretch = isCore ? waterRandRangeIOS(0.38f, 0.68f) : waterRandRangeIOS(0.12f, 0.28f);
            p.maxAlpha = isCore ? waterRandRangeIOS(220.0f, 252.0f) : waterRandRangeIOS(165.0f, 230.0f);
            p.r = (i % 3 == 0) ? 240 : 175; p.g = (i % 3 == 0) ? 252 : 235; p.b = 255;
        }
    } else if (sub == kSongkranSubSplashBurst) {
        float x = 0.0f, y = 0.0f, z = 0.0f, scale = 1.0f;
        if (!readLE(data, length, offset, x)) return;
        if (!readLE(data, length, offset, y)) return;
        if (!readLE(data, length, offset, z)) return;
        readLE(data, length, offset, scale);
        const float sc = std::max(0.5f, std::min(2.5f, scale));

        std::lock_guard<std::mutex> lock(gFxMutex);
        for (int i = 0; i < 48; ++i) {
            LiquidDropIOS& p = allocWaterDropIOS();
            const float theta = waterRandRangeIOS(0.0f, kTwoPiLocal);
            const float hSpd = waterRandRangeIOS(1.2f, 5.2f) * sc;
            const float vSpd = waterRandRangeIOS(1.8f, 5.8f) * sc;
            p.active = true;
            p.x = x + std::cos(theta) * waterRandRangeIOS(0.0f, 0.18f * sc);
            p.y = y + std::sin(theta) * waterRandRangeIOS(0.0f, 0.18f * sc);
            p.z = z + waterRandRangeIOS(-0.15f, 0.25f);
            p.vx = std::cos(theta) * hSpd; p.vy = std::sin(theta) * hSpd; p.vz = vSpd;
            p.age = 0.0f; p.life = waterRandRangeIOS(0.35f, 0.72f);
            p.gravity = 10.5f;
            p.width = waterRandRangeIOS(0.022f, 0.048f) * sc;
            p.stretch = waterRandRangeIOS(0.08f, 0.20f) * sc;
            p.maxAlpha = waterRandRangeIOS(195.0f, 245.0f);
            p.r = (i % 2 == 0) ? 240 : 170; p.g = (i % 2 == 0) ? 252 : 232; p.b = 255;
        }
    }
}

void RealLifeEffectsIOS::clearAll() {
    {
        std::lock_guard<std::mutex> lock(gFxMutex);
        for (auto& zn : gZones) zn.active = false;
        gBanner.active = false;
        for (auto& b : gBursts) b.active = false;
        for (auto& tr : gBulletTracers) tr.active = false;
        for (auto& d : gWaterDropsIOS) d.active = false;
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

void RealLifeEffectsIOS::renderZoneDomes3D() {
    std::array<ZoneState, kMaxZones> snapshot{};
    std::array<BulletTracer3D, kMaxBulletTracers> tracerSnapshot{};
    static std::vector<LiquidDropIOS> waterDropSnap;
    waterDropSnap.clear();
    bool anyActive = false;
    bool anyTracers = false;
    bool anyWater = false;
    GTAVec3 camPos{0.0f, 0.0f, 0.0f};
    bool hasCam = false;
    const double now = nowSeconds();
    float waterDt = (gWaterLastTickIOS > 0.0) ? static_cast<float>(now - gWaterLastTickIOS) : 0.016f;
    gWaterLastTickIOS = now;
    waterDt = std::max(0.001f, std::min(0.05f, waterDt));
    {
        std::lock_guard<std::mutex> lock(gFxMutex);
        for (size_t i = 0; i < gZones.size(); ++i) {
            if (gZones[i].active) {
                snapshot[i] = gZones[i];
                anyActive = true;
            }
        }
        for (size_t i = 0; i < gBulletTracers.size(); ++i) {
            if (gBulletTracers[i].active) {
                if (now - gBulletTracers[i].startSec > 0.22) {
                    gBulletTracers[i].active = false;
                } else {
                    tracerSnapshot[i] = gBulletTracers[i];
                    anyTracers = true;
                }
            }
        }
        const float dragMul = std::exp(-0.55f * waterDt);
        for (auto& p : gWaterDropsIOS) {
            if (!p.active) continue;
            p.age += waterDt;
            if (p.age >= p.life) { p.active = false; continue; }
            p.vx *= dragMul; p.vy *= dragMul; p.vz = p.vz * dragMul - p.gravity * waterDt;
            p.x += p.vx * waterDt; p.y += p.vy * waterDt; p.z += p.vz * waterDt;
            waterDropSnap.push_back(p);
            anyWater = true;
        }
        camPos = gLastCamPos;
        hasCam = gHasLastCamPos;
    }
    if (!anyActive && !anyTracers && !anyWater) return;

    auto& eng = GTAIOSMappedEngine::shared();
    if (!eng.isWorldRunning()) return;

    bool stateInitialized = false;

    for (const ZoneState& zn : snapshot) {
        if (!zn.active) continue;

        float curRadius = zn.radius;
        if (zn.shrinkDuration > 0.001f) {
            float t = static_cast<float>((now - zn.shrinkStartSec) / zn.shrinkDuration);
            t = std::max(0.0f, std::min(1.0f, t));
            curRadius = zn.startRadius + (zn.targetRadius - zn.startRadius) * t;
        } else {
            curRadius = zn.targetRadius;
        }

        if (curRadius < 0.1f || (zn.colorRGBA & 0xFFu) == 0) continue;

        if (hasCam) {
            const float ddx = camPos.x - zn.x;
            const float ddy = camPos.y - zn.y;
            const float maxDrawDist = curRadius + 450.0f;
            if (ddx * ddx + ddy * ddy > maxDrawDist * maxDrawDist) continue;
        }

        if (!stateInitialized) {
            eng.rwDefinedState();
            eng.rwRenderStateSet(kRwStateTextureRaster,     nullptr);
            eng.rwRenderStateSet(kRwStateZTestEnable,       reinterpret_cast<void*>(static_cast<uintptr_t>(1)));
            eng.rwRenderStateSet(kRwStateZWriteEnable,      reinterpret_cast<void*>(static_cast<uintptr_t>(0)));
            eng.rwRenderStateSet(kRwStateVertexAlphaEnable, reinterpret_cast<void*>(static_cast<uintptr_t>(1)));
            eng.rwRenderStateSet(kRwStateShadeMode,         reinterpret_cast<void*>(kRwShadeModeGouraud));
            eng.rwRenderStateSet(kRwStateFogEnable,         reinterpret_cast<void*>(static_cast<uintptr_t>(0)));
            eng.rwRenderStateSet(kRwStateSrcBlend,          reinterpret_cast<void*>(kRwBlendSrcAlpha));
            stateInitialized = true;
        }

        const float domeHeight = (zn.height > 0.01f) ? zn.height : curRadius;
        const bool additive    = (zn.flags & kZoneFlagAdditive) != 0;
        const bool doubleSided = (zn.flags & kZoneFlagDoubleSided) != 0;
        const bool isCylinder  = (zn.style == kZoneStyleCylinder || zn.style == kZoneStyleCylinderPulse);
        const bool isSphere    = (zn.style == kZoneStyleSphere);
        const bool isPulse     = (zn.style == kZoneStyleDomePulse || zn.style == kZoneStyleCylinderPulse) &&
                                 zn.pulseSpeed > 0.001f;

        float pulsePhase = -1.0f;
        if (isPulse) {
            pulsePhase = std::fmod(static_cast<float>(now) * zn.pulseSpeed * 0.42f, 1.45f) - 0.22f;
        }

        bool camInside = false;
        if (doubleSided && hasCam) {
            const float dx = (camPos.x - zn.x) / curRadius;
            const float dy = (camPos.y - zn.y) / curRadius;
            if (isCylinder) {
                camInside = (dx * dx + dy * dy) <= 1.0f;
            } else {
                const float dz = (camPos.z - zn.z) / domeHeight;
                camInside = (dx * dx + dy * dy + dz * dz) <= 1.0f;
            }
        }

        eng.rwRenderStateSet(kRwStateCullMode,  reinterpret_cast<void*>(camInside ? kRwCullFront : kRwCullBack));
        eng.rwRenderStateSet(kRwStateDestBlend, reinterpret_cast<void*>(additive ? kRwBlendOne : kRwBlendInvSrcAlpha));

        if (isCylinder) {
            renderSmoothCylinder3D(eng, zn, curRadius, domeHeight, pulsePhase, isPulse);
        } else {
            renderGeodesicDome3D(eng, zn, curRadius, domeHeight, pulsePhase, isPulse, isSphere);
        }

        if ((zn.flags & kZoneFlagBaseRing) && !isSphere) {
            renderBaseRing3D(eng, zn, curRadius);
        }
    }

    if (anyTracers) {
        if (!stateInitialized) {
            eng.rwDefinedState();
            eng.rwRenderStateSet(kRwStateTextureRaster,     nullptr);
            eng.rwRenderStateSet(kRwStateZTestEnable,       reinterpret_cast<void*>(static_cast<uintptr_t>(1)));
            eng.rwRenderStateSet(kRwStateZWriteEnable,      reinterpret_cast<void*>(static_cast<uintptr_t>(0)));
            eng.rwRenderStateSet(kRwStateVertexAlphaEnable, reinterpret_cast<void*>(static_cast<uintptr_t>(1)));
            eng.rwRenderStateSet(kRwStateShadeMode,         reinterpret_cast<void*>(kRwShadeModeGouraud));
            eng.rwRenderStateSet(kRwStateFogEnable,         reinterpret_cast<void*>(static_cast<uintptr_t>(0)));
            eng.rwRenderStateSet(kRwStateSrcBlend,          reinterpret_cast<void*>(kRwBlendSrcAlpha));
            stateInitialized = true;
        }
        eng.rwRenderStateSet(kRwStateDestBlend, reinterpret_cast<void*>(kRwBlendOne));
        eng.rwRenderStateSet(kRwStateCullMode,  reinterpret_cast<void*>(kRwCullNone));
        for (const auto& tr : tracerSnapshot) {
            if (!tr.active) continue;
            const float fade = std::max(0.0f, 1.0f - static_cast<float>((now - tr.startSec) / 0.22));
            renderBulletTracer3D(eng, tr, fade);
        }
    }

    if (anyWater) {
        if (!stateInitialized) {
            eng.rwDefinedState();
            eng.rwRenderStateSet(kRwStateTextureRaster,     nullptr);
            eng.rwRenderStateSet(kRwStateZTestEnable,       reinterpret_cast<void*>(static_cast<uintptr_t>(1)));
            eng.rwRenderStateSet(kRwStateZWriteEnable,      reinterpret_cast<void*>(static_cast<uintptr_t>(0)));
            eng.rwRenderStateSet(kRwStateVertexAlphaEnable, reinterpret_cast<void*>(static_cast<uintptr_t>(1)));
            eng.rwRenderStateSet(kRwStateShadeMode,         reinterpret_cast<void*>(kRwShadeModeGouraud));
            eng.rwRenderStateSet(kRwStateFogEnable,         reinterpret_cast<void*>(static_cast<uintptr_t>(0)));
            eng.rwRenderStateSet(kRwStateSrcBlend,          reinterpret_cast<void*>(kRwBlendSrcAlpha));
            stateInitialized = true;
        }
        eng.rwRenderStateSet(kRwStateDestBlend, reinterpret_cast<void*>(kRwBlendInvSrcAlpha));
        eng.rwRenderStateSet(kRwStateCullMode,  reinterpret_cast<void*>(kRwCullNone));
        renderWaterDrops3DIOS(eng, waterDropSnap, camPos, hasCam);
    }

    if (stateInitialized) {
        eng.rwDefinedState();
    }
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
    KillBannerState banner{};
    std::vector<KillWorldBurst> activeBursts;
    const double now = nowSeconds();
    {
        std::lock_guard<std::mutex> lock(gFxMutex);
        gLastCamPos = camPos;
        gHasLastCamPos = true;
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

    // --- 1. ZoneDomes are now rendered in true depth-tested 3D via RenderWare (renderZoneDomes3D) ---
    gDomeFillLowerLayer.path = nil;
    gDomeFillMidLayer.path = nil;
    gDomeFillUpperLayer.path = nil;
    gDomeStrokeLayer.path = nil;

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
