#import "PedClothesIOS.h"
#import "GTAIOSMappedEngine.h"
#import "OutfitSystemIOS.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <dispatch/dispatch.h>
#include <mutex>
#include <string>
#include <strings.h>
#include <unordered_map>
#include <vector>

namespace zonaapple {
namespace {

constexpr uint8_t  kPacketPedClothes     = 254;
constexpr uint16_t kLocalPlayerTarget    = 0xFFFF;
constexpr uint16_t kMaxTrackedPlayers    = 1004;

constexpr uint8_t kSubSetCjPart          = 1;
constexpr uint8_t kSubRebuildCj          = 2;
constexpr uint8_t kSubSetMatOverride     = 3;
constexpr uint8_t kSubSetModularPart     = 4;
constexpr uint8_t kSubResetAll           = 5;
constexpr uint8_t kSubSetMatWhitelist    = 6;
constexpr uint8_t kSubSetOutfit          = 7;
constexpr uint8_t kSubSetFaceMakeup      = 8;

constexpr uint8_t kMatFlagTexture        = 0x01;
constexpr uint8_t kMatFlagColor          = 0x02;
constexpr uint8_t kMatFlagMatchName      = 0x04;
constexpr uint8_t kMatSlotAll            = 0xFF;
constexpr uint8_t kMaxMatOverrides       = 16;
constexpr uint8_t kModSlotCount          = 12;
constexpr uint8_t kOutfitSlotCount       = 10;
constexpr uint8_t kOutfitTattooCount     = 6;

constexpr uint32_t kRpGeomModulateColor  = 0x00000040u;

// Verified ARM64 RenderWare 3.6 offsets (shared with Android ARM64 & iOS 2.2.21)
constexpr size_t kPedRwClumpOffset       = 0x20;
constexpr size_t kClumpAtomicListOffset  = 0x10; // RwLinkList { next, prev }
constexpr size_t kAtomicGeometryOffset   = 0x30; // RpGeometry*
constexpr size_t kAtomicInClumpLinkOff   = 0x60; // RwLLLink inClumpLink
constexpr size_t kAtomicRenderCBOffset   = 0x70; // RpAtomicCallBackRender
constexpr size_t kGeomFlagsOffset        = 0x10; // uint32_t flags
constexpr size_t kGeomMatPtrsOffset      = 0x28; // RpMaterial**
constexpr size_t kGeomMatCountOffset     = 0x30; // int32_t numMaterials
constexpr size_t kMatTextureOffset       = 0x00; // RwTexture*
constexpr size_t kMatColorOffset         = 0x08; // RwRGBA { r, g, b, a }
constexpr size_t kTexNameOffset          = 0x20; // char name[32]

struct RwRGBA {
    uint8_t r, g, b, a;
};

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

struct MatOverrideEntry {
    bool active = false;
    uint8_t slot = 0;
    uint8_t flags = 0;
    uint32_t colorRGBA = 0xFFFFFFFFu;
    char targetTex[32]{};
    char newTex[32]{};
    void* cachedTex = nullptr;
    bool texLookupDone = false;
};

struct ModularPartEntry {
    bool active = false;
    int32_t modelId = 0;
    uint32_t colorRGBA = 0xFFFFFFFFu;
    char texName[32]{};
};

struct PlayerClothesState {
    bool hasAny = false;
    std::array<MatOverrideEntry, kMaxMatOverrides> matOverrides{};
    std::array<ModularPartEntry, kModSlotCount> modularParts{};
    std::vector<std::string> matWhitelist;
    PlayerOutfitStateIOS outfit{};
};

struct SavedMaterial {
    uint8_t* mat = nullptr;
    void* origTex = nullptr;
    RwRGBA origColor{255, 255, 255, 255};
    uint8_t* geom = nullptr;
    uint32_t origGeomFlags = 0;
};

using AtomicRenderCBFn = void* (*)(void*);
struct SavedAtomicRenderCB {
    uint8_t* atomic = nullptr;
    AtomicRenderCBFn origCB = nullptr;
};

std::mutex gClothesMutex;
std::array<PlayerClothesState, kMaxTrackedPlayers> gPlayers{};
std::unordered_map<void*, uint16_t> gPedToPlayer;
uint16_t gLocalPlayerId = kLocalPlayerTarget;
thread_local std::vector<SavedMaterial> gSavedMats;
thread_local std::vector<SavedAtomicRenderCB> gSavedAtomicCBs;
thread_local void* gActiveOutfitPed = nullptr;
thread_local PlayerOutfitStateIOS gActiveOutfitState{};
thread_local bool gOutfitDrawnThisPass = false;
thread_local bool gOutfitRenderedAny = false;

void* outfitPedAtomicRenderCB(void* atomic) {
    if (!gOutfitDrawnThisPass && gActiveOutfitPed) {
        gOutfitDrawnThisPass = true;
        gOutfitRenderedAny = OutfitSystemIOS::shared().renderOutfitOnPed(gActiveOutfitPed, gActiveOutfitState);
    }
    if (!gOutfitRenderedAny) {
        // Fallback to base ped atomic so the character NEVER turns invisible if outfit assets fail to load.
        for (const auto& saved : gSavedAtomicCBs) {
            if (saved.atomic == static_cast<uint8_t*>(atomic) && saved.origCB) {
                return saved.origCB(atomic);
            }
        }
    }
    return atomic;
}

bool readStr8(const uint8_t* data, size_t len, size_t& pos, char* out, size_t outCap) {
    if (pos >= len) return false;
    const uint8_t slen = data[pos++];
    if (pos + slen > len) return false;
    const size_t n = std::min<size_t>(slen, outCap - 1);
    if (n > 0) std::memcpy(out, data + pos, n);
    out[n] = '\0';
    pos += slen;
    return true;
}

void recomputeHasAny(PlayerClothesState& st) {
    bool any = !st.matWhitelist.empty() || st.outfit.isActive();
    if (!any) {
        for (const auto& ov : st.matOverrides) if (ov.active) { any = true; break; }
    }
    if (!any) {
        for (const auto& m : st.modularParts) if (m.active) { any = true; break; }
    }
    st.hasAny = any;
}

void resetPlayerState(PlayerClothesState& st) {
    st.hasAny = false;
    for (auto& ov : st.matOverrides) ov = MatOverrideEntry{};
    for (auto& m : st.modularParts) m = ModularPartEntry{};
    st.matWhitelist.clear();
    st.outfit = PlayerOutfitStateIOS{};
}

uint16_t resolvePlayerIdLocked(void* ped) {
    if (!ped) return kLocalPlayerTarget;
    if (gLocalPlayerId < kMaxTrackedPlayers && ped == GTAIOSMappedEngine::shared().findPlayerPed(-1)) {
        return gLocalPlayerId;
    }
    auto it = gPedToPlayer.find(ped);
    if (it != gPedToPlayer.end() && it->second < kMaxTrackedPlayers) {
        return it->second;
    }
    return kLocalPlayerTarget;
}

} // namespace

PedClothesIOS& PedClothesIOS::shared() {
    static PedClothesIOS instance;
    return instance;
}

void PedClothesIOS::bindPed(uint16_t playerId, void* ped) {
    if (!ped || playerId >= kMaxTrackedPlayers) return;
    std::lock_guard<std::mutex> lock(gClothesMutex);
    gPedToPlayer[ped] = playerId;
}

void PedClothesIOS::unbindPed(void* ped) {
    if (!ped) return;
    std::lock_guard<std::mutex> lock(gClothesMutex);
    gPedToPlayer.erase(ped);
}

void PedClothesIOS::clearPlayer(uint16_t playerId) {
    if (playerId >= kMaxTrackedPlayers) return;
    std::lock_guard<std::mutex> lock(gClothesMutex);
    resetPlayerState(gPlayers[playerId]);
}

void PedClothesIOS::clearAll() {
    std::lock_guard<std::mutex> lock(gClothesMutex);
    for (auto& st : gPlayers) resetPlayerState(st);
    gPedToPlayer.clear();
    gLocalPlayerId = kLocalPlayerTarget;
}

void PedClothesIOS::onPacket(const uint8_t* data, size_t length, uint16_t localPlayerId) {
    if (!data || length < 4 || data[0] != kPacketPedClothes) return;
    const uint8_t subId = data[1];
    uint16_t rawPid = 0;
    std::memcpy(&rawPid, data + 2, 2);
    size_t pos = 4;

    const bool isLocal = (rawPid == kLocalPlayerTarget || rawPid == localPlayerId);
    const uint16_t targetPid = (rawPid == kLocalPlayerTarget) ? localPlayerId : rawPid;
    if (localPlayerId < kMaxTrackedPlayers) {
        std::lock_guard<std::mutex> lock(gClothesMutex);
        gLocalPlayerId = localPlayerId;
    }
    if (targetPid >= kMaxTrackedPlayers) return;

    switch (subId) {
        case kSubSetCjPart: {
            if (pos + 1 > length) return;
            const uint8_t bodyPart = data[pos++];
            char tex[64]{}, mdl[64]{};
            if (!readStr8(data, length, pos, tex, sizeof(tex)) ||
                !readStr8(data, length, pos, mdl, sizeof(mdl))) return;
            const uint8_t rebuildNow = (pos < length) ? data[pos++] : 1;
            if (isLocal) {
                std::string sTex(tex), sMdl(mdl);
                dispatch_async(dispatch_get_main_queue(), ^{
                    auto& eng = GTAIOSMappedEngine::shared();
                    eng.setLocalPlayerClothes(sTex.c_str(), sMdl.c_str(), static_cast<int>(bodyPart));
                    if (rebuildNow) eng.rebuildLocalPlayerModel();
                });
            }
            break;
        }

        case kSubRebuildCj: {
            if (isLocal) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    GTAIOSMappedEngine::shared().rebuildLocalPlayerModel();
                });
            }
            break;
        }

        case kSubSetMatOverride: {
            if (pos + 6 > length) return;
            const uint8_t slotIdx = data[pos++];
            const uint8_t flags = data[pos++];
            uint32_t colorRGBA = 0xFFFFFFFFu;
            std::memcpy(&colorRGBA, data + pos, 4);
            pos += 4;
            char targetTex[32]{}, newTex[32]{};
            if (!readStr8(data, length, pos, targetTex, sizeof(targetTex)) ||
                !readStr8(data, length, pos, newTex, sizeof(newTex))) return;

            std::lock_guard<std::mutex> lock(gClothesMutex);
            auto& st = gPlayers[targetPid];
            int bucket = (slotIdx < kMaxMatOverrides) ? static_cast<int>(slotIdx) : -1;
            if (bucket < 0) {
                for (int i = 0; i < kMaxMatOverrides; ++i) {
                    if (st.matOverrides[i].active &&
                        st.matOverrides[i].slot == slotIdx &&
                        strcasecmp(st.matOverrides[i].targetTex, targetTex) == 0) {
                        bucket = i;
                        break;
                    }
                }
                if (bucket < 0) {
                    for (int i = 0; i < kMaxMatOverrides; ++i) {
                        if (!st.matOverrides[i].active) { bucket = i; break; }
                    }
                }
            }
            if (bucket < 0) bucket = kMaxMatOverrides - 1;

            auto& ov = st.matOverrides[bucket];
            if (flags == 0) {
                ov = MatOverrideEntry{};
            } else {
                ov.active = true;
                ov.slot = slotIdx;
                ov.flags = flags;
                ov.colorRGBA = colorRGBA;
                std::strncpy(ov.targetTex, targetTex, sizeof(ov.targetTex) - 1);
                ov.targetTex[sizeof(ov.targetTex) - 1] = '\0';
                std::strncpy(ov.newTex, newTex, sizeof(ov.newTex) - 1);
                ov.newTex[sizeof(ov.newTex) - 1] = '\0';
                ov.cachedTex = nullptr;
                ov.texLookupDone = false;
            }
            recomputeHasAny(st);
            break;
        }

        case kSubSetModularPart: {
            if (pos + 9 > length) return;
            const uint8_t partSlot = data[pos++];
            if (partSlot >= kModSlotCount) return;
            int32_t modelId = 0;
            uint32_t colorRGBA = 0xFFFFFFFFu;
            std::memcpy(&modelId, data + pos, 4); pos += 4;
            std::memcpy(&colorRGBA, data + pos, 4); pos += 4;
            char tex[32]{};
            if (!readStr8(data, length, pos, tex, sizeof(tex))) return;

            std::lock_guard<std::mutex> lock(gClothesMutex);
            auto& st = gPlayers[targetPid];
            auto& m = st.modularParts[partSlot];
            if (modelId <= 0) {
                m = ModularPartEntry{};
            } else {
                m.active = true;
                m.modelId = modelId;
                m.colorRGBA = colorRGBA;
                std::strncpy(m.texName, tex, sizeof(m.texName) - 1);
                m.texName[sizeof(m.texName) - 1] = '\0';
            }
            recomputeHasAny(st);
            break;
        }

        case kSubResetAll: {
            {
                std::lock_guard<std::mutex> lock(gClothesMutex);
                resetPlayerState(gPlayers[targetPid]);
            }
            // Only rebuild CJ model if local ped is actually CJ (modelIndex == 0);
            // guarded inside rebuildLocalPlayerModel().
            if (isLocal) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    GTAIOSMappedEngine::shared().rebuildLocalPlayerModel();
                });
            }
            break;
        }

        case kSubSetMatWhitelist: {
            if (pos + 1 > length) return;
            const uint8_t count = data[pos++];
            std::lock_guard<std::mutex> lock(gClothesMutex);
            auto& st = gPlayers[targetPid];
            st.matWhitelist.clear();
            for (uint8_t i = 0; i < count && i < 32; ++i) {
                char name[32]{};
                if (!readStr8(data, length, pos, name, sizeof(name))) break;
                if (name[0]) st.matWhitelist.emplace_back(name);
            }
            recomputeHasAny(st);
            break;
        }

        case kSubSetOutfit: {
            if (pos + 6 > length) return;
            PlayerOutfitStateIOS next{};
            next.genderMode = data[pos++];
            next.skinTone = data[pos++];
            std::memcpy(&next.hairColorRGBA, data + pos, 4);
            pos += 4;
            for (uint8_t s = 0; s < kOutfitSlotCount; ++s) {
                if (pos + 3 > length) break;
                uint16_t itemId = 0;
                std::memcpy(&itemId, data + pos, 2); pos += 2;
                const uint8_t colorIdx = data[pos++];
                next.slots[s].itemId = itemId;
                next.slots[s].colorIdx = colorIdx;
            }
            for (uint8_t t = 0; t < kOutfitTattooCount; ++t) {
                if (pos + 2 > length) break;
                uint16_t tatId = 0;
                std::memcpy(&tatId, data + pos, 2); pos += 2;
                next.tattoos[t] = tatId;
            }
            {
                std::lock_guard<std::mutex> lock(gClothesMutex);
                for (uint8_t m = 0; m < OutfitProtocolIOS::kMakeupCount; ++m) {
                    next.makeup[m] = gPlayers[targetPid].outfit.makeup[m];
                }
                gPlayers[targetPid].outfit = next;
                recomputeHasAny(gPlayers[targetPid]);
            }
            break;
        }

        case kSubSetFaceMakeup: {
            std::lock_guard<std::mutex> lock(gClothesMutex);
            auto& st = gPlayers[targetPid];
            for (uint8_t m = 0; m < OutfitProtocolIOS::kMakeupCount; ++m) {
                if (pos + 7 > length) break;
                uint16_t itemId = 0;
                uint32_t colorRGBA = 0xFFFFFFFFu;
                std::memcpy(&itemId, data + pos, 2); pos += 2;
                std::memcpy(&colorRGBA, data + pos, 4); pos += 4;
                const uint8_t opacity = data[pos++];
                st.outfit.makeup[m].itemId    = itemId;
                st.outfit.makeup[m].colorRGBA = colorRGBA;
                st.outfit.makeup[m].opacity   = opacity;
            }
            recomputeHasAny(st);
            break;
        }

        default:
            break;
    }
}

void PedClothesIOS::onPedRenderPre(void* ped) {
    gSavedMats.clear();
    gSavedAtomicCBs.clear();
    gActiveOutfitPed = nullptr;
    gOutfitDrawnThisPass = false;
    gOutfitRenderedAny = false;
    if (!isLikelyHeapPtr(ped)) return;

    void* clump = *reinterpret_cast<void* const*>(static_cast<const uint8_t*>(ped) + kPedRwClumpOffset);
    if (!isLikelyHeapPtr(clump)) return;

    std::lock_guard<std::mutex> lock(gClothesMutex);
    const uint16_t pid = resolvePlayerIdLocked(ped);
    if (pid >= kMaxTrackedPlayers) return;
    auto& st = gPlayers[pid];
    if (!st.hasAny) return;

    // 0. Layered Outfit System (replaces base ped mesh via RpAtomic::renderCallBack swap)
    if (st.outfit.isActive() && OutfitSystemIOS::shared().isAvailable()) {
        gActiveOutfitPed = ped;
        gActiveOutfitState = st.outfit;
        gOutfitDrawnThisPass = false;
        auto* listHead = static_cast<uint8_t*>(clump) + kClumpAtomicListOffset;
        uint8_t* link = *reinterpret_cast<uint8_t**>(listHead);
        int guard = 0;
        while (link && link != listHead && isLikelyHeapPtr(link) && guard++ < 32) {
            uint8_t* nextLink = *reinterpret_cast<uint8_t**>(link);
            uint8_t* atomic = link - kAtomicInClumpLinkOff;
            if (isLikelyHeapPtr(atomic)) {
                auto* cbPtr = reinterpret_cast<AtomicRenderCBFn*>(atomic + kAtomicRenderCBOffset);
                if (*cbPtr != &outfitPedAtomicRenderCB) {
                    gSavedAtomicCBs.push_back({ atomic, *cbPtr });
                    *cbPtr = &outfitPedAtomicRenderCB;
                }
            }
            link = nextLink;
        }
        return;
    }

    const bool hasWhitelist = !st.matWhitelist.empty();
    bool hasOverrides = hasWhitelist;
    if (!hasOverrides) {
        for (const auto& ov : st.matOverrides) if (ov.active) { hasOverrides = true; break; }
    }
    if (!hasOverrides) return;

    // Walk RpClump::atomicList (RwLinkList at clump + 0x10; links point to atomic + 0x60)
    auto* listHead = static_cast<uint8_t*>(clump) + kClumpAtomicListOffset;
    uint8_t* link = *reinterpret_cast<uint8_t**>(listHead);
    int atomicGuard = 0;
    auto& engine = GTAIOSMappedEngine::shared();

    while (link && link != listHead && isLikelyHeapPtr(link) && atomicGuard++ < 32) {
        uint8_t* nextLink = *reinterpret_cast<uint8_t**>(link);
        uint8_t* atomic = link - kAtomicInClumpLinkOff;
        if (isLikelyHeapPtr(atomic)) {
            uint8_t* geom = *reinterpret_cast<uint8_t**>(atomic + kAtomicGeometryOffset);
            if (isLikelyHeapPtr(geom)) {
                uint8_t** matPtrs = *reinterpret_cast<uint8_t***>(geom + kGeomMatPtrsOffset);
                const int32_t numMats = *reinterpret_cast<const int32_t*>(geom + kGeomMatCountOffset);
                if (isLikelyHeapPtr(matPtrs) && numMats > 0 && numMats <= 256) {
                    uint32_t* geomFlagsPtr = reinterpret_cast<uint32_t*>(geom + kGeomFlagsOffset);
                    const uint32_t origGeomFlags = *geomFlagsPtr;
                    for (int32_t m = 0; m < numMats; ++m) {
                        uint8_t* mat = matPtrs[m];
                        if (!isLikelyHeapPtr(mat)) continue;
                        void** texPtr = reinterpret_cast<void**>(mat + kMatTextureOffset);
                        RwRGBA* colPtr = reinterpret_cast<RwRGBA*>(mat + kMatColorOffset);
                        void* origTex = *texPtr;
                        const RwRGBA origCol = *colPtr;
                        const char* curTexName = "";
                        if (isLikelyHeapPtr(origTex)) {
                            curTexName = reinterpret_cast<const char*>(static_cast<const uint8_t*>(origTex) + kTexNameOffset);
                        }

                        bool modified = false;
                        // 1. Material whitelist: hide non-whitelisted materials
                        if (hasWhitelist && curTexName[0] != '\0') {
                            bool allowed = false;
                            for (const auto& w : st.matWhitelist) {
                                if (strncasecmp(curTexName, w.c_str(), 31) == 0) { allowed = true; break; }
                            }
                            if (!allowed) {
                                gSavedMats.push_back({ mat, origTex, origCol, geom, origGeomFlags });
                                *geomFlagsPtr = origGeomFlags | kRpGeomModulateColor;
                                colPtr->a = 0;
                                continue;
                            }
                        }

                        // 2. Material overrides (texture swap + color tint)
                        for (auto& ov : st.matOverrides) {
                            if (!ov.active) continue;
                            bool match = false;
                            if (ov.flags & kMatFlagMatchName) {
                                if (ov.targetTex[0] != '\0' && curTexName[0] != '\0' &&
                                    strncasecmp(curTexName, ov.targetTex, 31) == 0) {
                                    match = true;
                                }
                            } else if (ov.slot == kMatSlotAll || static_cast<int32_t>(ov.slot) == m) {
                                match = true;
                            }
                            if (!match) continue;

                            if (!modified) {
                                gSavedMats.push_back({ mat, origTex, origCol, geom, origGeomFlags });
                                modified = true;
                            }
                            if ((ov.flags & kMatFlagTexture) && ov.newTex[0] != '\0') {
                                if (!ov.texLookupDone) {
                                    ov.cachedTex = engine.getTextureByName(ov.newTex);
                                    ov.texLookupDone = true;
                                }
                                if (ov.cachedTex) {
                                    *texPtr = ov.cachedTex;
                                }
                            }
                            if (ov.flags & kMatFlagColor) {
                                *geomFlagsPtr = origGeomFlags | kRpGeomModulateColor;
                                *colPtr = unpackRGBA(ov.colorRGBA);
                            }
                        }
                    }
                }
            }
        }
        link = nextLink;
    }
}

void PedClothesIOS::onPedRenderPost(void* ped) {
    (void)ped;
    for (auto it = gSavedAtomicCBs.rbegin(); it != gSavedAtomicCBs.rend(); ++it) {
        if (it->atomic) {
            *reinterpret_cast<AtomicRenderCBFn*>(it->atomic + kAtomicRenderCBOffset) = it->origCB;
        }
    }
    gSavedAtomicCBs.clear();
    gActiveOutfitPed = nullptr;
    gOutfitDrawnThisPass = false;
    gOutfitRenderedAny = false;

    if (gSavedMats.empty()) return;
    for (auto it = gSavedMats.rbegin(); it != gSavedMats.rend(); ++it) {
        if (it->mat) {
            *reinterpret_cast<void**>(it->mat + kMatTextureOffset) = it->origTex;
            *reinterpret_cast<RwRGBA*>(it->mat + kMatColorOffset) = it->origColor;
        }
        if (it->geom) {
            *reinterpret_cast<uint32_t*>(it->geom + kGeomFlagsOffset) = it->origGeomFlags;
        }
    }
    gSavedMats.clear();
}

} // namespace zonaapple
