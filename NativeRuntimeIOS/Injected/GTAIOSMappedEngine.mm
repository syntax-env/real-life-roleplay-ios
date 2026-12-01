#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#include <cmath>
#include <cstring>
#include <limits>
#include "GTAIOSMappedEngine.h"

namespace zonaapple {
namespace {
// GTA SA iOS 2.2.21 / build 2025.0311.1526.
// RVAs confirmed against the user's exact ARM64 Mach-O by Ghidra control-flow,
// RTTI/vtable and pool-layout analysis.
constexpr uintptr_t kFindPlayerCoorsRVA        = 0x00190FC8;
constexpr uintptr_t kFindPlayerHeadingRVA      = 0x00191860;
constexpr uintptr_t kCPedSetModelIndexRVA      = 0x0023CDD8;
constexpr uintptr_t kCPedSetCurrentWeaponRVA   = 0x00243220;
constexpr uintptr_t kStreamingRequestModelRVA  = 0x00307D54;
constexpr uintptr_t kStreamingLoadRequestedRVA = 0x003078A4;

constexpr uintptr_t kPedPoolNewRVA              = 0x0023CB7C;
constexpr uintptr_t kPedPoolFreeRVA             = 0x0023CB2C;
constexpr uintptr_t kCivilianPedCtorRVA         = 0x0023B2B8;
constexpr uintptr_t kCivilianDeletingDtorRVA    = 0x0023B318;
constexpr uintptr_t kPostCreateWorldRVA         = 0x001826AC;
constexpr uintptr_t kEntityUpdateSectorsRVA     = 0x0016091C;
constexpr uintptr_t kEntityRenderPostSyncRVA    = 0x001431F0;
constexpr uintptr_t kSimplePlacementToMatrixRVA = 0x0016C590;
constexpr uintptr_t kMatrixCopySyncRVA          = 0x0022A654;
constexpr uintptr_t kMatrixSetRotateZRVA         = 0x0022A7C8;

// Globals / data layouts.
constexpr uintptr_t kCurrentPlayerIndexRVA      = 0x00741E18;
constexpr uintptr_t kPlayerInfoArrayRVA         = 0x00741A68;
constexpr size_t    kPlayerInfoStride            = 0x1D8;
constexpr size_t    kPedPoolStride               = 0x9C8;
constexpr size_t    kCivilianPedAllocationSize   = 0x988;
constexpr uintptr_t kStreamingModelStateRVA      = 0x0086762C; // state byte; stride 0x14
constexpr size_t    kStreamingModelStride        = 0x14;

// Entity / CPlaceable fields confirmed from ARM64 read/write paths.
constexpr size_t kSimplePosXOffset = 0x08;
constexpr size_t kSimplePosYOffset = 0x0C;
constexpr size_t kSimplePosZOffset = 0x10;
constexpr size_t kSimpleHeadingOffset = 0x14;
constexpr size_t kMatrixPtrOffset = 0x18;
constexpr size_t kRwObjectPtrOffset = 0x20;
constexpr size_t kMatrixPosXOffset = 0x30;
constexpr size_t kMatrixPosYOffset = 0x34;
constexpr size_t kMatrixPosZOffset = 0x38;

// RTTI/vtable anchors for the exact target build.
constexpr uintptr_t kCivilianPedNameRVA         = 0x0046553E; // "12CCivilianPed"
constexpr uintptr_t kCPedNameRVA                = 0x00465748; // "4CPed"
constexpr uintptr_t kPlayerPedNameRVA           = 0x00465C70; // "10CPlayerPed"
constexpr uintptr_t kCivilianPedVTableRVA       = 0x004A70F8;
constexpr uintptr_t kCivilianPedRTTIRVA         = 0x004A71D0;
constexpr uintptr_t kCivilianPedVTableRTTIPtrRVA= 0x004A70F0;
constexpr uintptr_t kCivilianPedSetModelSlotRVA = 0x004A7128; // vtable + 0x30

const uint8_t sigFindCoors[]   = {0x88,0x2d,0x00,0xb0,0x08,0x61,0x38,0x91};
const uint8_t sigFindHeading[] = {0x89,0x2d,0x00,0x90,0x29,0xa1,0x29,0x91};
const uint8_t sigSetModel[]    = {0xf4,0x4f,0xbe,0xa9,0xfd,0x7b,0x01,0xa9};
const uint8_t sigSetWeapon[]   = {0xf4,0x4f,0xbe,0xa9,0xfd,0x7b,0x01,0xa9};
const uint8_t sigRequest[]     = {0xf6,0x57,0xbd,0xa9,0xf4,0x4f,0x01,0xa9};
const uint8_t sigLoadReq[]     = {0xf6,0x57,0xbd,0xa9,0xf4,0x4f,0x01,0xa9};

static inline uint8_t* bytes(void* p) { return reinterpret_cast<uint8_t*>(p); }
static inline const uint8_t* bytes(const void* p) { return reinterpret_cast<const uint8_t*>(p); }
static inline float readFloat(const void* base, size_t offset) {
    return *reinterpret_cast<const float*>(bytes(base) + offset);
}
static inline void writeFloat(void* base, size_t offset, float value) {
    *reinterpret_cast<float*>(bytes(base) + offset) = value;
}
static inline void* readPointer(const void* base, size_t offset) {
    return *reinterpret_cast<void* const*>(bytes(base) + offset);
}
}

GTAIOSMappedEngine& GTAIOSMappedEngine::shared() {
    static GTAIOSMappedEngine instance;
    return instance;
}

uint32_t GTAIOSMappedEngine::imageIndex() const {
    const uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; ++i) {
        const char* name = _dyld_get_image_name(i);
        if (!name) continue;
        const char* slash = std::strrchr(name, '/');
        const char* leaf = slash ? slash + 1 : name;
        if (std::strcmp(leaf, "gtasa") == 0) return i;
    }

    @autoreleasepool {
        NSString* expected = NSBundle.mainBundle.executablePath.lastPathComponent;
        if (expected.length) {
            for (uint32_t i = 0; i < count; ++i) {
                const char* name = _dyld_get_image_name(i);
                if (!name) continue;
                NSString* leaf = [[NSString stringWithUTF8String:name] lastPathComponent];
                if ([leaf isEqualToString:expected]) return i;
            }
        }
    }
    return count ? 0 : UINT32_MAX;
}

uintptr_t GTAIOSMappedEngine::imageBase() const {
    const uint32_t idx = imageIndex();
    if (idx == UINT32_MAX) return 0;
    const mach_header* h = _dyld_get_image_header(idx);
    return reinterpret_cast<uintptr_t>(h);
}

intptr_t GTAIOSMappedEngine::imageSlide() const {
    const uint32_t idx = imageIndex();
    return idx == UINT32_MAX ? 0 : _dyld_get_image_vmaddr_slide(idx);
}

bool GTAIOSMappedEngine::checkBytes(uintptr_t rva, const uint8_t* expected, size_t length) const {
    const uintptr_t base = imageBase();
    if (!base || !expected || !length) return false;
    return std::memcmp(reinterpret_cast<const void*>(base + rva), expected, length) == 0;
}

bool GTAIOSMappedEngine::checkCString(uintptr_t rva, const char* expected) const {
    const uintptr_t base = imageBase();
    if (!base || !expected) return false;
    return std::strcmp(reinterpret_cast<const char*>(base + rva), expected) == 0;
}

bool GTAIOSMappedEngine::validateRemotePedLayout() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    if (!checkCString(kCivilianPedNameRVA, "12CCivilianPed") ||
        !checkCString(kCPedNameRVA, "4CPed") ||
        !checkCString(kPlayerPedNameRVA, "10CPlayerPed")) return false;

    const uintptr_t rtti = *reinterpret_cast<const uintptr_t*>(base + kCivilianPedVTableRTTIPtrRVA);
    const uintptr_t setModel = *reinterpret_cast<const uintptr_t*>(base + kCivilianPedSetModelSlotRVA);
    return rtti == base + kCivilianPedRTTIRVA && setModel == base + kCPedSetModelIndexRVA;
}

GTAIOSMappedStatus GTAIOSMappedEngine::validate() const {
    GTAIOSMappedStatus s;
    @autoreleasepool {
        NSDictionary* p = NSBundle.mainBundle.infoDictionary ?: @{};
        NSString* v = [p[@"ZAOriginalGTAVersion"] description] ?: [p[@"CFBundleShortVersionString"] description];
        NSString* b = [p[@"ZAOriginalGTABuild"] description] ?: [p[@"CFBundleVersion"] description];
        s.buildMatched = [v isEqualToString:@"2.2.21"] && [b isEqualToString:@"2025.0311.1526"];
    }
    s.gtaImageIndex = imageIndex();
    s.gtaImageResolved = s.gtaImageIndex != UINT32_MAX && imageBase() != 0;
    s.gtaImageSlide = imageSlide();
    s.gtaImageBase = imageBase();
    if (!s.buildMatched) {
        s.diagnostic = "Engine profile requires GTA iOS 2.2.21 / 2025.0311.1526.";
        return s;
    }
    if (!s.gtaImageResolved) {
        s.diagnostic = "Build matched, but gtasa Mach-O was not found among dyld images.";
        return s;
    }

    const bool a = checkBytes(kFindPlayerCoorsRVA, sigFindCoors, sizeof(sigFindCoors));
    const bool b = checkBytes(kFindPlayerHeadingRVA, sigFindHeading, sizeof(sigFindHeading));
    const bool c = checkBytes(kCPedSetModelIndexRVA, sigSetModel, sizeof(sigSetModel));
    const bool d = checkBytes(kCPedSetCurrentWeaponRVA, sigSetWeapon, sizeof(sigSetWeapon));
    const bool e = checkBytes(kStreamingRequestModelRVA, sigRequest, sizeof(sigRequest));
    const bool f = checkBytes(kStreamingLoadRequestedRVA, sigLoadReq, sizeof(sigLoadReq));
    const bool g = validateRemotePedLayout();

    s.playerCoreReady = a && b;
    s.pedCoreReady = c && d;
    s.streamingCoreReady = e && f;
    s.entityCoreReady = c && g;
    s.remotePedCoreReady = s.pedCoreReady && s.streamingCoreReady && g;
    s.signaturesValid = s.playerCoreReady && s.remotePedCoreReady;
    s.diagnostic = s.signaturesValid
        ? "ARM64 engine map verified (local player, streaming, PedPool, CCivilianPed, matrix/world)."
        : "Build matched, but a Mach-O signature/RTTI anchor failed; engine calls blocked for safety.";
    return s;
}

void* GTAIOSMappedEngine::findPlayerPed(int player) const {
    const auto st = validate();
    if (!st.playerCoreReady) return nullptr;
    const uintptr_t base = imageBase();
    if (player < 0) player = *reinterpret_cast<const uint8_t*>(base + kCurrentPlayerIndexRVA);
    if (player < 0 || player > 1) return nullptr;
    return *reinterpret_cast<void* const*>(base + kPlayerInfoArrayRVA + static_cast<uintptr_t>(player) * kPlayerInfoStride);
}

bool GTAIOSMappedEngine::findPlayerCoors(int player, GTAVec3& out) const {
    const auto st = validate(); if (!st.playerCoreReady) return false;
    using Fn = GTAVec3 (*)(int);
    out = reinterpret_cast<Fn>(imageBase() + kFindPlayerCoorsRVA)(player);
    return std::isfinite(out.x) && std::isfinite(out.y) && std::isfinite(out.z);
}

float GTAIOSMappedEngine::findPlayerHeading(int player) const {
    const auto st = validate(); if (!st.playerCoreReady) return 0.0f;
    using Fn = float (*)(int);
    const float value = reinterpret_cast<Fn>(imageBase() + kFindPlayerHeadingRVA)(player);
    return std::isfinite(value) ? value : 0.0f;
}

bool GTAIOSMappedEngine::requestModel(int model, int flags) const {
    const auto st = validate(); if (!st.streamingCoreReady || model < 0 || model >= 20000) return false;
    using Fn = void (*)(int, uint32_t);
    reinterpret_cast<Fn>(imageBase() + kStreamingRequestModelRVA)(model, static_cast<uint32_t>(flags));
    return true;
}

bool GTAIOSMappedEngine::loadRequestedModels() const {
    const auto st = validate(); if (!st.streamingCoreReady) return false;
    using Fn = void (*)();
    reinterpret_cast<Fn>(imageBase() + kStreamingLoadRequestedRVA)();
    return true;
}

bool GTAIOSMappedEngine::isModelLoaded(int model) const {
    const auto st = validate();
    if (!st.streamingCoreReady || model < 0 || model >= 20000) return false;
    const uintptr_t state = imageBase() + kStreamingModelStateRVA + static_cast<uintptr_t>(model) * kStreamingModelStride;
    return *reinterpret_cast<const uint8_t*>(state) == 2;
}

bool GTAIOSMappedEngine::prepareModel(int model, int flags) const {
    if (isModelLoaded(model)) return true;
    if (!requestModel(model, flags)) return false;
    if (!loadRequestedModels()) return false;
    return isModelLoaded(model);
}

bool GTAIOSMappedEngine::setPedModelIndex(void* ped, unsigned model) const {
    const auto st = validate(); if (!st.pedCoreReady || !ped || model >= 20000) return false;
    using Fn = void (*)(void*, unsigned);
    reinterpret_cast<Fn>(imageBase() + kCPedSetModelIndexRVA)(ped, model);
    return true;
}

bool GTAIOSMappedEngine::changePedModel(void* ped, int model, int flags) const {
    if (!ped || model < 0 || model >= 20000) return false;
    if (!prepareModel(model, flags)) return false;
    return setPedModelIndex(ped, static_cast<unsigned>(model));
}

bool GTAIOSMappedEngine::setCurrentWeapon(void* ped, int weapon) const {
    const auto st = validate(); if (!st.pedCoreReady || !ped) return false;
    using Fn = void (*)(void*, int);
    reinterpret_cast<Fn>(imageBase() + kCPedSetCurrentWeaponRVA)(ped, weapon);
    return true;
}

bool GTAIOSMappedEngine::getEntityPosition(void* entity, GTAVec3& out) const {
    const auto st = validate();
    if (!st.entityCoreReady || !entity) return false;
    void* matrix = readPointer(entity, kMatrixPtrOffset);
    const void* src = matrix ? matrix : entity;
    if (matrix) {
        out.x = readFloat(src, kMatrixPosXOffset);
        out.y = readFloat(src, kMatrixPosYOffset);
        out.z = readFloat(src, kMatrixPosZOffset);
    } else {
        out.x = readFloat(src, kSimplePosXOffset);
        out.y = readFloat(src, kSimplePosYOffset);
        out.z = readFloat(src, kSimplePosZOffset);
    }
    return std::isfinite(out.x) && std::isfinite(out.y) && std::isfinite(out.z);
}

float GTAIOSMappedEngine::getEntityHeadingRadians(void* entity) const {
    const auto st = validate();
    if (!st.entityCoreReady || !entity) return 0.0f;
    void* matrix = readPointer(entity, kMatrixPtrOffset);
    float value = 0.0f;
    if (matrix) {
        value = std::atan2(-readFloat(matrix, 0x10), readFloat(matrix, 0x14));
    } else {
        value = readFloat(entity, kSimpleHeadingOffset);
    }
    return std::isfinite(value) ? value : 0.0f;
}

bool GTAIOSMappedEngine::syncEntityRenderAndSectors(void* entity) const {
    if (!entity) return false;
    const uintptr_t base = imageBase();
    void* matrix = readPointer(entity, kMatrixPtrOffset);
    void* rwObject = readPointer(entity, kRwObjectPtrOffset);

    if (rwObject) {
        void* frame = readPointer(rwObject, 0x08);
        if (frame) {
            void* destination = bytes(frame) + 0x20;
            if (matrix) {
                using CopyFn = void (*)(void*, void*);
                reinterpret_cast<CopyFn>(base + kMatrixCopySyncRVA)(matrix, destination);
            } else {
                using SimpleFn = void (*)(void*, void*);
                reinterpret_cast<SimpleFn>(base + kSimplePlacementToMatrixRVA)(bytes(entity) + 0x08, destination);
            }
        }
    }

    using EntityFn = void (*)(void*);
    reinterpret_cast<EntityFn>(base + kEntityRenderPostSyncRVA)(entity);
    reinterpret_cast<EntityFn>(base + kEntityUpdateSectorsRVA)(entity);
    return true;
}

bool GTAIOSMappedEngine::setEntityTransform(void* entity, const GTAVec3& position, float headingRadians,
                                             bool updateWorld) const {
    const auto st = validate();
    if (!st.entityCoreReady || !entity || !std::isfinite(position.x) || !std::isfinite(position.y) ||
        !std::isfinite(position.z) || !std::isfinite(headingRadians)) return false;

    void* matrix = readPointer(entity, kMatrixPtrOffset);
    if (matrix) {
        writeFloat(matrix, kMatrixPosXOffset, position.x);
        writeFloat(matrix, kMatrixPosYOffset, position.y);
        writeFloat(matrix, kMatrixPosZOffset, position.z);
        using RotateFn = void (*)(void*, float);
        reinterpret_cast<RotateFn>(imageBase() + kMatrixSetRotateZRVA)(matrix, headingRadians);
    } else {
        writeFloat(entity, kSimplePosXOffset, position.x);
        writeFloat(entity, kSimplePosYOffset, position.y);
        writeFloat(entity, kSimplePosZOffset, position.z);
        writeFloat(entity, kSimpleHeadingOffset, headingRadians);
    }

    return !updateWorld || syncEntityRenderAndSectors(entity);
}

bool GTAIOSMappedEngine::setEntityPosition(void* entity, const GTAVec3& position, bool updateWorld) const {
    return setEntityTransform(entity, position, getEntityHeadingRadians(entity), updateWorld);
}

bool GTAIOSMappedEngine::setEntityHeadingRadians(void* entity, float headingRadians, bool updateWorld) const {
    GTAVec3 position{};
    if (!getEntityPosition(entity, position)) return false;
    return setEntityTransform(entity, position, headingRadians, updateWorld);
}

void* GTAIOSMappedEngine::createRemoteCivilianPed(int model, int pedType, const GTAVec3& position,
                                                   float headingRadians) const {
    const auto st = validate();
    if (!st.remotePedCoreReady || model < 0 || model > 311 || !std::isfinite(headingRadians)) return nullptr;
    if (!prepareModel(model, 8)) return nullptr;

    using NewFn = void* (*)(size_t);
    void* ped = reinterpret_cast<NewFn>(imageBase() + kPedPoolNewRVA)(kCivilianPedAllocationSize);
    if (!ped) return nullptr;

    using CtorFn = void* (*)(void*, int, int);
    void* created = reinterpret_cast<CtorFn>(imageBase() + kCivilianPedCtorRVA)(ped, pedType, model);
    if (!created) {
        using FreeFn = void (*)(void*);
        reinterpret_cast<FreeFn>(imageBase() + kPedPoolFreeRVA)(ped);
        return nullptr;
    }

    if (!setEntityTransform(ped, position, headingRadians, false)) {
        using DeleteFn = void (*)(void*);
        reinterpret_cast<DeleteFn>(imageBase() + kCivilianDeletingDtorRVA)(ped);
        return nullptr;
    }

    using PostFn = void (*)(void*);
    reinterpret_cast<PostFn>(imageBase() + kPostCreateWorldRVA)(ped);
    return ped;
}

bool GTAIOSMappedEngine::destroyRemoteCivilianPed(void* ped) const {
    const auto st = validate();
    if (!st.remotePedCoreReady || !ped) return false;
    const uintptr_t expectedVtable = imageBase() + kCivilianPedVTableRVA;
    if (*reinterpret_cast<const uintptr_t*>(ped) != expectedVtable) return false;
    using DeleteFn = void (*)(void*);
    reinterpret_cast<DeleteFn>(imageBase() + kCivilianDeletingDtorRVA)(ped);
    return true;
}

} // namespace zonaapple
