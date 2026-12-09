#import "WeaponSkinIOS.h"
#import "GTAIOSMappedEngine.h"

#include <array>
#include <cstring>
#include <mutex>
#include <unordered_map>
#include <vector>

namespace zonaapple {
namespace {

constexpr uint16_t kMaxTrackedPlayers     = 1004;
constexpr size_t   kPedWeaponObjOffset    = 0x738; // CPed::m_pWeaponObject (RpClump* on ARM64 GTA SA 2.2.21)
constexpr size_t   kPedActiveWeaponSlot   = 0x748; // CPed::m_nActiveWeaponSlot (uint8_t)
constexpr size_t   kPedWeaponsArrayOffset = 0x5C8; // CPed::m_aWeapons[13] (stride 0x1C, +0x00 = eWeaponType)
constexpr size_t   kWeaponSlotStride      = 0x1C;
constexpr size_t   kClumpAtomicListOffset = 0x10;
constexpr size_t   kAtomicGeometryOffset  = 0x30;
constexpr size_t   kAtomicInClumpLinkOff  = 0x60;
constexpr size_t   kGeomFlagsOffset       = 0x10;
constexpr size_t   kGeomMatPtrsOffset     = 0x28;
constexpr size_t   kGeomMatCountOffset    = 0x30;
constexpr size_t   kMatTextureOffset      = 0x00;
constexpr size_t   kMatColorOffset        = 0x08;
constexpr uint32_t kRpGeomModulateColor   = 0x00000040u;

struct RwRGBA { uint8_t r, g, b, a; };

inline bool isLikelyHeapPtr(const void* p) {
    const uintptr_t addr = reinterpret_cast<uintptr_t>(p);
    return addr >= 0x100000000ULL && (addr & 0x3ULL) == 0;
}

inline RwRGBA unpackRGBA(uint32_t rgba) {
    return {
        static_cast<uint8_t>((rgba >> 24) & 0xFFu),
        static_cast<uint8_t>((rgba >> 16) & 0xFFu),
        static_cast<uint8_t>((rgba >> 8)  & 0xFFu),
        static_cast<uint8_t>( rgba        & 0xFFu)
    };
}

struct WeaponSkinEntryIOS {
    bool active = false;
    uint8_t flags = 0;
    int32_t customModelId = 0;
    uint32_t colorRGBA = 0xFFFFFFFFu;
    char texName[32]{};
    float offX = 0.0f;
    float offY = 0.0f;
    float offZ = 0.0f;
    float scale = 1.0f;
    void* cachedTex = nullptr;
    bool texLookupDone = false;
};

struct PlayerWeaponSkinsIOS {
    bool hasAny = false;
    std::array<WeaponSkinEntryIOS, WeaponSkinProtocolIOS::kMaxWeaponId> weapons{};
};

struct SavedWeaponMatIOS {
    uint8_t* mat = nullptr;
    void* origTex = nullptr;
    RwRGBA origColor{ 255, 255, 255, 255 };
    uint8_t* geom = nullptr;
    uint32_t origGeomFlags = 0;
};

std::mutex gWeaponSkinMutex;
std::array<PlayerWeaponSkinsIOS, kMaxTrackedPlayers> gPlayerWeaponSkins{};
std::unordered_map<void*, uint16_t> gPedToPlayerMap;
uint16_t gLocalPlayerId = WeaponSkinProtocolIOS::kLocalPlayerTarget;

// Render-thread-only saved material states restored immediately in onPedRenderPost
std::vector<SavedWeaponMatIOS> gSavedWeaponMats;

bool readString8(const uint8_t* data, size_t len, size_t& pos, char* out, size_t outCap) {
    if (pos >= len) return false;
    const uint8_t slen = data[pos++];
    if (pos + slen > len) return false;
    const size_t copyLen = slen < (outCap - 1) ? slen : (outCap - 1);
    if (copyLen > 0) std::memcpy(out, data + pos, copyLen);
    out[copyLen] = '\0';
    pos += slen;
    return true;
}

void recomputeHasAny(PlayerWeaponSkinsIOS& st) {
    for (const auto& w : st.weapons) {
        if (w.active) {
            st.hasAny = true;
            return;
        }
    }
    st.hasAny = false;
}

uint16_t resolvePlayerIdLocked(void* ped) {
    auto it = gPedToPlayerMap.find(ped);
    if (it != gPedToPlayerMap.end()) return it->second;
    void* localPed = GTAIOSMappedEngine::shared().findPlayerPed(-1);
    if (ped == localPed && gLocalPlayerId < kMaxTrackedPlayers) {
        return gLocalPlayerId;
    }
    return WeaponSkinProtocolIOS::kLocalPlayerTarget;
}

uint8_t readPedCurrentWeaponId(void* ped) {
    if (!isLikelyHeapPtr(ped)) return 0;
    const auto* raw = static_cast<const uint8_t*>(ped);
    const uint8_t slot = raw[kPedActiveWeaponSlot];
    if (slot >= 13) return 0;
    const uint32_t wepType = *reinterpret_cast<const uint32_t*>(raw + kPedWeaponsArrayOffset + static_cast<size_t>(slot) * kWeaponSlotStride);
    return (wepType < WeaponSkinProtocolIOS::kMaxWeaponId) ? static_cast<uint8_t>(wepType) : 0;
}

} // namespace

WeaponSkinIOS& WeaponSkinIOS::shared() {
    static WeaponSkinIOS instance;
    return instance;
}

void WeaponSkinIOS::bindPed(uint16_t playerId, void* ped) {
    if (!ped || playerId >= kMaxTrackedPlayers) return;
    std::lock_guard<std::mutex> lock(gWeaponSkinMutex);
    gPedToPlayerMap[ped] = playerId;
}

void WeaponSkinIOS::unbindPed(void* ped) {
    if (!ped) return;
    std::lock_guard<std::mutex> lock(gWeaponSkinMutex);
    gPedToPlayerMap.erase(ped);
}

void WeaponSkinIOS::clearPlayer(uint16_t playerId) {
    if (playerId >= kMaxTrackedPlayers) return;
    std::lock_guard<std::mutex> lock(gWeaponSkinMutex);
    gPlayerWeaponSkins[playerId] = PlayerWeaponSkinsIOS{};
}

void WeaponSkinIOS::clearAll() {
    std::lock_guard<std::mutex> lock(gWeaponSkinMutex);
    for (auto& st : gPlayerWeaponSkins) st = PlayerWeaponSkinsIOS{};
    gPedToPlayerMap.clear();
    gLocalPlayerId = WeaponSkinProtocolIOS::kLocalPlayerTarget;
}

void WeaponSkinIOS::onPacket(const uint8_t* data, size_t length, uint16_t localPlayerId) {
    if (!data || length < 4) return;
    if (data[0] != WeaponSkinProtocolIOS::kPacketId) return;

    const uint8_t subId = data[1];
    uint16_t wirePid = 0;
    std::memcpy(&wirePid, data + 2, 2);
    size_t pos = 4;

    std::lock_guard<std::mutex> lock(gWeaponSkinMutex);
    if (localPlayerId < kMaxTrackedPlayers) gLocalPlayerId = localPlayerId;
    const uint16_t playerId = (wirePid == WeaponSkinProtocolIOS::kLocalPlayerTarget)
        ? (gLocalPlayerId < kMaxTrackedPlayers ? gLocalPlayerId : 0)
        : wirePid;
    if (playerId >= kMaxTrackedPlayers) return;

    auto& st = gPlayerWeaponSkins[playerId];

    switch (subId) {
        case WeaponSkinProtocolIOS::kSubSetSkin: {
            if (pos + 11 > length) return;
            const uint8_t weaponId = data[pos++];
            if (weaponId == 0 || weaponId >= WeaponSkinProtocolIOS::kMaxWeaponId) return;
            const uint8_t flags = data[pos++];
            int32_t modelId = 0;
            uint32_t colorRGBA = 0xFFFFFFFFu;
            std::memcpy(&modelId, data + pos, 4); pos += 4;
            std::memcpy(&colorRGBA, data + pos, 4); pos += 4;

            char texName[32]{};
            if (!readString8(data, length, pos, texName, sizeof(texName))) return;

            float offX = 0.0f, offY = 0.0f, offZ = 0.0f, scale = 1.0f;
            if ((flags & WeaponSkinProtocolIOS::kFlagTransform) && pos + 16 <= length) {
                std::memcpy(&offX,  data + pos, 4); pos += 4;
                std::memcpy(&offY,  data + pos, 4); pos += 4;
                std::memcpy(&offZ,  data + pos, 4); pos += 4;
                std::memcpy(&scale, data + pos, 4); pos += 4;
            }

            auto& entry = st.weapons[weaponId];
            entry.active        = true;
            entry.flags         = flags;
            entry.customModelId = modelId;
            entry.colorRGBA     = colorRGBA;
            std::strncpy(entry.texName, texName, sizeof(entry.texName) - 1);
            entry.texName[sizeof(entry.texName) - 1] = '\0';
            entry.offX          = offX;
            entry.offY          = offY;
            entry.offZ          = offZ;
            entry.scale         = scale;
            entry.cachedTex     = nullptr;
            entry.texLookupDone = false;
            recomputeHasAny(st);
            break;
        }
        case WeaponSkinProtocolIOS::kSubClearWeapon: {
            if (pos + 1 > length) return;
            const uint8_t weaponId = data[pos++];
            if (weaponId < WeaponSkinProtocolIOS::kMaxWeaponId) {
                st.weapons[weaponId] = WeaponSkinEntryIOS{};
                recomputeHasAny(st);
            }
            break;
        }
        case WeaponSkinProtocolIOS::kSubClearAll: {
            st = PlayerWeaponSkinsIOS{};
            break;
        }
        default:
            break;
    }
}

void WeaponSkinIOS::onPedRenderPre(void* ped) {
    gSavedWeaponMats.clear();
    if (!isLikelyHeapPtr(ped)) return;

    void* weaponClump = *reinterpret_cast<void* const*>(static_cast<const uint8_t*>(ped) + kPedWeaponObjOffset);
    if (!isLikelyHeapPtr(weaponClump)) return;

    const uint8_t wepId = readPedCurrentWeaponId(ped);
    if (wepId == 0 || wepId >= WeaponSkinProtocolIOS::kMaxWeaponId) return;

    std::lock_guard<std::mutex> lock(gWeaponSkinMutex);
    const uint16_t pid = resolvePlayerIdLocked(ped);
    if (pid >= kMaxTrackedPlayers) return;
    auto& st = gPlayerWeaponSkins[pid];
    if (!st.hasAny) return;
    auto& entry = st.weapons[wepId];
    if (!entry.active) return;

    const bool wantTex = (entry.flags & WeaponSkinProtocolIOS::kFlagTexture) && entry.texName[0] != '\0';
    const bool wantCol = (entry.flags & WeaponSkinProtocolIOS::kFlagColor) != 0;
    if (!wantTex && !wantCol) return;

    auto& eng = GTAIOSMappedEngine::shared();
    if (wantTex && !entry.texLookupDone) {
        entry.cachedTex = eng.getTextureByName(entry.texName);
        entry.texLookupDone = true;
    }
    void* overrideTex = wantTex ? entry.cachedTex : nullptr;
    if (!overrideTex && !wantCol) return;

    auto* listHead = static_cast<uint8_t*>(weaponClump) + kClumpAtomicListOffset;
    uint8_t* link = *reinterpret_cast<uint8_t**>(listHead);
    int atomicGuard = 0;
    while (link && link != listHead && isLikelyHeapPtr(link) && atomicGuard++ < 16) {
        uint8_t* nextLink = *reinterpret_cast<uint8_t**>(link);
        uint8_t* atomic = link - kAtomicInClumpLinkOff;
        if (isLikelyHeapPtr(atomic)) {
            uint8_t* geom = *reinterpret_cast<uint8_t**>(atomic + kAtomicGeometryOffset);
            if (isLikelyHeapPtr(geom)) {
                uint8_t** matPtrs = *reinterpret_cast<uint8_t***>(geom + kGeomMatPtrsOffset);
                const int32_t numMats = *reinterpret_cast<const int32_t*>(geom + kGeomMatCountOffset);
                if (isLikelyHeapPtr(matPtrs) && numMats > 0 && numMats <= 64) {
                    uint32_t* geomFlagsPtr = reinterpret_cast<uint32_t*>(geom + kGeomFlagsOffset);
                    const uint32_t origGeomFlags = *geomFlagsPtr;
                    for (int32_t m = 0; m < numMats; ++m) {
                        uint8_t* mat = matPtrs[m];
                        if (!isLikelyHeapPtr(mat)) continue;
                        void** texPtr = reinterpret_cast<void**>(mat + kMatTextureOffset);
                        RwRGBA* colPtr = reinterpret_cast<RwRGBA*>(mat + kMatColorOffset);
                        gSavedWeaponMats.push_back({ mat, *texPtr, *colPtr, geom, origGeomFlags });
                        if (overrideTex) *texPtr = overrideTex;
                        if (wantCol) {
                            *geomFlagsPtr = origGeomFlags | kRpGeomModulateColor;
                            *colPtr = unpackRGBA(entry.colorRGBA);
                        }
                    }
                }
            }
        }
        link = nextLink;
    }
}

void WeaponSkinIOS::onPedRenderPost(void* ped) {
    (void)ped;
    if (gSavedWeaponMats.empty()) return;
    for (auto it = gSavedWeaponMats.rbegin(); it != gSavedWeaponMats.rend(); ++it) {
        if (it->mat) {
            *reinterpret_cast<void**>(it->mat + kMatTextureOffset) = it->origTex;
            *reinterpret_cast<RwRGBA*>(it->mat + kMatColorOffset) = it->origColor;
        }
        if (it->geom) {
            *reinterpret_cast<uint32_t*>(it->geom + kGeomFlagsOffset) = it->origGeomFlags;
        }
    }
    gSavedWeaponMats.clear();
}

} // namespace zonaapple
