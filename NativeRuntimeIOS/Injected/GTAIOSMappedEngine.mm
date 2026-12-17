#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <strings.h>
#include <limits>
#include <vector>
#include "GTAIOSMappedEngine.h"
#include "GTAIOSStaticHooks.h"
#include "PedClothesIOS.h"
#include "WeaponSkinIOS.h"
#include "RealLifeEffectsIOS.h"
#import "ZonaApplePathRedirect.h"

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
constexpr uintptr_t kMatrixSetRotateZRVA        = 0x0022A7C8;

// Vehicle & Object factory/pool RVAs (verified against GTA SA iOS 2.2.21 Mach-O).
constexpr uintptr_t kCreateVehicleByModelRVA    = 0x00096124; // switches on m_nVehicleType (all 11 classes)
constexpr uintptr_t kVehiclePoolNewRVA          = 0x00408960;
constexpr uintptr_t kVehiclePoolDeleteRVA       = 0x0040889C;
constexpr uintptr_t kObjectPoolNewRVA           = 0x00235850;
constexpr uintptr_t kObjectPoolDeleteRVA        = 0x00235808;
constexpr uintptr_t kObjectCtorRVA              = 0x00235448;
constexpr uintptr_t kObjectDeletingDtorRVA      = 0x002357B0;

// Globals / data layouts.
constexpr uintptr_t kCurrentPlayerIndexRVA      = 0x00741E18;
constexpr uintptr_t kPlayerInfoArrayRVA         = 0x00741A68;
constexpr uintptr_t kGameStateRVA               = 0x00928ADC; // 0..10 (8=MainMenu, 9=CGame::Initialise, 10=InGame)
constexpr uintptr_t kRockstarLegalDoneFnRVA     = 0x0043AB30; // sets atomic<uint8_t> at +0x6771B8 = 1
constexpr uintptr_t kRockstarInitialDoneFnRVA   = 0x0043AB44; // sets atomic<uint8_t> at +0x6771B9 = 1
constexpr uintptr_t kMobileMenuRVA              = 0x00790DE8; // gMobileMenu
constexpr uintptr_t kMobileMenuUnloadFnRVA      = 0x001DD534; // MobileMenu::Unload(this)
constexpr uintptr_t kMobileMenuRestartFlagRVA   = 0x00790E54; // gMobileMenu (0x790DE8) + 0x6C (m_bWantToRestart / New Game)
constexpr uintptr_t kMobileMenuLoadGameFlagRVA  = 0x00790E55; // gMobileMenu (0x790DE8) + 0x6D (m_bWantToLoad / Load Savegame)
constexpr uintptr_t kScriptCommandTableRVA      = 0x0049AB08; // 27 x {fn, adj} CRunningScript::ProcessCommands* table
constexpr uintptr_t kScriptBucket0FnRVA         = 0x000DD1B4; // ProcessCommands0To99 anchor
constexpr uintptr_t kPtrNodeDoubleLinkPoolPtrRVA = 0x00734FC8; // CPools::ms_pPtrNodeDoubleLinkPool
constexpr uintptr_t kPedPoolPtrRVA              = 0x00734FD8; // CPools::ms_pPedPool
constexpr uintptr_t kVehiclePoolPtrRVA          = 0x00734FE0; // CPools::ms_pVehiclePool
constexpr uintptr_t kBuildingPoolPtrRVA         = 0x00734FE8; // CPools::ms_pBuildingPool
constexpr uintptr_t kObjectPoolPtrRVA           = 0x00734FF0; // CPools::ms_pObjectPool
constexpr uintptr_t kDummyPoolPtrRVA            = 0x00734FF8; // CPools::ms_pDummyPool
constexpr size_t    kVehiclePoolStride          = 0xC68;
constexpr size_t    kBuildingPoolStride         = 0x60;
constexpr size_t    kObjectPoolStride           = 0x220;
constexpr size_t    kDummyPoolStride            = 0x60;
// CModelInfo fixed CStore addresses, capacities, and constructors (GTA SA iOS 2.2.21).
constexpr uintptr_t kModelInfoPtrsRVA           = 0x007BC170; // CBaseModelInfo* ms_modelInfoPtrs[20000]
constexpr uintptr_t kBaseModelInfoCtorRVA       = 0x0022C470;
constexpr uintptr_t kVehicleModelInfoCtorRVA    = 0x0022F5AC;
constexpr uintptr_t kPedStoreCountRVA           = 0x0065FA70; // capacity 278 (0x8250 / 0x78)
constexpr int32_t   kPedStoreVanillaCap         = 278;
constexpr uintptr_t kPedModelInfoVTableRVA      = 0x004A6A50; // 0x4A6A40 + 0x10
constexpr uintptr_t kVehicleStoreCountRVA       = 0x006070A8; // capacity 212 (0x589C0 / 0x6B0)
constexpr int32_t   kVehicleStoreVanillaCap     = 212;
constexpr uintptr_t kAtomicStoreCountRVA        = 0x00509608; // capacity 14000 (0xF6180 / 0x48)
constexpr int32_t   kAtomicStoreVanillaCap      = 14000;
constexpr uintptr_t kAtomicModelInfoVTableRVA   = 0x004A6588; // 0x4A6578 + 0x10
constexpr uintptr_t kTimeStoreCountRVA          = 0x00600D78; // capacity 169
constexpr int32_t   kTimeStoreVanillaCap        = 169;
constexpr uintptr_t kTimeModelInfoVTableRVA     = 0x004A68F0; // 0x4A68E0 + 0x10
constexpr uintptr_t kWeaponStoreCountRVA        = 0x00604250; // capacity 51 (stride 0x58)
constexpr int32_t   kWeaponStoreVanillaCap      = 51;
constexpr uintptr_t kWeaponModelInfoVTableRVA   = 0x004A6BC0; // CWeaponModelInfo vtable
constexpr uintptr_t kClumpStoreCountRVA         = 0x006053E0; // capacity 92 (stride 0x50)
constexpr int32_t   kClumpStoreVanillaCap       = 92;
constexpr uintptr_t kClumpModelInfoVTableRVA    = 0x004A6788; // CClumpModelInfo vtable
constexpr size_t    kPlayerInfoStride           = 0x1D8;
constexpr size_t    kPedPoolStride              = 0x9C8;
constexpr size_t    kCivilianPedAllocationSize  = 0x988;
constexpr size_t    kObjectAllocationSize       = 0x1F8;
constexpr uintptr_t kStreamingModelInfoBaseRVA  = 0x0086761C; // CStreaming::ms_aInfoForModel[26316], stride 0x14
constexpr uintptr_t kStreamingModelStateRVA     = 0x0086762C; // +0x10 m_nLoadState (0=None, 1=Loaded, 2=Requested, 3=Channeled, 4=Finishing)
constexpr size_t    kStreamingModelStride       = 0x14;
constexpr uintptr_t kStreamingFilesBaseRVA      = 0x008E8064; // CStreaming::ms_files[8], stride 0x30 (+0x2C = stream handle)
constexpr size_t    kStreamingFileStride        = 0x30;
constexpr uintptr_t kStreamingAddImageToListRVA = 0x003040C8; // CStreaming::AddImageToList(const char*, bool)
constexpr uintptr_t kMobileSettingsRVA          = 0x00790F38; // MobileSettings::ms_MobileSettings[], stride 0x28
constexpr uintptr_t kSettingMenuItemVTableRVA   = 0x004A0868; // SettingMenuItem vtable (0x4A0858 + 0x10)
constexpr uintptr_t kOperatorNewRVA             = 0x0043DD84; // operator new(size_t)
constexpr uintptr_t kMobileMenuAddItemRVA       = 0x001E1150; // BaseSettingsScreen::AddMenuItem(void*)
// TextureDatabaseRuntime RVAs (verified in GTA SA iOS 2.2.21 at 0x15275c / 0x83528).
constexpr uintptr_t kTexDbLoadRVA               = 0x002C034C; // TextureDatabaseRuntime::Load(const char*, bool, int)
constexpr uintptr_t kTexDbGetRVA                = 0x002C0760; // TextureDatabaseRuntime::GetDatabase(const char*)
constexpr uintptr_t kTexDbRegisterRVA           = 0x002BF208; // TextureDatabaseRuntime::Register(void*)
constexpr uintptr_t kTexDbGetTextureRVA         = 0x002BF374; // TextureDatabaseRuntime::GetTexture(const char*)
// RenderWare 3.6 3D immediate-mode & state RVAs (verified in GTA SA iOS 2.2.21)
constexpr uintptr_t kRwRenderStateSetRVA        = 0x002B77BC; // RwRenderStateSet(RwRenderState, void*)
constexpr uintptr_t kRwIm3DTransformRVA         = 0x002B2184; // RwIm3DTransform(verts, numVerts, ltm, flags)
constexpr uintptr_t kRwIm3DRenderPrimitiveRVA   = 0x002B2498; // RwIm3DRenderPrimitive(RwPrimitiveType)
constexpr uintptr_t kRwIm3DEndRVA               = 0x002B226C; // RwIm3DEnd()
constexpr uintptr_t kDefinedStateRVA            = 0x0031917C; // DefinedState()
// RenderWare Clump/Stream/Image/Raster/Texture/Skin RVAs (verified in GTA SA iOS 2.2.21)
constexpr uintptr_t kRwStreamOpenRVA            = 0x002BA850;
constexpr uintptr_t kRwStreamFindChunkRVA       = 0x002B6FA4;
constexpr uintptr_t kRpClumpStreamReadRVA       = 0x002C3A80;
constexpr uintptr_t kRwStreamCloseRVA           = 0x002BA71C;
constexpr uintptr_t kRpClumpDestroyRVA          = 0x002C35CC;
constexpr uintptr_t kRwImageCreateRVA           = 0x002ADC5C;
constexpr uintptr_t kRwImageAllocatePixelsRVA   = 0x002ADD94;
constexpr uintptr_t kRwImageFindRasterFormatRVA = 0x002AEF80; // RwImageFindRasterFormat(img, type, &w, &h, &d, &flags)
constexpr uintptr_t kRwImageDestroyRVA          = 0x002ADCD0;
constexpr uintptr_t kRwRasterCreateRVA          = 0x002AF350; // RwRasterCreate(w, h, depth, flags)
constexpr uintptr_t kRwRasterSetFromImageRVA    = 0x002AEF44; // RwRasterSetFromImage(raster, image)
constexpr uintptr_t kRwRasterDestroyRVA         = 0x002AF0E0; // RwRasterDestroy(raster)
constexpr uintptr_t kRwTextureCreateRVA         = 0x002B04E8;
constexpr uintptr_t kRwTextureSetNameRVA        = 0x002B0574;
constexpr uintptr_t kRwTextureDestroyRVA        = 0x002B03EC; // RwTextureDestroy(RwTexture*)
constexpr uintptr_t kGetFirstSkinnedAtomicRVA   = 0x00319328;
constexpr uintptr_t kGetAnimHierarchyFromClumpRVA = 0x00319738; // GetAnimHierarchyFromSkinClump(RpClump*)
constexpr uintptr_t kRpHAnimIDGetIndexRVA       = 0x00297900; // RpHAnimIDGetIndex(RpHAnimHierarchy*, int)
constexpr uintptr_t kRpHAnimHierGetMatricesRVA  = 0x002978B8; // RpHAnimHierarchyGetMatrixArray(RpHAnimHierarchy*)
constexpr uintptr_t kRpSkinAtomicSetHierRVA     = 0x0029DD10; // RpSkinAtomicSetHAnimHierarchy(RpAtomic*, RpHAnimHierarchy*)
constexpr uintptr_t kRpSkinAtomicGetHierRVA     = 0x0029DD24; // RpSkinAtomicGetHAnimHierarchy(RpAtomic*)
constexpr uintptr_t kRpSkinGeomGetSkinRVA       = 0x0029DD38; // RpSkinGeometryGetSkin(RpGeometry*)
constexpr uintptr_t kRwObjHasFrameSetFrameRVA   = 0x002B2124; // _rwObjectHasFrameSetFrame (0x2B2120 was prev func's BL ___stack_chk_fail!)
constexpr uintptr_t kMobileMenuResumeGameFnRVA  = 0x001EC924; // Native resume after CMobileMenu teardown (inits CTouchInterface & CPad)
constexpr uintptr_t kHudWantsToDrawRVA          = 0x00725368; // CHud::m_Wants_To_Draw_Hud (verified via opcode 0x0826)

// Entity / CPlaceable / CVehicle fields confirmed from ARM64 read/write paths.
constexpr size_t kSimplePosXOffset    = 0x08;
constexpr size_t kSimplePosYOffset    = 0x0C;
constexpr size_t kSimplePosZOffset    = 0x10;
constexpr size_t kSimpleHeadingOffset = 0x14;
constexpr size_t kMatrixPtrOffset     = 0x18;
constexpr size_t kRwObjectPtrOffset   = 0x20;
constexpr size_t kEntityFlagsOffset   = 0x28;
constexpr size_t kEntityModelIndexOffset = 0x32;
constexpr size_t kEntityAreaCodeOffset   = 0x4B;
constexpr size_t kMatrixPosXOffset    = 0x30;
constexpr size_t kMatrixPosYOffset    = 0x34;
constexpr size_t kMatrixPosZOffset    = 0x38;
constexpr size_t kVehicleColor1Offset = 0x574;
constexpr size_t kVehicleColor2Offset = 0x575;
constexpr size_t kVehicleHealthOffset = 0x634;

// RTTI/vtable anchors for the exact target build.
constexpr uintptr_t kCivilianPedNameRVA          = 0x0046553E; // "12CCivilianPed"
constexpr uintptr_t kCPedNameRVA                 = 0x00465748; // "4CPed"
constexpr uintptr_t kPlayerPedNameRVA            = 0x00465C70; // "10CPlayerPed"
constexpr uintptr_t kAutomobileNameRVA           = 0x0046BEFE; // "11CAutomobile"
constexpr uintptr_t kObjectNameRVA               = 0x00465518; // "7CObject"
constexpr uintptr_t kCivilianPedVTableRVA        = 0x004A70F8;
constexpr uintptr_t kCivilianPedRTTIRVA          = 0x004A71D0;
constexpr uintptr_t kCivilianPedVTableRTTIPtrRVA = 0x004A70F0;
constexpr uintptr_t kCivilianPedSetModelSlotRVA  = 0x004A7128; // vtable + 0x30
constexpr uintptr_t kObjectVTableRVA             = 0x004A6F28;
constexpr uintptr_t kObjectRTTIRVA               = 0x004A6FE8;
constexpr uintptr_t kObjectVTableRTTIPtrRVA      = 0x004A6F20;

const uint8_t sigFindCoors[]     = {0x88,0x2d,0x00,0xb0,0x08,0x61,0x38,0x91};
const uint8_t sigFindHeading[]   = {0x89,0x2d,0x00,0x90,0x29,0xa1,0x29,0x91};
const uint8_t sigSetModel[]      = {0xf4,0x4f,0xbe,0xa9,0xfd,0x7b,0x01,0xa9};
const uint8_t sigSetWeapon[]     = {0xf4,0x4f,0xbe,0xa9,0xfd,0x7b,0x01,0xa9};
const uint8_t sigRequest[]       = {0xf6,0x57,0xbd,0xa9,0xf4,0x4f,0x01,0xa9};
const uint8_t sigLoadReq[]       = {0xf6,0x57,0xbd,0xa9,0xf4,0x4f,0x01,0xa9};
const uint8_t sigCreateVehicle[] = {0xf6,0x57,0xbd,0xa9,0xf4,0x4f,0x01,0xa9};
const uint8_t sigVehicleNew[]    = {0x09,0x00,0x80,0x52,0x68,0x19,0x00,0x90};
const uint8_t sigObjectNew[]     = {0x09,0x00,0x80,0x52,0xe8,0x27,0x00,0xf0};
const uint8_t sigObjectCtor[]    = {0xf6,0x57,0xbd,0xa9,0xf4,0x4f,0x01,0xa9};
const uint8_t sigObjectDelDtor[] = {0xfd,0x7b,0xbf,0xa9,0xfd,0x03,0x00,0x91};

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
} // namespace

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

bool GTAIOSMappedEngine::validateVehicleAndObjectLayouts() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    if (!checkCString(kAutomobileNameRVA, "11CAutomobile") ||
        !checkCString(kObjectNameRVA, "7CObject")) return false;

    const uintptr_t objRtti = *reinterpret_cast<const uintptr_t*>(base + kObjectVTableRTTIPtrRVA);
    return objRtti == base + kObjectRTTIRVA;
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
    const bool vo = validateVehicleAndObjectLayouts();
    const bool vehOk = vo &&
        checkBytes(kCreateVehicleByModelRVA, sigCreateVehicle, sizeof(sigCreateVehicle)) &&
        checkBytes(kVehiclePoolNewRVA, sigVehicleNew, sizeof(sigVehicleNew));
    const bool objOk = vo &&
        checkBytes(kObjectPoolNewRVA, sigObjectNew, sizeof(sigObjectNew)) &&
        checkBytes(kObjectCtorRVA, sigObjectCtor, sizeof(sigObjectCtor)) &&
        checkBytes(kObjectDeletingDtorRVA, sigObjectDelDtor, sizeof(sigObjectDelDtor));

    const auto hookStatus = GTAIOSStaticHooks::shared().inspect();
    s.staticHooksReady = hookStatus.tableFound;
    s.staticHookCount = hookStatus.hookCount;

    s.playerCoreReady = a && b;
    s.pedCoreReady = c && d;
    s.streamingCoreReady = e && f;
    s.entityCoreReady = c && g;
    s.remotePedCoreReady = s.pedCoreReady && s.streamingCoreReady && g;
    s.vehicleCoreReady = s.streamingCoreReady && vehOk;
    s.objectCoreReady = s.streamingCoreReady && objOk;
    const uintptr_t bucket0Fn = *reinterpret_cast<const uintptr_t*>(imageBase() + kScriptCommandTableRVA);
    s.scriptCoreReady = (bucket0Fn == imageBase() + kScriptBucket0FnRVA);
    s.signaturesValid = s.playerCoreReady && s.remotePedCoreReady;
    s.diagnostic = s.signaturesValid
        ? "ARM64 engine map verified (peds, streaming, scripts=" + std::string(s.scriptCoreReady ? "ON" : "OFF") +
          ", vehicles=" + std::string(s.vehicleCoreReady ? "ON" : "OFF") +
          ", objects=" + std::string(s.objectCoreReady ? "ON" : "OFF") +
          ", wxHooks=" + std::to_string(s.staticHookCount) + ")."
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
    void* ped = findPlayerPed(player);
    return ped ? getEntityHeadingRadians(ped) : 0.0f;
}

static bool hasValidStreamArchiveEntry(uintptr_t base, int model) {
    if (!base || model < 0 || model >= 20000) return false;
    const uint8_t* info = reinterpret_cast<const uint8_t*>(
        base + kStreamingModelInfoBaseRVA + static_cast<size_t>(model) * kStreamingModelStride);
    if (info[0x10] == 1) return true; // already LOADSTATE_LOADED
    const uint32_t cdSize = *reinterpret_cast<const uint32_t*>(info + 0x0C);
    const uint8_t imgId   = info[0x07];
    if (cdSize == 0 || imgId >= 8) return false;
    // Verify the IMG archive is actually mounted; otherwise CdStreamThread dereferences
    // NULL in OS_FileSetPosition -> SIGSEGV fault=0x8!
    // Verified on iOS 2.2.21: slot 0 ("TEXDB\GTA3.IMG") legitimately has streamHandle == 0
    // (0 << 24), while unmounted slots have empty m_szName or streamHandle == 0xFFFFFFFF.
    const uint8_t* fileEntry = reinterpret_cast<const uint8_t*>(
        base + kStreamingFilesBaseRVA + static_cast<size_t>(imgId) * kStreamingFileStride);
    const uint32_t streamHandle = *reinterpret_cast<const uint32_t*>(fileEntry + 0x2C);
    if (streamHandle == 0xFFFFFFFFu) return false;
    if (streamHandle != 0) return true;
    const char* fname = reinterpret_cast<const char*>(fileEntry);
    // Slot 0 legitimately has streamHandle == 0 (0 << 24) whether it is REALLIFE.IMG or GTA3.IMG.
    return (imgId == 0 && fname[0] != '\0');
}

static bool isSafeModelForRequest(uintptr_t base, int model) {
    if (!base || model < 0 || model >= 20000) return false;
    void* mi = reinterpret_cast<void* const*>(base + kModelInfoPtrsRVA)[model];
    if (!mi) return false;
    const uintptr_t vtable = *reinterpret_cast<const uintptr_t*>(mi);
    if (vtable < 0x100000000ULL || (vtable & 0x7ULL) != 0) return false;
    // Validate m_nTxdIndex (+0x12) so RequestModel(20000 + txdIdx) cannot index out of bounds.
    const int16_t txdIdx = *reinterpret_cast<const int16_t*>(reinterpret_cast<const uint8_t*>(mi) + 0x12);
    if (txdIdx < -1 || (txdIdx >= 0 && (20000 + static_cast<int>(txdIdx)) >= 25000)) {
        return false;
    }
    // Validate mi->GetAnimFileIndex() (vtable + 0x78): CStreaming::RequestModel (0x307F2C..0x307F48)
    // recursively calls RequestModel(25575 + animIdx, 8) with NO bounds check -> SIGBUS if garbage!
    using GetAnimFn = int (*)(void*);
    auto getAnim = *reinterpret_cast<GetAnimFn const*>(vtable + 0x78);
    if (getAnim) {
        const int animIdx = getAnim(mi);
        if (animIdx != -1 && (animIdx < 0 || (25575 + animIdx) >= 26316)) {
            return false;
        }
    }
    return hasValidStreamArchiveEntry(base, model);
}

bool GTAIOSMappedEngine::requestModel(int model, int flags) const {
    const auto st = validate();
    if (!st.streamingCoreReady || model < 0 || model >= 20000) return false;
    const uintptr_t base = imageBase();
    if (!isSafeModelForRequest(base, model)) return false;
    using Fn = void (*)(int, uint32_t);
    reinterpret_cast<Fn>(base + kStreamingRequestModelRVA)(model, static_cast<uint32_t>(flags));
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
    // GTA SA iOS 2.2.21 CStreamingInfo::m_nLoadState: 1 = LOADSTATE_LOADED, 2 = LOADSTATE_REQUESTED.
    return *reinterpret_cast<const uint8_t*>(state) == 1;
}

bool GTAIOSMappedEngine::prepareModel(int model, int flags) const {
    if (model < 0 || model >= 20000) return false;
    const uintptr_t base = imageBase();
    if (!base) return false;
    // Never request a model slot without a valid CBaseModelInfo AND a valid CD archive entry
    // (otherwise CdStreamThread calls OS_FileSetPosition(NULL, offset) -> SIGSEGV fault=0x8!).
    void* mi = reinterpret_cast<void* const*>(base + kModelInfoPtrsRVA)[model];
    if (!mi) return false;
    const uint8_t loadState = *reinterpret_cast<const uint8_t*>(
        base + kStreamingModelStateRVA + static_cast<uintptr_t>(model) * kStreamingModelStride);
    if (loadState == 1) return true; // LOADSTATE_LOADED
    if (!isSafeModelForRequest(base, model)) return false;
    // Prefer GTA's native synchronous script opcodes (REQUEST_MODEL + LOAD_ALL_MODELS_NOW)
    // so the model finishes loading immediately instead of returning while async I/O is pending.
    if (isWorldRunning()) {
        runScriptCommand(0x0247, "i", model); // REQUEST_MODEL
        runScriptCommand(0x038B, "");         // LOAD_ALL_MODELS_NOW (synchronous)
        if (isModelLoaded(model) || runScriptCommand(0x0248, "i", model) != 0) {
            return true;
        }
    }
    if (loadState == 0) {
        if (!requestModel(model, flags)) return false;
    }
    loadRequestedModels();
    return isModelLoaded(model);
}

std::string GTAIOSMappedEngine::describeModelStreamState(int model) const {
    const uintptr_t base = imageBase();
    if (!base || model < 0 || model >= 20000) return "invalid";
    void* mi = reinterpret_cast<void* const*>(base + kModelInfoPtrsRVA)[model];
    const uint8_t* info = reinterpret_cast<const uint8_t*>(
        base + kStreamingModelInfoBaseRVA + static_cast<size_t>(model) * kStreamingModelStride);
    const uint8_t loadState = info[0x10];
    const uint8_t imgId = info[0x07];
    const uint32_t cdSize = *reinterpret_cast<const uint32_t*>(info + 0x0C);
    uint32_t handle = 0;
    const char* fname = "";
    if (imgId < 8) {
        const uint8_t* fe = reinterpret_cast<const uint8_t*>(
            base + kStreamingFilesBaseRVA + static_cast<size_t>(imgId) * kStreamingFileStride);
        handle = *reinterpret_cast<const uint32_t*>(fe + 0x2C);
        fname = reinterpret_cast<const char*>(fe);
    }
    char buf[160];
    std::snprintf(buf, sizeof(buf), "mi=%d st=%u cd=%u img=%u h=0x%x f=%.24s",
                  mi ? 1 : 0, (unsigned)loadState, (unsigned)cdSize, (unsigned)imgId,
                  (unsigned)handle, fname ? fname : "");
    return std::string(buf);
}

static bool hasValidColModel(uintptr_t base, int modelId) {
    if (!base || modelId < 0 || modelId >= 20000) return false;
    void* mi = reinterpret_cast<void* const*>(base + kModelInfoPtrsRVA)[modelId];
    if (!mi) return false;
    // CEntity::GetBoundCentre (0x1430f8) and CEntity::Add (0x1605fc) dereference
    // mi->m_pColModel (+0x30) + 0x18 without a null check -> SIGSEGV fault=0x18 if null!
    void* col = readPointer(mi, 0x30);
    return col != nullptr;
}

// Permanent non-owning fallback CColModel (ARM64 layout verified from CEntity::GetBoundCentre 0x1430f8:
// +0x00 CBox m_boundBox (min/max 6 floats), +0x18 CSphere m_boundSphere (center 3 floats + radius),
// +0x28 m_nColSlot, +0x29 m_nFlags, +0x30 CColData* m_pColData = nullptr).
// Allows custom reallife.ide objects without a separate .col file to spawn & render without crashing.
struct alignas(16) FallbackColModelIOS {
    float minX, minY, minZ;
    float maxX, maxY, maxZ;
    float sphereX, sphereY, sphereZ;
    float sphereRadius;
    uint8_t colSlot;
    uint8_t flags;
    uint8_t pad[6];
    void* colData;
};
static FallbackColModelIOS gFallbackObjectColModel = {
    -4.0f, -4.0f, -4.0f,
     4.0f,  4.0f,  4.0f,
     0.0f,  0.0f,  0.0f,
     7.0f,
     0, 0, {0, 0, 0, 0, 0, 0},
     nullptr
};

static bool ensureValidColModel(uintptr_t base, int modelId) {
    if (!base || modelId < 0 || modelId >= 20000) return false;
    void* mi = reinterpret_cast<void* const*>(base + kModelInfoPtrsRVA)[modelId];
    if (!mi) return false;
    if (readPointer(mi, 0x30) == nullptr) {
        // m_bOwnsColModel is already 0 when m_pColModel was null, so GTA will never free this static fallback.
        *reinterpret_cast<void**>(bytes(mi) + 0x30) = &gFallbackObjectColModel;
    }
    return true;
}

bool GTAIOSMappedEngine::setPedModelIndex(void* ped, unsigned model) const {
    const auto st = validate(); if (!st.pedCoreReady || !ped || model >= 20000) return false;
    using Fn = void (*)(void*, unsigned);
    reinterpret_cast<Fn>(imageBase() + kCPedSetModelIndexRVA)(ped, model);
    return true;
}

bool GTAIOSMappedEngine::changePedModel(void* ped, int model, int flags) const {
    if (!ped || model < 0 || model >= 20000) return false;
    if (model != 0 && !prepareModel(model, flags)) return false;
    // For the local player ped (CJ), raw CPed::SetModelIndex does not destroy the
    // existing RW clump/clothes, leaving CJ visually unchanged. Use GTA's native
    // SET_PLAYER_MODEL (0x09C7) which cleanly swaps the local player's mesh.
    if (ped == findPlayerPed(-1) && isWorldRunning()) {
        runScriptCommand(0x09C7, "ii", 0, model);
        return true;
    }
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

bool GTAIOSMappedEngine::getEntityQuaternion(void* entity, float& qw, float& qx, float& qy, float& qz) const {
    const auto st = validate();
    if (!st.entityCoreReady || !entity) return false;
    void* matrix = readPointer(entity, kMatrixPtrOffset);
    if (matrix) {
        const float rx = readFloat(matrix, 0x00), ry = readFloat(matrix, 0x04), rz = readFloat(matrix, 0x08);
        const float ux = readFloat(matrix, 0x10), uy = readFloat(matrix, 0x14), uz = readFloat(matrix, 0x18);
        const float ax = readFloat(matrix, 0x20), ay = readFloat(matrix, 0x24), az = readFloat(matrix, 0x28);
        if (std::isfinite(rx) && std::isfinite(ry) && std::isfinite(rz) &&
            std::isfinite(ux) && std::isfinite(uy) && std::isfinite(uz) &&
            std::isfinite(ax) && std::isfinite(ay) && std::isfinite(az)) {
            // Exact PC/Android SA-MP CQuaternion::SetFromMatrix(RwMatrix*)
            qw = std::sqrt(std::max(0.0f, 1.0f + rx + uy + az)) * 0.5f;
            qx = std::sqrt(std::max(0.0f, 1.0f + rx - uy - az)) * 0.5f;
            qy = std::sqrt(std::max(0.0f, 1.0f - rx + uy - az)) * 0.5f;
            qz = std::sqrt(std::max(0.0f, 1.0f - rx - uy + az)) * 0.5f;
            qx = std::copysign(qx, ay - uz);
            qy = std::copysign(qy, rz - ax);
            qz = std::copysign(qz, ux - ry);
            const float norm = std::sqrt(qw * qw + qx * qx + qy * qy + qz * qz);
            if (norm > 1e-5f) {
                const float inv = 1.0f / norm;
                qw *= inv; qx *= inv; qy *= inv; qz *= inv;
                return true;
            }
        }
    }
    const float h = getEntityHeadingRadians(entity);
    const float half = h * 0.5f;
    qw = std::cos(half);
    qx = 0.0f;
    qy = 0.0f;
    qz = -std::sin(half); // SA-MP convention: z = copysign(|sin(h/2)|, up.x - right.y) = -sin(h/2)
    return true;
}

bool GTAIOSMappedEngine::syncEntityRenderOnly(void* entity) const {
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
    return true;
}

bool GTAIOSMappedEngine::syncEntityRenderAndSectors(void* entity) const {
    if (!syncEntityRenderOnly(entity)) return false;
    const uintptr_t base = imageBase();
    const int16_t modelIndex = *reinterpret_cast<const int16_t*>(bytes(entity) + 0x32);
    if (hasValidColModel(base, static_cast<int>(modelIndex))) {
        using EntityFn = void (*)(void*);
        reinterpret_cast<EntityFn>(base + kEntityUpdateSectorsRVA)(entity);
    }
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

bool GTAIOSMappedEngine::setEntityTransformEuler(void* entity, const GTAVec3& position,
                                                 float rxDeg, float ryDeg, float rzDeg,
                                                 bool updateWorld) const {
    const auto st = validate();
    if (!st.entityCoreReady || !entity || !std::isfinite(position.x) || !std::isfinite(position.y) ||
        !std::isfinite(position.z) || !std::isfinite(rxDeg) || !std::isfinite(ryDeg) || !std::isfinite(rzDeg)) {
        return false;
    }
    constexpr float kDegToRad = 3.14159265358979323846f / 180.0f;
    const float rx = rxDeg * kDegToRad;
    const float ry = ryDeg * kDegToRad;
    const float rz = rzDeg * kDegToRad;

    void* matrix = readPointer(entity, kMatrixPtrOffset);
    if (matrix) {
        const float cx = std::cos(rx), sx = std::sin(rx);
        const float cy = std::cos(ry), sy = std::sin(ry);
        const float cz = std::cos(rz), sz = std::sin(rz);
        // Exact GTA:SA CMatrix::SetRotate(rx, ry, rz)
        writeFloat(matrix, 0x00, cz * cy - sz * sx * sy);
        writeFloat(matrix, 0x04, cz * sx * sy + sz * cy);
        writeFloat(matrix, 0x08, -cx * sy);
        writeFloat(matrix, 0x10, -sz * cx);
        writeFloat(matrix, 0x14, cz * cx);
        writeFloat(matrix, 0x18, sx);
        writeFloat(matrix, 0x20, cz * sy + sz * sx * cy);
        writeFloat(matrix, 0x24, sz * sy - cz * sx * cy);
        writeFloat(matrix, 0x28, cx * cy);
        writeFloat(matrix, kMatrixPosXOffset, position.x);
        writeFloat(matrix, kMatrixPosYOffset, position.y);
        writeFloat(matrix, kMatrixPosZOffset, position.z);
    } else {
        writeFloat(entity, kSimplePosXOffset, position.x);
        writeFloat(entity, kSimplePosYOffset, position.y);
        writeFloat(entity, kSimplePosZOffset, position.z);
        writeFloat(entity, kSimpleHeadingOffset, rz);
    }
    return !updateWorld || syncEntityRenderAndSectors(entity);
}

bool GTAIOSMappedEngine::setEntityTransformQuat(void* entity, const GTAVec3& position,
                                                float qw, float qx, float qy, float qz,
                                                bool updateWorld) const {
    const auto st = validate();
    if (!st.entityCoreReady || !entity ||
        !std::isfinite(position.x) || !std::isfinite(position.y) || !std::isfinite(position.z) ||
        !std::isfinite(qw) || !std::isfinite(qx) || !std::isfinite(qy) || !std::isfinite(qz)) {
        return false;
    }
    const float norm = std::sqrt(qw * qw + qx * qx + qy * qy + qz * qz);
    if (norm < 1e-5f) { qw = 1.0f; qx = qy = qz = 0.0f; }
    else { const float inv = 1.0f / norm; qw *= inv; qx *= inv; qy *= inv; qz *= inv; }

    void* matrix = readPointer(entity, kMatrixPtrOffset);
    if (matrix) {
        // Exact PC/Android SA-MP CQuaternion::GetMatrix(RwMatrix*) layout
        const float sqw = qw * qw, sqx = qx * qx, sqy = qy * qy, sqz = qz * qz;
        writeFloat(matrix, 0x00,  sqx - sqy - sqz + sqw);
        writeFloat(matrix, 0x04,  2.0f * (qx * qy - qz * qw));
        writeFloat(matrix, 0x08,  2.0f * (qx * qz + qy * qw));
        writeFloat(matrix, 0x10,  2.0f * (qx * qy + qz * qw));
        writeFloat(matrix, 0x14, -sqx + sqy - sqz + sqw);
        writeFloat(matrix, 0x18,  2.0f * (qy * qz - qx * qw));
        writeFloat(matrix, 0x20,  2.0f * (qx * qz - qy * qw));
        writeFloat(matrix, 0x24,  2.0f * (qy * qz + qx * qw));
        writeFloat(matrix, 0x28, -sqx - sqy + sqz + sqw);
        writeFloat(matrix, kMatrixPosXOffset, position.x);
        writeFloat(matrix, kMatrixPosYOffset, position.y);
        writeFloat(matrix, kMatrixPosZOffset, position.z);
    } else {
        const float upX = 2.0f * (qx * qy + qz * qw);
        const float upY = -qx * qx + qy * qy - qz * qz + qw * qw;
        writeFloat(entity, kSimplePosXOffset, position.x);
        writeFloat(entity, kSimplePosYOffset, position.y);
        writeFloat(entity, kSimplePosZOffset, position.z);
        writeFloat(entity, kSimpleHeadingOffset, std::atan2(-upX, upY));
    }
    return !updateWorld || syncEntityRenderAndSectors(entity);
}

bool GTAIOSMappedEngine::setPhysicalMoveSpeed(void* entity, float vx, float vy, float vz) const {
    if (!entity || !std::isfinite(vx) || !std::isfinite(vy) || !std::isfinite(vz)) return false;
    // Verified from GET_CAR_SPEED (opcode 0x02E3 at 0xFB5D0) on GTA SA iOS 2.2.21 ARM64:
    // CPhysical::m_vecMoveSpeed is at +0x68, +0x6C, +0x70 (NOT +0x6C..+0x74!).
    writeFloat(entity, 0x68, vx);
    writeFloat(entity, 0x6C, vy);
    writeFloat(entity, 0x70, vz);
    return true;
}

bool GTAIOSMappedEngine::setEntityTransformEulerScaled(void* entity, const GTAVec3& position,
                                                       float rxDeg, float ryDeg, float rzDeg,
                                                       float scaleX, float scaleY, float scaleZ,
                                                       bool updateWorld) const {
    if (!setEntityTransformEuler(entity, position, rxDeg, ryDeg, rzDeg, false)) return false;
    auto clampScale = [](float s) {
        if (!std::isfinite(s) || s <= 0.05f) return 1.0f;
        return std::max(0.05f, std::min(5.0f, s));
    };
    const float sx = clampScale(scaleX);
    const float sy = clampScale(scaleY);
    const float sz = clampScale(scaleZ);
    void* matrix = readPointer(entity, kMatrixPtrOffset);
    if (matrix && (std::fabs(sx - 1.0f) > 1e-3f || std::fabs(sy - 1.0f) > 1e-3f || std::fabs(sz - 1.0f) > 1e-3f)) {
        writeFloat(matrix, 0x00, readFloat(matrix, 0x00) * sx);
        writeFloat(matrix, 0x04, readFloat(matrix, 0x04) * sx);
        writeFloat(matrix, 0x08, readFloat(matrix, 0x08) * sx);
        writeFloat(matrix, 0x10, readFloat(matrix, 0x10) * sy);
        writeFloat(matrix, 0x14, readFloat(matrix, 0x14) * sy);
        writeFloat(matrix, 0x18, readFloat(matrix, 0x18) * sy);
        writeFloat(matrix, 0x20, readFloat(matrix, 0x20) * sz);
        writeFloat(matrix, 0x24, readFloat(matrix, 0x24) * sz);
        writeFloat(matrix, 0x28, readFloat(matrix, 0x28) * sz);
    }
    if (updateWorld) syncEntityRenderAndSectors(entity);
    return true;
}

static int sampBoneToGtaBoneId(int sampBone) {
    switch (sampBone) {
        case 1:  return 3;  // Spine
        case 2:  return 5;  // Head
        case 3:  return 32; // Left upper arm
        case 4:  return 22; // Right upper arm
        case 5:  return 34; // Left hand
        case 6:  return 24; // Right hand
        case 7:  return 41; // Left thigh
        case 8:  return 51; // Right thigh
        case 9:  return 43; // Left foot
        case 10: return 53; // Right foot
        case 11: return 52; // Right calf
        case 12: return 42; // Left calf
        case 13: return 33; // Left forearm
        case 14: return 23; // Right forearm
        case 15: return 31; // Left clavicle
        case 16: return 21; // Right clavicle
        case 17: return 4;  // Neck
        case 18: return 8;  // Jaw
        default: return 3;  // Fallback: Spine
    }
}

void GTAIOSMappedEngine::setObjectCollision(void* object, bool enabled) const {
    if (!object || !isWorldRunning()) return;
    const int32_t handle = getObjectHandle(object);
    if (handle > 0) {
        runScriptCommand(0x0382, "ii", handle, enabled ? 1 : 0); // SET_OBJECT_COLLISION
    }
}

bool GTAIOSMappedEngine::updateAttachedObjectToPedBone(void* obj, void* ped, int sampBoneId,
                                                       float ox, float oy, float oz,
                                                       float rxDeg, float ryDeg, float rzDeg,
                                                       float scaleX, float scaleY, float scaleZ) const {
    if (!obj || !ped) return false;
    const uintptr_t base = imageBase();
    if (!base) return false;

    void* clump = readPointer(ped, 0x20); // CEntity::m_pRwObject (RpClump*)
    if (!clump) return false;

    using GetHierFn = void* (*)(void*);
    using GetIdxFn  = int (*)(void*, int);
    using GetMatsFn = const float* (*)(void*);

    void* hier = reinterpret_cast<GetHierFn>(base + kGetAnimHierarchyFromClumpRVA)(clump);
    if (!hier) return false;

    const int gtaBone = sampBoneToGtaBoneId(sampBoneId);
    const int idx = reinterpret_cast<GetIdxFn>(base + kRpHAnimIDGetIndexRVA)(hier, gtaBone);
    if (idx < 0 || idx >= 128) return false;

    const float* mats = reinterpret_cast<GetMatsFn>(base + kRpHAnimHierGetMatricesRVA)(hier);
    if (!mats) return false;

    // RwMatrix stride = 0x40 (16 floats): right[0..2], up[4..6], at[8..10], pos[12..14]
    const float* bm = mats + static_cast<size_t>(idx) * 16u;
    const float brx = bm[0],  bry = bm[1],  brz = bm[2];
    const float bux = bm[4],  buy = bm[5],  buz = bm[6];
    const float bax = bm[8],  bay = bm[9],  baz = bm[10];
    const float bpx = bm[12], bpy = bm[13], bpz = bm[14];

    if (!std::isfinite(bpx) || !std::isfinite(bpy) || !std::isfinite(bpz) ||
        std::fabs(bpx) >= 20000.0f || std::fabs(bpy) >= 20000.0f || std::fabs(bpz) >= 20000.0f) {
        return false;
    }

    // 1. Exact SA-MP bone-local offset -> world position (matches Android CPlayerPed::ProcessAttach)
    const float posX = bpx + brx * ox + bux * oy + bax * oz;
    const float posY = bpy + bry * ox + buy * oy + bay * oz;
    const float posZ = bpz + brz * ox + buz * oy + baz * oz;

    // 2. Apply local rotations X -> Y -> Z onto the bone's 3x3 basis (RwMatrixRotate rwCOMBINEPRECONCAT)
    float r0 = brx, r1 = bry, r2 = brz;
    float u0 = bux, u1 = buy, u2 = buz;
    float a0 = bax, a1 = bay, a2 = baz;

    constexpr float kDegToRad = 3.14159265358979323846f / 180.0f;
    if (std::isfinite(rxDeg) && std::fabs(rxDeg) > 1e-4f) {
        const float c = std::cos(rxDeg * kDegToRad), s = std::sin(rxDeg * kDegToRad);
        const float nu0 = u0 * c + a0 * s, nu1 = u1 * c + a1 * s, nu2 = u2 * c + a2 * s;
        const float na0 = a0 * c - u0 * s, na1 = a1 * c - u1 * s, na2 = a2 * c - u2 * s;
        u0 = nu0; u1 = nu1; u2 = nu2;
        a0 = na0; a1 = na1; a2 = na2;
    }
    if (std::isfinite(ryDeg) && std::fabs(ryDeg) > 1e-4f) {
        const float c = std::cos(ryDeg * kDegToRad), s = std::sin(ryDeg * kDegToRad);
        const float nr0 = r0 * c - a0 * s, nr1 = r1 * c - a1 * s, nr2 = r2 * c - a2 * s;
        const float na0 = r0 * s + a0 * c, na1 = r1 * s + a1 * c, na2 = r2 * s + a2 * c;
        r0 = nr0; r1 = nr1; r2 = nr2;
        a0 = na0; a1 = na1; a2 = na2;
    }
    if (std::isfinite(rzDeg) && std::fabs(rzDeg) > 1e-4f) {
        const float c = std::cos(rzDeg * kDegToRad), s = std::sin(rzDeg * kDegToRad);
        const float nr0 = r0 * c + u0 * s, nr1 = r1 * c + u1 * s, nr2 = r2 * c + u2 * s;
        const float nu0 = u0 * c - r0 * s, nu1 = u1 * c - r1 * s, nu2 = u2 * c - r2 * s;
        r0 = nr0; r1 = nr1; r2 = nr2;
        u0 = nu0; u1 = nu1; u2 = nu2;
    }

    // 3. Apply clamped scale to basis vectors
    auto clampScale = [](float v) {
        if (!std::isfinite(v) || v <= 0.05f) return 1.0f;
        return std::max(0.05f, std::min(5.0f, v));
    };
    const float sx = clampScale(scaleX);
    const float sy = clampScale(scaleY);
    const float sz = clampScale(scaleZ);

    void* matrix = readPointer(obj, kMatrixPtrOffset);
    if (!matrix) return false;
    writeFloat(matrix, 0x00, r0 * sx);
    writeFloat(matrix, 0x04, r1 * sx);
    writeFloat(matrix, 0x08, r2 * sx);
    writeFloat(matrix, 0x10, u0 * sy);
    writeFloat(matrix, 0x14, u1 * sy);
    writeFloat(matrix, 0x18, u2 * sy);
    writeFloat(matrix, 0x20, a0 * sz);
    writeFloat(matrix, 0x24, a1 * sz);
    writeFloat(matrix, 0x28, a2 * sz);
    writeFloat(matrix, 0x30, posX);
    writeFloat(matrix, 0x34, posY);
    writeFloat(matrix, 0x38, posZ);

    // Sync simple placement + RwFrame LTM without triggering physics collision
    writeFloat(obj, kSimplePosXOffset, posX);
    writeFloat(obj, kSimplePosYOffset, posY);
    writeFloat(obj, kSimplePosZOffset, posZ);
    syncEntityRenderAndSectors(obj);
    return true;
}

bool GTAIOSMappedEngine::setPhysicalTurnSpeed(void* entity, float tx, float ty, float tz) const {
    if (!entity || !std::isfinite(tx) || !std::isfinite(ty) || !std::isfinite(tz)) return false;
    // CPhysical::m_vecTurnSpeed immediately follows m_vecMoveSpeed (+0x68..+0x70) at +0x74, +0x78, +0x7C.
    writeFloat(entity, 0x74, tx);
    writeFloat(entity, 0x78, ty);
    writeFloat(entity, 0x7C, tz);
    return true;
}

bool GTAIOSMappedEngine::getPhysicalMoveSpeed(void* entity, GTAVec3& out) const {
    if (!entity) return false;
    out.x = readFloat(entity, 0x68);
    out.y = readFloat(entity, 0x6C);
    out.z = readFloat(entity, 0x70);
    return std::isfinite(out.x) && std::isfinite(out.y) && std::isfinite(out.z);
}

bool GTAIOSMappedEngine::getPhysicalTurnSpeed(void* entity, GTAVec3& out) const {
    if (!entity) return false;
    out.x = readFloat(entity, 0x74);
    out.y = readFloat(entity, 0x78);
    out.z = readFloat(entity, 0x7C);
    return std::isfinite(out.x) && std::isfinite(out.y) && std::isfinite(out.z);
}

bool GTAIOSMappedEngine::setEntityPosition(void* entity, const GTAVec3& position, bool updateWorld) const {
    return setEntityTransform(entity, position, getEntityHeadingRadians(entity), updateWorld);
}

bool GTAIOSMappedEngine::setEntityHeadingRadians(void* entity, float headingRadians, bool updateWorld) const {
    GTAVec3 position{};
    if (!getEntityPosition(entity, position)) return false;
    return setEntityTransform(entity, position, headingRadians, updateWorld);
}

bool GTAIOSMappedEngine::setPedTransform(void* ped, const GTAVec3& position, float headingRadians,
                                         bool updateWorld) const {
    if (!ped || !std::isfinite(headingRadians)) return false;
    // Verified in GTA:SA iOS v2.2.21 SET_CHAR_HEADING (0x1000F759C):
    // CPed::m_fCurrentRotation = +0x6C4, CPed::m_fAimingRotation = +0x6C8.
    // Both MUST be updated or CPed::ProcessControl snaps the ped back to its stale heading every frame!
    writeFloat(ped, 0x6C4, headingRadians);
    writeFloat(ped, 0x6C8, headingRadians);
    return setEntityTransform(ped, position, headingRadians, updateWorld);
}

bool GTAIOSMappedEngine::setPedHeadingRadians(void* ped, float headingRadians, bool updateWorld) const {
    GTAVec3 position{};
    if (!getEntityPosition(ped, position)) return false;
    return setPedTransform(ped, position, headingRadians, updateWorld);
}

void* GTAIOSMappedEngine::createRemoteCivilianPed(int model, int pedType, const GTAVec3& position,
                                                  float headingRadians) const {
    const auto st = validate();
    if (!st.remotePedCoreReady || !isWorldRunning() || model < 0 || model >= 20000 || !std::isfinite(headingRadians)) return nullptr;
    if (!prepareModel(model, 8)) return nullptr;
    if (!hasValidColModel(imageBase(), model)) return nullptr;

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

    if (!setPedTransform(ped, position, headingRadians, false)) {
        using DeleteFn = void (*)(void*);
        reinterpret_cast<DeleteFn>(imageBase() + kCivilianDeletingDtorRVA)(ped);
        return nullptr;
    }

    using PostFn = void (*)(void*);
    reinterpret_cast<PostFn>(imageBase() + kPostCreateWorldRVA)(ped);
    const int32_t actor = getPedHandle(ped);
    if (actor) {
        // 65543 (0x10007) = DM_PED_EMPTY (m_empty.ped, verified in gtasa v2.2.21 @ 0x100157868).
        // Completely disables singleplayer NPC AI reactions (fleeing, fighting back, cowering, wandering).
        runScriptCommand(0x060B, "ii", actor, 65543); // SET_CHAR_DECISION_MAKER(actor, DM_PED_EMPTY)
        runScriptCommand(0x0619, "ii", actor, 1);     // SET_CHAR_STAY_IN_SAME_PLACE(actor, true)
        runScriptCommand(0x0446, "ii", actor, 0);     // SET_CHAR_SUFFERS_CRITICAL_HITS(actor, false)
        runScriptCommand(0x0792, "i", actor);         // CLEAR_CHAR_TASKS_IMMEDIATELY
        // Lock remote ped into clean SA-MP PED:idle_stance (blocks all singleplayer NPC idle anims & wandering).
        runScriptCommand(0x0812, "issfiiiii", actor, "idle_stance", "PED", 4.0, 1, 0, 0, 0, 0);
    }
    return ped;
}

bool GTAIOSMappedEngine::destroyRemoteCivilianPed(void* ped) const {
    const auto st = validate();
    if (!st.remotePedCoreReady || !ped) return false;
    const int32_t pedHandle = getPedHandle(ped);
    if (pedHandle <= 0) return false; // already freed in pool
    if (isWorldRunning()) {
        // Use GTA:SA's native DELETE_CHAR (0x009B) so CWorld::Remove(ped), vehicle seat
        // unlinking, task/animation cleanup, and pool deletion all happen safely without
        // leaving a dangling CPed* inside CWorld::ms_aSectors.
        runScriptCommand(0x009B, "i", pedHandle);
        if (getPedHandle(ped) == 0) {
            return true;
        }
    }
    const uintptr_t expectedVtable = imageBase() + kCivilianPedVTableRVA;
    if (*reinterpret_cast<const uintptr_t*>(ped) != expectedVtable) return false;
    using DeleteFn = void (*)(void*);
    reinterpret_cast<DeleteFn>(imageBase() + kCivilianDeletingDtorRVA)(ped);
    return true;
}

void* GTAIOSMappedEngine::createVehicle(int modelId, const GTAVec3& position, float headingRadians,
                                        int color1, int color2, float health) const {
    const auto st = validate();
    if (!st.vehicleCoreReady || !isWorldRunning() || modelId < 400 || modelId >= 20000 || !std::isfinite(headingRadians)) return nullptr;
    if (!prepareModel(modelId, 8)) return nullptr;
    if (!hasValidColModel(imageBase(), modelId)) return nullptr;

    // Prefer GTA:SA's native CREATE_CAR (0x00A5) — identical to Android SA-MP vehicle.cpp —
    // so wheels, suspension, physics, and RenderWare clump/frame are fully initialized.
    void* veh = nullptr;
    int32_t vehHandle = 0;
    runScriptCommand(0x00A5, "ifffv", modelId, (double)position.x, (double)position.y, (double)position.z, &vehHandle);
    if (vehHandle) {
        veh = getVehicleByHandle(vehHandle);
    }

    if (!veh) {
        // Fallback to direct CVehicle factory (0x00096124) + CWorld::Add + RW frame sync.
        using FactoryFn = void* (*)(int, int);
        veh = reinterpret_cast<FactoryFn>(imageBase() + kCreateVehicleByModelRVA)(modelId, 2 /* MISSION_VEHICLE */);
        if (!veh) return nullptr;
        setEntityTransform(veh, position, headingRadians, false);
        using PostFn = void (*)(void*);
        reinterpret_cast<PostFn>(imageBase() + kPostCreateWorldRVA)(veh);
    }

    if (color1 >= 0) bytes(veh)[kVehicleColor1Offset] = static_cast<uint8_t>(color1 & 0xFF);
    if (color2 >= 0) bytes(veh)[kVehicleColor2Offset] = static_cast<uint8_t>(color2 & 0xFF);
    if (std::isfinite(health) && health > 0.0f) {
        writeFloat(veh, kVehicleHealthOffset, health);
    }
    setEntityTransform(veh, position, headingRadians, true);
    return veh;
}

bool GTAIOSMappedEngine::destroyVehicle(void* vehicle) const {
    const auto st = validate();
    if (!st.vehicleCoreReady || !vehicle) return false;
    if (isWorldRunning()) {
        int32_t vehHandle = getVehicleHandle(vehicle);
        if (vehHandle > 0) {
            runScriptCommand(0x00A6, "i", vehHandle); // DELETE_CAR
            if (getVehicleByHandle(vehHandle) != vehicle) {
                return true;
            }
        }
    }
    auto* vtable = *reinterpret_cast<void* const* const*>(vehicle);
    if (!vtable || !vtable[1]) return false;
    // Virtual deleting destructor at vtable slot 1 handles every CVehicle subclass safely.
    using DeletingDtorFn = void (*)(void*);
    reinterpret_cast<DeletingDtorFn>(vtable[1])(vehicle);
    return true;
}

void GTAIOSMappedEngine::destroyAllPoolVehicles() const {
    const uintptr_t base = imageBase();
    if (!base || !isWorldRunning()) return;
    const void* pool = *reinterpret_cast<void* const*>(base + kVehiclePoolPtrRVA);
    if (!pool) return;
    uint8_t* objs = *reinterpret_cast<uint8_t* const*>(bytes(pool) + 0x00);
    const uint8_t* flags = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x08);
    const int32_t size = *reinterpret_cast<const int32_t*>(bytes(pool) + 0x10);
    if (!objs || !flags || size <= 0 || size > 4096) return;
    for (int32_t i = 0; i < size; ++i) {
        if ((flags[i] & 0x80u) != 0) continue; // free slot
        void* veh = objs + static_cast<size_t>(i) * kVehiclePoolStride;
        destroyVehicle(veh);
    }
}

bool GTAIOSMappedEngine::setVehicleHealth(void* vehicle, float health) const {
    if (!vehicle || !std::isfinite(health)) return false;
    writeFloat(vehicle, kVehicleHealthOffset, health);
    return true;
}

bool GTAIOSMappedEngine::setVehicleColors(void* vehicle, int color1, int color2) const {
    if (!vehicle) return false;
    if (color1 >= 0) bytes(vehicle)[kVehicleColor1Offset] = static_cast<uint8_t>(color1 & 0xFF);
    if (color2 >= 0) bytes(vehicle)[kVehicleColor2Offset] = static_cast<uint8_t>(color2 & 0xFF);
    return true;
}

int32_t GTAIOSMappedEngine::getVehicleHandle(void* vehicle) const {
    if (!vehicle) return 0;
    const uintptr_t base = imageBase();
    if (!base) return 0;
    const void* pool = *reinterpret_cast<void* const*>(base + kVehiclePoolPtrRVA);
    if (!pool) return 0;
    const uint8_t* objs = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x00);
    const uint8_t* flags = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x08);
    const int32_t size = *reinterpret_cast<const int32_t*>(bytes(pool) + 0x10);
    if (!objs || !flags || size <= 0) return 0;
    const uintptr_t vaddr = reinterpret_cast<uintptr_t>(vehicle);
    const uintptr_t oaddr = reinterpret_cast<uintptr_t>(objs);
    if (vaddr < oaddr) return 0;
    const uintptr_t diff = vaddr - oaddr;
    if (diff % kVehiclePoolStride != 0) return 0;
    const int32_t idx = static_cast<int32_t>(diff / kVehiclePoolStride);
    if (idx < 0 || idx >= size) return 0;
    if ((flags[idx] & 0x80u) != 0) return 0; // freed pool slot
    return (idx << 8) | static_cast<int32_t>(flags[idx]);
}

void* GTAIOSMappedEngine::getVehicleByHandle(int32_t handle) const {
    if (handle <= 0) return nullptr;
    const uintptr_t base = imageBase();
    if (!base) return nullptr;
    const void* pool = *reinterpret_cast<void* const*>(base + kVehiclePoolPtrRVA);
    if (!pool) return nullptr;
    uint8_t* objs = *reinterpret_cast<uint8_t* const*>(bytes(pool) + 0x00);
    const uint8_t* flags = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x08);
    const int32_t size = *reinterpret_cast<const int32_t*>(bytes(pool) + 0x10);
    if (!objs || !flags || size <= 0) return nullptr;
    const int32_t idx = handle >> 8;
    const uint8_t expectedFlag = static_cast<uint8_t>(handle & 0xFF);
    if (idx < 0 || idx >= size) return nullptr;
    if ((flags[idx] & 0x80) != 0 || flags[idx] != expectedFlag) return nullptr;
    return objs + static_cast<size_t>(idx) * kVehiclePoolStride;
}

float GTAIOSMappedEngine::getVehicleHealthByHandle(int32_t vehHandle) const {
    void* veh = getVehicleByHandle(vehHandle);
    if (!veh) return 1000.0f;
    const float hp = readFloat(veh, kVehicleHealthOffset);
    return std::isfinite(hp) ? hp : 1000.0f;
}

float GTAIOSMappedEngine::getVehicleSpeedMetersPerSec(int32_t vehHandle) const {
    if (!isWorldRunning() || !vehHandle) return 0.0f;
    int32_t rawSpeed = 0;
    runScriptCommand(0x02E3, "iv", vehHandle, &rawSpeed);
    float speed = 0.0f;
    std::memcpy(&speed, &rawSpeed, sizeof(float));
    return std::isfinite(speed) && speed >= 0.0f && speed < 300.0f ? speed : 0.0f;
}

bool GTAIOSMappedEngine::setVehicleParams(int32_t vehHandle, int engine, int lights, int doorsLocked) const {
    return setVehicleParamsEx(vehHandle, engine, lights, -1, doorsLocked, -1);
}

bool GTAIOSMappedEngine::setVehicleParamsEx(int32_t vehHandle, int engine, int lights, int alarm, int doorsLocked, int siren) const {
    if (!isWorldRunning() || !vehHandle) return false;
    if (engine >= 0) runScriptCommand(0x0918, "ii", vehHandle, engine ? 1 : 0);
    if (lights >= 0) runScriptCommand(0x067F, "ii", vehHandle, lights ? 2 : 1);
    if (doorsLocked >= 0) runScriptCommand(0x020A, "ii", vehHandle, doorsLocked ? 2 : 1);
    if (siren >= 0) {
        runScriptCommand(0x0397, "ii", vehHandle, siren ? 1 : 0); // SWITCH_CAR_SIREN
    } else if (alarm >= 0) {
        runScriptCommand(0x0397, "ii", vehHandle, alarm ? 1 : 0);
    }
    return true;
}

bool GTAIOSMappedEngine::setVehicleDamageStatus(int32_t vehHandle, uint32_t panels, uint32_t doors, uint8_t lights, uint8_t tires) const {
    if (!isWorldRunning() || !vehHandle) return false;
    if (panels == 0 && doors == 0 && lights == 0 && tires == 0) {
        runScriptCommand(0x0A30, "i", vehHandle); // FIX_CAR
        return true;
    }
    return setVehicleTireStatus(vehHandle, tires);
}

bool GTAIOSMappedEngine::setVehicleTireStatus(int32_t vehHandle, uint8_t tires) const {
    if (!isWorldRunning() || !vehHandle) return false;
    // SA-MP tire bits: bit0=RR(3), bit1=FR(1), bit2=RL(2), bit3=FL(0)
    static constexpr int kWheelMap[4] = { 3, 1, 2, 0 };
    for (int bit = 0; bit < 4; ++bit) {
        if ((tires & (1u << bit)) != 0) {
            runScriptCommand(0x04FE, "ii", vehHandle, kWheelMap[bit]); // BURST_CAR_TYRE
        }
    }
    return true;
}

bool GTAIOSMappedEngine::addVehicleComponent(int32_t vehHandle, int componentModelId) const {
    if (!isWorldRunning() || !vehHandle || componentModelId < 1000 || componentModelId > 1193) return false;
    prepareModel(componentModelId, 8);
    int32_t outComp = 0;
    runScriptCommand(0x06E7, "iiv", vehHandle, componentModelId, &outComp); // ADD_CAR_COMPONENT
    return true;
}

bool GTAIOSMappedEngine::removeVehicleComponent(int32_t vehHandle, int componentModelId) const {
    if (!isWorldRunning() || !vehHandle || componentModelId < 1000 || componentModelId > 1193) return false;
    runScriptCommand(0x06E8, "ii", vehHandle, componentModelId); // REMOVE_CAR_COMPONENT
    return true;
}

bool GTAIOSMappedEngine::setVehiclePaintjob(int32_t vehHandle, int paintjobId) const {
    if (!isWorldRunning() || !vehHandle) return false;
    runScriptCommand(0x06ED, "ii", vehHandle, paintjobId); // GIVE_VEHICLE_PAINTJOB
    return true;
}

bool GTAIOSMappedEngine::attachTrailerToCab(int32_t trailerHandle, int32_t cabHandle) const {
    if (!isWorldRunning() || !trailerHandle || !cabHandle) return false;
    runScriptCommand(0x0893, "ii", trailerHandle, cabHandle); // ATTACH_TRAILER_TO_CAB
    return true;
}

bool GTAIOSMappedEngine::detachTrailerFromCab(int32_t trailerHandle, int32_t cabHandle) const {
    if (!isWorldRunning() || !trailerHandle || !cabHandle) return false;
    runScriptCommand(0x07AC, "ii", trailerHandle, cabHandle); // DETACH_TRAILER_FROM_CAB
    return true;
}

bool GTAIOSMappedEngine::linkVehicleToInterior(int32_t vehHandle, int interiorId) const {
    if (!isWorldRunning() || !vehHandle) return false;
    runScriptCommand(0x0840, "ii", vehHandle, interiorId); // LINK_VEHICLE_TO_INTERIOR
    return true;
}

int GTAIOSMappedEngine::getLocalPlayerHealth() const {
    if (!isWorldRunning()) return 100;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return 100;
    int32_t hp = 100;
    runScriptCommand(0x0226, "iv", actor, &hp);
    return std::max(0, std::min(255, static_cast<int>(hp)));
}

int GTAIOSMappedEngine::getLocalPlayerArmour() const {
    if (!isWorldRunning()) return 0;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return 0;
    int32_t ar = 0;
    runScriptCommand(0x04DD, "iv", actor, &ar);
    return std::max(0, std::min(255, static_cast<int>(ar)));
}

int GTAIOSMappedEngine::getLocalPlayerWeapon() const {
    if (!isWorldRunning()) return 0;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return 0;
    int32_t weap = 0;
    runScriptCommand(0x0470, "iv", actor, &weap);
    return (weap >= 0 && weap <= 46) ? static_cast<int>(weap) : 0;
}

int GTAIOSMappedEngine::getLocalPlayerWeaponAmmo(int weaponId) const {
    if (!isWorldRunning() || weaponId <= 0 || weaponId > 46) return 0;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return 0;
    int32_t ammo = 0;
    runScriptCommand(0x041A, "iiv", actor, weaponId, &ammo); // GET_AMMO_IN_CHAR_WEAPON
    return ammo > 0 ? static_cast<int>(ammo) : 0;
}

bool GTAIOSMappedEngine::getLocalPlayerWeaponSlots(uint8_t weapons[13], uint16_t ammo[13]) const {
    if (!isWorldRunning() || !weapons || !ammo) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    for (int slot = 0; slot < 13; ++slot) {
        int32_t wType = 0, wAmmo = 0, wModel = 0;
        runScriptCommand(0x04B8, "iivvv", actor, slot + 1, &wType, &wAmmo, &wModel); // GET_CHAR_WEAPON_IN_SLOT
        weapons[slot] = (wType >= 0 && wType <= 46) ? static_cast<uint8_t>(wType) : 0;
        ammo[slot] = (wAmmo > 0) ? static_cast<uint16_t>(std::min<int32_t>(wAmmo, 65535)) : 0;
    }
    return true;
}

bool GTAIOSMappedEngine::getLocalPlayerCombatState(bool& aiming, bool& firing, bool& crouching) const {
    aiming = false;
    firing = false;
    crouching = false;
    if (!isWorldRunning()) return false;
    void* ped = findPlayerPed(-1);
    if (!ped) return false;
    // Verified in GTA:SA iOS v2.2.21 FindPlayerHeading (0x1001918A8: bInVehicle = ped+0x585 bit 0):
    // m_nPedFlags starts at +0x584: byte0 bit4 = bIsAimingGun, byte2 bit0 = bFiringWeapon.
    const uint8_t* p = bytes(ped);
    aiming = (p[0x584] & 0x10u) != 0;
    firing = (p[0x586] & 0x01u) != 0;
    // bFiringWeapon is only set by CTaskSimpleUseGun (firearms), NOT CTaskSimpleFight (melee).
    // Check CTaskManager::m_aSecondaryTasks[TASK_SECONDARY_ATTACK=0] at m_pIntelligence(+0x538)+0x30
    // so melee swings (fists, bat, katana, knife, etc.) also report firing=true in ID_PLAYER_SYNC.
    if (!firing) {
        void* intel = readPointer(ped, 0x538);
        void* secAttackTask = intel ? readPointer(intel, 0x30) : nullptr;
        if (secAttackTask && getLocalPlayerWeapon() <= 15) {
            firing = true;
        }
    }
    int32_t actor = getLocalPlayerActorHandle();
    if (actor) {
        crouching = (runScriptCommand(0x0597, "i", actor) != 0); // IS_CHAR_DUCKING
    }
    return true;
}

int GTAIOSMappedEngine::getLocalPlayerMoveState() const {
    if (!isWorldRunning()) return 1;
    void* ped = findPlayerPed(-1);
    if (!ped) return 1;
    // Verified in GTA:SA iOS v2.2.21: CPed::m_nMoveState = +0x550
    // (1=STILL, 2/3=TURN, 4=WALK, 6=RUN, 7=SPRINT).
    return static_cast<int>(*reinterpret_cast<const uint32_t*>(bytes(ped) + 0x550));
}

bool GTAIOSMappedEngine::playBulletImpactEffect(float ox, float oy, float oz,
                                                float hx, float hy, float hz,
                                                int weaponId, uint8_t hitType) const {
    (void)weaponId;
    if (!isWorldRunning()) return false;
    RealLifeEffectsIOS::shared().addBulletTracer(ox, oy, oz, hx, hy, hz, hitType);
    // Subtle one-off impact sound if close to local player
    GTAVec3 localPos{};
    if (findPlayerCoors(-1, localPos)) {
        const float dx = hx - localPos.x, dy = hy - localPos.y, dz = hz - localPos.z;
        if (dx * dx + dy * dy + dz * dz < 65.0f * 65.0f) {
            playSound(hitType == 1 ? 1130 : 1131, hx, hy, hz);
        }
    }
    return true;
}

bool GTAIOSMappedEngine::isLocalPlayerDead() const {
    if (!isWorldRunning()) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    return runScriptCommand(0x0118, "i", actor) != 0;
}

bool GTAIOSMappedEngine::isLocalPlayerInAnyVehicle() const {
    if (!isWorldRunning()) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    return runScriptCommand(0x00DF, "i", actor) != 0;
}

int32_t GTAIOSMappedEngine::getLocalPlayerVehicleHandle() const {
    if (!isWorldRunning()) return 0;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return 0;
    if (runScriptCommand(0x00DF, "i", actor) == 0) return 0;
    int32_t vehHandle = 0;
    runScriptCommand(0x03C0, "iv", actor, &vehHandle);
    return vehHandle;
}

bool GTAIOSMappedEngine::isLocalPlayerDriverOfVehicle(int32_t vehHandle) const {
    if (!isWorldRunning() || !vehHandle) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    int32_t driver = 0;
    runScriptCommand(0x046C, "iv", vehHandle, &driver);
    return driver != 0 && driver == actor;
}

int GTAIOSMappedEngine::getLocalPlayerVehicleSeat(int32_t vehHandle) const {
    if (!isWorldRunning() || !vehHandle) return 1;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return 1;
    if (isLocalPlayerDriverOfVehicle(vehHandle)) return 0;
    for (int seat = 0; seat < 7; ++seat) {
        int32_t pedHandle = 0;
        runScriptCommand(0x0432, "iiv", vehHandle, seat, &pedHandle);
        if (pedHandle != 0 && pedHandle == actor) {
            return seat + 1; // SA-MP passenger seats are 1-based (1=front-right, 2=rear-left, 3=rear-right)
        }
    }
    return 1;
}

bool GTAIOSMappedEngine::getVehicleSirenState(int32_t vehHandle) const {
    if (!isWorldRunning() || !vehHandle) return false;
    return runScriptCommand(0x0ABD, "i", vehHandle) != 0;
}

bool GTAIOSMappedEngine::setVehicleSirenState(int32_t vehHandle, bool on) const {
    if (!isWorldRunning() || !vehHandle) return false;
    runScriptCommand(0x0397, "ii", vehHandle, on ? 1 : 0);
    return true;
}

bool GTAIOSMappedEngine::setVehicleNumberPlateForNextCar(int modelId, const char* plate) const {
    if (!isWorldRunning() || modelId < 400 || modelId > 611 || !plate || !plate[0]) return false;
    runScriptCommand(0x0674, "is", modelId, plate);
    return true;
}

bool GTAIOSMappedEngine::setVehicleCollisionEnabled(int32_t vehHandle, bool enabled) const {
    if (!isWorldRunning() || !vehHandle) return false;
    runScriptCommand(0x099A, "ii", vehHandle, enabled ? 1 : 0);
    return true;
}

bool GTAIOSMappedEngine::taskEnterVehicleAsDriver(int32_t vehHandle) const {
    if (!isWorldRunning() || !vehHandle) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    runScriptCommand(0x05CB, "iii", actor, vehHandle, 5000);
    return true;
}

bool GTAIOSMappedEngine::taskEnterVehicleAsPassenger(int32_t vehHandle, int seat) const {
    if (!isWorldRunning() || !vehHandle) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    runScriptCommand(0x05CA, "iiii", actor, vehHandle, 5000, seat >= 0 ? seat : 0);
    return true;
}

bool GTAIOSMappedEngine::taskLeaveVehicle(int32_t vehHandle) const {
    if (!isWorldRunning() || !vehHandle) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    runScriptCommand(0x05CD, "ii", actor, vehHandle);
    return true;
}

static bool hasFreePtrNodeDoubleLinks(uintptr_t base, int minFree) {
    if (!base) return false;
    const void* pool = *reinterpret_cast<void* const*>(base + kPtrNodeDoubleLinkPoolPtrRVA);
    if (!pool) return false;
    const uint8_t* flags = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x08);
    const int32_t size = *reinterpret_cast<const int32_t*>(bytes(pool) + 0x10);
    if (!flags || size <= 0 || size > 200000) return false;
    int freeCount = 0;
    for (int32_t i = 0; i < size; ++i) {
        if ((flags[i] & 0x80u) != 0) {
            if (++freeCount >= minFree) return true;
        }
    }
    return false;
}

void* GTAIOSMappedEngine::createWorldObject(int modelId, const GTAVec3& position,
                                            float rxDeg, float ryDeg, float rzDeg) const {
    const auto st = validate();
    if (!st.objectCoreReady || !isWorldRunning() || modelId <= 0 || modelId >= 20000 ||
        !std::isfinite(rxDeg) || !std::isfinite(ryDeg) || !std::isfinite(rzDeg)) return nullptr;
    // Never let CWorld::Add overflow CPools::ms_pPtrNodeDoubleLinkPool (returns NULL -> SIGSEGV at gtasa+0x1607e0).
    if (!hasFreePtrNodeDoubleLinks(imageBase(), 128)) return nullptr;
    // Stream world object models asynchronously (avoid synchronous 0x038B LOAD_ALL_MODELS_NOW
    // on UIKit main thread which races with QuartzCore/CdStreamThread during bulk connect storms).
    if (!isModelLoaded(modelId)) {
        requestModel(modelId, 8);
        return nullptr;
    }
    if (!ensureValidColModel(imageBase(), modelId)) return nullptr;

    using NewFn = void* (*)(size_t);
    void* obj = reinterpret_cast<NewFn>(imageBase() + kObjectPoolNewRVA)(kObjectAllocationSize);
    if (!obj) return nullptr;

    using CtorFn = void* (*)(void*, int, bool);
    void* created = reinterpret_cast<CtorFn>(imageBase() + kObjectCtorRVA)(obj, modelId, true);
    if (!created) {
        using FreeFn = void (*)(void*);
        reinterpret_cast<FreeFn>(imageBase() + kObjectPoolDeleteRVA)(obj);
        return nullptr;
    }

    setEntityTransformEuler(obj, position, rxDeg, ryDeg, rzDeg, false);
    using PostFn = void (*)(void*);
    reinterpret_cast<PostFn>(imageBase() + kPostCreateWorldRVA)(obj);
    syncEntityRenderAndSectors(obj);
    return obj;
}

bool GTAIOSMappedEngine::destroyWorldObject(void* object) const {
    const auto st = validate();
    if (!st.objectCoreReady || !object) return false;
    const int32_t objHandle = getObjectHandle(object);
    if (objHandle <= 0) return false; // already freed in CPools::ms_pObjectPool
    if (isWorldRunning()) {
        // Use GTA:SA's native DELETE_OBJECT (0x0108) so CWorld::Remove(object) unlinks the
        // object from CWorld::ms_aSectors BEFORE freeing the CObject pool slot. Calling raw
        // CObject::~CObject without CWorld::Remove leaves a dangling pointer in ms_aSectors
        // that crashes CRenderer::ScanSectorList -> SetupEntityVisibility on the next frame
        // (e.g. immediately when a farm node object is destroyed after harvest animation).
        runScriptCommand(0x0108, "i", objHandle);
        if (getObjectHandle(object) == 0) {
            return true;
        }
    }
    const uintptr_t expectedVtable = imageBase() + kObjectVTableRVA;
    if (*reinterpret_cast<const uintptr_t*>(object) != expectedVtable) return false;
    using DeleteFn = void (*)(void*);
    reinterpret_cast<DeleteFn>(imageBase() + kObjectDeletingDtorRVA)(object);
    return true;
}

int32_t GTAIOSMappedEngine::getObjectHandle(void* object) const {
    if (!object) return 0;
    const uintptr_t base = imageBase();
    if (!base) return 0;
    const void* pool = *reinterpret_cast<void* const*>(base + kObjectPoolPtrRVA);
    if (!pool) return 0;
    const uint8_t* objs = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x00);
    const uint8_t* flags = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x08);
    const int32_t size = *reinterpret_cast<const int32_t*>(bytes(pool) + 0x10);
    if (!objs || !flags || size <= 0) return 0;
    const uintptr_t addr = reinterpret_cast<uintptr_t>(object);
    const uintptr_t oaddr = reinterpret_cast<uintptr_t>(objs);
    if (addr < oaddr) return 0;
    const uintptr_t diff = addr - oaddr;
    if (diff % kObjectPoolStride != 0) return 0;
    const int32_t idx = static_cast<int32_t>(diff / kObjectPoolStride);
    if (idx < 0 || idx >= size) return 0;
    if ((flags[idx] & 0x80u) != 0) return 0; // freed pool slot
    return (idx << 8) | static_cast<int32_t>(flags[idx]);
}

bool GTAIOSMappedEngine::attachObjectToPed(void* object, void* ped, float ox, float oy, float oz,
                                           float rx, float ry, float rz) const {
    if (!isWorldRunning() || !object || !ped) return false;
    const int32_t objHandle = getObjectHandle(object);
    const int32_t pedHandle = getPedHandle(ped);
    if (!objHandle || !pedHandle) return false;
    runScriptCommand(0x069B, "iiffffff", objHandle, pedHandle,
                     (double)ox, (double)oy, (double)oz, (double)rx, (double)ry, (double)rz);
    return true;
}

bool GTAIOSMappedEngine::attachObjectToVehicle(void* object, void* vehicle, float ox, float oy, float oz,
                                               float rx, float ry, float rz) const {
    if (!isWorldRunning() || !object || !vehicle) return false;
    const int32_t objHandle = getObjectHandle(object);
    const int32_t vehHandle = getVehicleHandle(vehicle);
    if (!objHandle || !vehHandle) return false;
    runScriptCommand(0x0681, "iiffffff", objHandle, vehHandle,
                     (double)ox, (double)oy, (double)oz, (double)rx, (double)ry, (double)rz);
    return true;
}

bool GTAIOSMappedEngine::attachObjectToObject(void* object, void* targetObject, float ox, float oy, float oz,
                                              float rx, float ry, float rz) const {
    if (!isWorldRunning() || !object || !targetObject || object == targetObject) return false;
    const int32_t objHandle = getObjectHandle(object);
    const int32_t targetHandle = getObjectHandle(targetObject);
    if (!objHandle || !targetHandle) return false;
    runScriptCommand(0x069A, "iiffffff", objHandle, targetHandle,
                     (double)ox, (double)oy, (double)oz, (double)rx, (double)ry, (double)rz);
    return true;
}

int GTAIOSMappedEngine::removeBuildingInSphere(int32_t modelId, float x, float y, float z, float radius) const {
    if (!isWorldRunning() || !std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z) ||
        !std::isfinite(radius) || radius <= 0.0f) return 0;
    const uintptr_t base = imageBase();
    if (!base) return 0;
    const float radiusSq = radius * radius;
    int removed = 0;

    auto scanPool = [&](uintptr_t poolPtrRVA, size_t stride) {
        const void* pool = *reinterpret_cast<void* const*>(base + poolPtrRVA);
        if (!pool) return;
        uint8_t* objs = *reinterpret_cast<uint8_t* const*>(bytes(pool) + 0x00);
        const uint8_t* flags = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x08);
        const int32_t size = *reinterpret_cast<const int32_t*>(bytes(pool) + 0x10);
        if (!objs || !flags || size <= 0 || size > 65536) return;
        for (int32_t i = 0; i < size; ++i) {
            if ((flags[i] & 0x80) != 0) continue; // free slot
            uint8_t* ent = objs + static_cast<size_t>(i) * stride;
            const uintptr_t vtable = *reinterpret_cast<const uintptr_t*>(ent);
            if (!vtable) continue;
            uint32_t& entFlags = *reinterpret_cast<uint32_t*>(ent + kEntityFlagsOffset);
            if ((entFlags & 0x80u) == 0) continue; // already hidden
            const int16_t entModel = *reinterpret_cast<const int16_t*>(ent + kEntityModelIndexOffset);
            if (modelId != -1 && static_cast<int32_t>(entModel) != modelId) continue;

            GTAVec3 pos{};
            if (!getEntityPosition(ent, pos)) continue;
            const float dx = pos.x - x;
            const float dy = pos.y - y;
            const float dz = pos.z - z;
            if (dx * dx + dy * dy + dz * dz > radiusSq) continue;

            // Match Android CBuildingRemoval::RemoveBuildingByPtr: move underground, disable collision & visibility.
            writeFloat(ent, kSimplePosZOffset, readFloat(ent, kSimplePosZOffset) - 2000.0f);
            if (void* mat = readPointer(ent, kMatrixPtrOffset)) {
                writeFloat(mat, kMatrixPosZOffset, readFloat(mat, kMatrixPosZOffset) - 2000.0f);
            }
            entFlags &= ~(0x01u | 0x80u); // clear m_bUsesCollision & m_bIsVisible
            ent[kEntityAreaCodeOffset] = 1;
            ++removed;
        }
    };

    scanPool(kBuildingPoolPtrRVA, kBuildingPoolStride);
    scanPool(kDummyPoolPtrRVA, kDummyPoolStride);
    return removed;
}

namespace {
struct alignas(8) GTAScriptThreadIOS {
    void* next;                    // +0x00
    void* prev;                    // +0x08
    char name[8];                  // +0x10
    uint8_t* baseIP;               // +0x18
    uint8_t* currentIP;            // +0x20
    uint8_t* pcStack[8];           // +0x28..+0x67
    uint16_t stackDepth;           // +0x68
    uint16_t pad6A;                // +0x6A
    int32_t localVars[42];         // +0x6C..+0x113
    uint8_t active;                // +0x114
    uint8_t condResult;            // +0x115
    uint8_t isMission;             // +0x116
    uint8_t isStreamed;            // +0x117
    uint8_t isMiniGame;            // +0x118
    uint8_t brainType;             // +0x119
    uint16_t pad11A;               // +0x11A
    uint32_t wakeTime;             // +0x11C
    uint16_t logicalOp;            // +0x120
    uint8_t notFlag;               // +0x122
    uint8_t deathArrestCheck;      // +0x123
    uint8_t wastedOrBusted;        // +0x124
    uint8_t pad125[3];             // +0x125
    int32_t sceneSkipOffset;       // +0x128
    uint8_t missionFlag;           // +0x12C
    uint8_t pad12D[3];             // +0x12D
};
static_assert(offsetof(GTAScriptThreadIOS, currentIP) == 0x20, "currentIP offset mismatch");
static_assert(offsetof(GTAScriptThreadIOS, localVars) == 0x6C, "localVars offset mismatch");
static_assert(offsetof(GTAScriptThreadIOS, condResult) == 0x115, "condResult offset mismatch");
static_assert(offsetof(GTAScriptThreadIOS, notFlag) == 0x122, "notFlag offset mismatch");
static_assert(sizeof(GTAScriptThreadIOS) == 0x130, "GTAScriptThreadIOS size mismatch");

using AddModelFn = void* (*)(int);
static AddModelFn gOrigAddPedModel = nullptr;
static AddModelFn gOrigAddVehicleModel = nullptr;
static AddModelFn gOrigAddAtomicModel = nullptr;
static AddModelFn gOrigAddTimeModel = nullptr;
static AddModelFn gOrigAddWeaponModel = nullptr;
static AddModelFn gOrigAddClumpModel = nullptr;
static uintptr_t  gLimitHookGtasaBase = 0;

static void* allocateHeapModelInfo(int modelId, size_t sizeBytes, uintptr_t vtableRva,
                                   bool zeroOff60, bool setTimeLink) {
    const uintptr_t base = gLimitHookGtasaBase;
    if (!base || modelId < 0 || modelId >= 20000) return nullptr;
    void* obj = std::calloc(1, sizeBytes);
    if (!obj) return nullptr;

    using CtorFn = void (*)(void*);
    reinterpret_cast<CtorFn>(base + kBaseModelInfoCtorRVA)(obj);
    const uintptr_t vtable = base + vtableRva;
    *reinterpret_cast<uintptr_t*>(obj) = vtable;
    if (zeroOff60) {
        *reinterpret_cast<uint64_t*>(reinterpret_cast<uint8_t*>(obj) + 0x60) = 0;
    }
    if (setTimeLink) {
        *reinterpret_cast<uint16_t*>(reinterpret_cast<uint8_t*>(obj) + 0x4A) = 0xFFFFu;
    }
    // Call virtual Init() at vtable + 0x38 (identical to CModelInfo::Add*Model).
    using InitFn = void (*)(void*);
    auto initFn = *reinterpret_cast<InitFn const*>(vtable + 0x38);
    if (initFn) initFn(obj);

    auto** table = reinterpret_cast<void**>(base + kModelInfoPtrsRVA);
    table[modelId] = obj;
    return obj;
}

static void* RLHookAddPedModel(int modelId) {
    const uintptr_t base = gLimitHookGtasaBase;
    if (base && gOrigAddPedModel) {
        const int32_t count = *reinterpret_cast<const int32_t*>(base + kPedStoreCountRVA);
        if (count < kPedStoreVanillaCap) {
            return gOrigAddPedModel(modelId);
        }
    }
    return allocateHeapModelInfo(modelId, 0x78, kPedModelInfoVTableRVA, true, false);
}

static void* RLHookAddVehicleModel(int modelId) {
    const uintptr_t base = gLimitHookGtasaBase;
    if (base && gOrigAddVehicleModel) {
        const int32_t count = *reinterpret_cast<const int32_t*>(base + kVehicleStoreCountRVA);
        if (count < kVehicleStoreVanillaCap) {
            return gOrigAddVehicleModel(modelId);
        }
    }
    if (!base || modelId < 0 || modelId >= 20000) return nullptr;
    void* obj = std::calloc(1, 0x6B0);
    if (!obj) return nullptr;
    using VehCtorFn = void (*)(void*);
    reinterpret_cast<VehCtorFn>(base + kVehicleModelInfoCtorRVA)(obj);
    const uintptr_t vtable = *reinterpret_cast<const uintptr_t*>(obj);
    using InitFn = void (*)(void*);
    if (vtable) {
        auto initFn = *reinterpret_cast<InitFn const*>(vtable + 0x38);
        if (initFn) initFn(obj);
    }
    auto** table = reinterpret_cast<void**>(base + kModelInfoPtrsRVA);
    table[modelId] = obj;
    return obj;
}

static void* RLHookAddAtomicModel(int modelId) {
    const uintptr_t base = gLimitHookGtasaBase;
    if (base && gOrigAddAtomicModel) {
        const int32_t count = *reinterpret_cast<const int32_t*>(base + kAtomicStoreCountRVA);
        if (count < kAtomicStoreVanillaCap) {
            return gOrigAddAtomicModel(modelId);
        }
    }
    return allocateHeapModelInfo(modelId, 0x48, kAtomicModelInfoVTableRVA, false, false);
}

static void* RLHookAddTimeModel(int modelId) {
    const uintptr_t base = gLimitHookGtasaBase;
    if (base && gOrigAddTimeModel) {
        const int32_t count = *reinterpret_cast<const int32_t*>(base + kTimeStoreCountRVA);
        if (count < kTimeStoreVanillaCap) {
            return gOrigAddTimeModel(modelId);
        }
    }
    return allocateHeapModelInfo(modelId, 0x50, kTimeModelInfoVTableRVA, false, true);
}

static void* RLHookAddWeaponModel(int modelId) {
    const uintptr_t base = gLimitHookGtasaBase;
    if (base && gOrigAddWeaponModel) {
        const int32_t count = *reinterpret_cast<const int32_t*>(base + kWeaponStoreCountRVA);
        if (count < kWeaponStoreVanillaCap) {
            return gOrigAddWeaponModel(modelId);
        }
    }
    return allocateHeapModelInfo(modelId, 0x58, kWeaponModelInfoVTableRVA, false, false);
}

static void* RLHookAddClumpModel(int modelId) {
    const uintptr_t base = gLimitHookGtasaBase;
    if (base && gOrigAddClumpModel) {
        const int32_t count = *reinterpret_cast<const int32_t*>(base + kClumpStoreCountRVA);
        if (count < kClumpStoreVanillaCap) {
            return gOrigAddClumpModel(modelId);
        }
    }
    return allocateHeapModelInfo(modelId, 0x50, kClumpModelInfoVTableRVA, false, false);
}

using DisplayScreenCtorFn = void* (*)(void*);
static DisplayScreenCtorFn gOrigDisplaySettingsScreenCtor = nullptr;

using TexDbLoadFn = void* (*)(const char*, bool, int);
static TexDbLoadFn gOrigTexDbLoad = nullptr;
static bool gCustomTexDbsLoaded = false;

using InitImageListFn = void (*)();
static InitImageListFn gOrigInitImageList = nullptr;

static bool isValidImgEntryMagicIOS(const char* name, const uint8_t* p, size_t n) {
    if (!name || !p || n < 12) return false;
    const size_t len = std::strlen(name);
    auto endsWithCI = [&](const char* ext) {
        const size_t el = std::strlen(ext);
        return len >= el && strcasecmp(name + len - el, ext) == 0;
    };
    if (endsWithCI(".dff")) {
        uint32_t id = 0;
        std::memcpy(&id, p, 4);
        return id == 0x10u; // rwID_CLUMP
    }
    if (endsWithCI(".txd")) {
        uint32_t id = 0;
        std::memcpy(&id, p, 4);
        return id == 0x16u; // rwID_TEXDICTIONARY
    }
    if (endsWithCI(".ifp")) {
        return std::memcmp(p, "ANP3", 4) == 0 || std::memcmp(p, "ANP2", 4) == 0 || std::memcmp(p, "ANPK", 4) == 0;
    }
    if (endsWithCI(".col")) {
        return std::memcmp(p, "COLL", 4) == 0 || std::memcmp(p, "COL2", 4) == 0 || std::memcmp(p, "COL3", 4) == 0;
    }
    return false;
}

// Port of Android Streaming.cpp NormalizeReallifeImgOnDisk():
// Repairs custom VER2 reallife.img archives whose sector payloads have leading padding bytes.
static void normalizeReallifeImgOnDiskIOS(NSString* fullPath) {
    if (!fullPath.length) return;
    FILE* f = std::fopen(fullPath.UTF8String, "rb");
    if (!f) return;
    std::fseek(f, 0, SEEK_END);
    const long fszLong = std::ftell(f);
    if (fszLong < 2048) { std::fclose(f); return; }
    const size_t fileSize = static_cast<size_t>(fszLong);
    std::fseek(f, 0, SEEK_SET);

    char hdr[4] = {};
    uint32_t count = 0;
    if (std::fread(hdr, 1, 4, f) != 4 || std::memcmp(hdr, "VER2", 4) != 0 ||
        std::fread(&count, 4, 1, f) != 1 || count == 0 || count > 65536) {
        std::fclose(f);
        return;
    }

    struct ImgDirEntry { uint32_t off; uint16_t sz1; uint16_t sz2; char name[24]; };
    std::vector<ImgDirEntry> entries(count);
    if (std::fread(entries.data(), sizeof(ImgDirEntry), count, f) != count) {
        std::fclose(f);
        return;
    }

    constexpr size_t kSector = 2048;
    constexpr size_t kMaxShift = 64;
    int aligned0 = 0;
    int checked = 0;
    int shiftHits[kMaxShift + 1] = {};
    uint32_t minOff = UINT32_MAX;

    for (uint32_t i = 0; i < count; ++i) {
        const uint32_t off = entries[i].off;
        const uint32_t sz = entries[i].sz1 ? entries[i].sz1 : entries[i].sz2;
        if (off == 0 || sz == 0) continue;
        if (off < minOff) minOff = off;

        const size_t byteOff = static_cast<size_t>(off) * kSector;
        if (byteOff + 16 > fileSize) continue;

        char nameBuf[25] = {};
        std::memcpy(nameBuf, entries[i].name, 24);
        nameBuf[24] = '\0';

        uint8_t probe[kMaxShift + 32] = {};
        const size_t toRead = std::min(sizeof(probe), fileSize - byteOff);
        if (std::fseek(f, static_cast<long>(byteOff), SEEK_SET) != 0) continue;
        if (std::fread(probe, 1, toRead, f) != toRead) continue;

        ++checked;
        if (isValidImgEntryMagicIOS(nameBuf, probe, toRead)) {
            ++aligned0;
        } else {
            for (size_t s = 1; s <= kMaxShift && s + 16 <= toRead; ++s) {
                if (isValidImgEntryMagicIOS(nameBuf, probe + s, toRead - s)) {
                    ++shiftHits[s];
                    break;
                }
            }
        }
    }

    if (aligned0 > 0 || checked == 0 || minOff == UINT32_MAX) {
        std::fclose(f);
        return;
    }

    size_t bestShift = 0;
    int bestHits = 0;
    for (size_t s = 1; s <= kMaxShift; ++s) {
        if (shiftHits[s] > bestHits) { bestHits = shiftHits[s]; bestShift = s; }
    }

    const size_t dataStart = static_cast<size_t>(minOff) * kSector;
    if (bestShift == 0 || bestHits < (checked >= 2 ? 2 : 1) || dataStart + bestShift >= fileSize) {
        std::fclose(f);
        return;
    }

    // Stream-copy in 64 KB chunks (never allocate full fileSize in RAM -> prevents iOS Jetsam OOM SIGKILL).
    NSString* tmpPath = [fullPath stringByAppendingString:@".fixtmp"];
    FILE* out = std::fopen(tmpPath.UTF8String, "wb");
    if (!out) { std::fclose(f); return; }

    uint8_t chunk[65536];
    bool writeOk = true;
    std::fseek(f, 0, SEEK_SET);
    size_t remainingHeader = dataStart;
    while (remainingHeader > 0 && writeOk) {
        const size_t n = std::min(sizeof(chunk), remainingHeader);
        if (std::fread(chunk, 1, n, f) != n || std::fwrite(chunk, 1, n, out) != n) {
            writeOk = false;
            break;
        }
        remainingHeader -= n;
    }

    size_t totalWritten = dataStart;
    if (writeOk && std::fseek(f, static_cast<long>(dataStart + bestShift), SEEK_SET) == 0) {
        size_t n = 0;
        while ((n = std::fread(chunk, 1, sizeof(chunk), f)) > 0) {
            if (std::fwrite(chunk, 1, n, out) != n) { writeOk = false; break; }
            totalWritten += n;
        }
    } else {
        writeOk = false;
    }
    std::fclose(f);

    if (writeOk) {
        const size_t pad = (kSector - (totalWritten % kSector)) % kSector;
        if (pad > 0) {
            std::memset(chunk, 0, pad);
            if (std::fwrite(chunk, 1, pad, out) != pad) writeOk = false;
        }
    }
    std::fflush(out);
    std::fclose(out);

    if (writeOk) {
        std::rename(tmpPath.UTF8String, fullPath.UTF8String);
        NSLog(@"[RealLifeIMG] Repaired shifted reallife.img on disk: -%zu bytes (%d/%d entries)",
              bestShift, bestHits, checked);
    } else {
        std::remove(tmpPath.UTF8String);
    }
}

static NSString* findInstalledGameFileCI(NSArray<NSString*>* relCandidates) {
    NSURL* root = [ZonaApplePathRedirect gameDataDirectory];
    if (!root) return nil;
    NSFileManager* fm = NSFileManager.defaultManager;
    for (NSString* rel in relCandidates) {
        NSURL* cur = root;
        BOOL ok = YES;
        for (NSString* comp in [rel componentsSeparatedByString:@"/"]) {
            if (!comp.length) continue;
            NSURL* exact = [cur URLByAppendingPathComponent:comp];
            if ([fm fileExistsAtPath:exact.path]) {
                cur = exact;
                continue;
            }
            NSArray<NSString*>* kids = [fm contentsOfDirectoryAtPath:cur.path error:nil];
            NSString* match = nil;
            for (NSString* kid in kids) {
                if ([kid caseInsensitiveCompare:comp] == NSOrderedSame) { match = kid; break; }
            }
            if (!match) { ok = NO; break; }
            cur = [cur URLByAppendingPathComponent:match];
        }
        if (ok && [fm fileExistsAtPath:cur.path]) return cur.path;
    }
    return nil;
}

// Verified in GTA:SA iOS v2.2.21 CFileLoader::LoadLevel (0x147DD4..0x147DF0):
// Rockstar hardcoded LoadLevel to IGNORE all IMG lines in gta.dat except DATA\SCRIPT\SCRIPT.IMG!
// Hook CStreaming::InitImageList (0x303F50): run stock InitImageList first so GTA3.IMG stays
// safely at slot 0 and GTA_INT.IMG at slot 1, then mount REALLIFE.IMG and SAMP.IMG.
static void RLHookInitImageList() {
    if (gOrigInitImageList) {
        gOrigInitImageList();
    }
    const uintptr_t base = gLimitHookGtasaBase;
    if (!base) return;

    using AddImageFn = int (*)(const char*, bool);
    auto addImage = reinterpret_cast<AddImageFn>(base + kStreamingAddImageToListRVA);

    @autoreleasepool {
        NSString* rlImgPath = findInstalledGameFileCI(@[
            @"texdb/reallife.img",
            @"texdb/reallife/reallife.img",
            @"SAMP/reallife.img",
            @"reallife.img"
        ]);
        if (rlImgPath.length) {
            normalizeReallifeImgOnDiskIOS(rlImgPath);
            int slot = addImage("TEXDB\\REALLIFE.IMG", true);
            NSLog(@"[RealLifeIMG] Mounted TEXDB\\REALLIFE.IMG at slot=%d (%@)", slot, rlImgPath);
        }

        // NOTE: Match Android Streaming.cpp (#if VER_SAMP): mount REALLIFE.IMG alongside stock
        // GTA3.IMG + GTA_INT.IMG, and do NOT mount SAMP.IMG / SAMPCOL.IMG (which overflow vanilla
        // pools on iOS). Custom objects without a .col safely use ensureValidColModel().
    }
}

// CFileLoader::LoadObjectTypes hook - matches Android hooks.cpp CFileLoader__LoadObjectTypes_hook
// Intercepts IDE file loading to ensure reallife.ide models are properly registered.
using CFileLoader_LoadObjectTypesFn = void (*)(const char* filename);
static CFileLoader_LoadObjectTypesFn gOrigCFileLoader_LoadObjectTypes = nullptr;

// CFileLoader::LoadCollisionFileFirstTime hook - matches Android hooks.cpp TryLoadReallifeCol()
// Loads reallife.col collision data manually since COLFILE line is stripped from gta.dat on iOS.
using CFileLoader_LoadCollisionFileFirstTimeFn = void (*)(void* data, uint32_t size, uint8_t colId);
static CFileLoader_LoadCollisionFileFirstTimeFn gOrigLoadCollisionFileFirstTime = nullptr;
static bool s_bReallifeColLoaded = false;

// Forward declaration
static void TryLoadReallifeCol(const uintptr_t base);

// Static trampoline hook for LoadCollisionFileFirstTime
static void RLHookLoadCollisionFileFirstTime(void* data, uint32_t size, uint8_t colId) {
    if (gOrigLoadCollisionFileFirstTime) {
        gOrigLoadCollisionFileFirstTime(data, size, colId);
    }
    // Trigger reallife.col loading - call from the safer LoadObjectTypes path instead
    // (TryLoadReallifeCol called from RLHookCFileLoader_LoadObjectTypes after reallife.ide loads)
}

static void TryLoadReallifeCol(const uintptr_t base) {
    if (s_bReallifeColLoaded || !base) return;

    // Use C API to find reallife.col - search known paths
    // Use the game data directory that ZonaApplePathRedirect sets up
    // But use C string ops, not ObjC (avoids runtime crashes before main thread init)
    const char* candidates[] = { "reallife.col", "SAMP/reallife.col", "SAMP/REALLIFE.COL" };
    char fullPath[512];

    // Get game data directory path - use the cached redirect path if available,
    // otherwise search common locations
    // Since we can't safely call ObjC from hooks, search relative to expected locations
    // The gamedata directory is at: <documents>/gamedata/
    // We'll search multiple locations

    for (const char* relPath : candidates) {
        // Try multiple base paths where gamedata might be
        const char* basePaths[] = {
            // iOS standard: /private/var/mobile/Containers/Bundle/Application/<UUID>/<App>.app/../Documents/gamedata/
            // Or via ZonaApple redirect: Documents/gamedata/
            "",
            "Documents/gamedata/",
            "var/mobile/Containers/Bundle/Application/",
            "/private/var/mobile/Containers/Bundle/Application/"
        };

        for (const char* basePath : basePaths) {
            if (basePath && basePath[0] == '\0') {
                // Try relative - the file might be at Documents/gamedata/reallife.col
                snprintf(fullPath, sizeof(fullPath), "Documents/gamedata/%s", relPath);
            } else {
                snprintf(fullPath, sizeof(fullPath), "%sDocuments/gamedata/%s", basePath, relPath);
            }

            FILE* f = std::fopen(fullPath, "rb");
            if (!f) continue;
            std::fseek(f, 0, SEEK_END);
            const long fszLong = std::ftell(f);
            if (fszLong < 32 || fszLong > 64 * 1024 * 1024) {
                std::fclose(f);
                continue;
            }
            const size_t fileSize = static_cast<size_t>(fszLong);
            std::fseek(f, 0, SEEK_SET);

            std::vector<uint8_t> buf(fileSize);
            size_t nread = std::fread(buf.data(), 1, fileSize, f);
            std::fclose(f);
            if (nread != fileSize) continue;

            // Validate COL1/COL2/COL3 chunks
            size_t pos = 0;
            int validChunks = 0;
            while (pos + 8 <= buf.size()) {
                uint32_t fourcc = 0, chunkSize = 0;
                std::memcpy(&fourcc, buf.data() + pos, 4);
                std::memcpy(&chunkSize, buf.data() + pos + 4, 4);
                bool okMagic = (fourcc == 0x4C4C4F43u || fourcc == 0x324C4F43u || fourcc == 0x334C4F43u); // COLL / COL2 / COL3
                if (!okMagic || chunkSize < 24 || pos + 8 + static_cast<size_t>(chunkSize) > buf.size()) {
                    break;
                }
                pos += 8 + static_cast<size_t>(chunkSize);
                ++validChunks;
            }

            if (validChunks == 0) {
                continue;
            }

            s_bReallifeColLoaded = true;

            if (gOrigLoadCollisionFileFirstTime) {
                gOrigLoadCollisionFileFirstTime(buf.data(), static_cast<uint32_t>(pos), 0);
            }
            // Found and loaded reallife.col
            return;
        }
    }
}

static void RLHookCFileLoader_LoadObjectTypes(const char* filename) {
    // Call original first to load the IDE
    if (gOrigCFileLoader_LoadObjectTypes) {
        gOrigCFileLoader_LoadObjectTypes(filename);
    }

    // Android parity: after loading reallife.ide, ensure custom models are registered
    // The IDE is injected into gta.dat by ZonaApplePathRedirect, so this hook fires when
    // CFileLoader::LoadLevel parses "IDE SAMP\\REALLIFE.IDE"
    if (filename && strcasestr(filename, "reallife.ide")) {
        // On Android, TryLoadReallifeIde() calls CFileLoader__LoadObjectTypes again
        // and TryLoadReallifeCol(). On iOS, the IDE is already loaded via gta.dat.
        // Models should be registered by the original call above.
        // If needed, additional post-processing can be added here.
        NSLog(@"[CFileLoader] LoadObjectTypes: loaded reallife.ide");

        // Also load reallife.col collision data (Android parity)
        TryLoadReallifeCol(gLimitHookGtasaBase);
    }
}

using PedRenderFn = void (*)(void*);
static PedRenderFn gOrigPedRender = nullptr;

static void RLHookPedRender(void* ped) {
    PedClothesIOS::shared().onPedRenderPre(ped);
    WeaponSkinIOS::shared().onPedRenderPre(ped);
    if (gOrigPedRender) gOrigPedRender(ped);
    WeaponSkinIOS::shared().onPedRenderPost(ped);
    PedClothesIOS::shared().onPedRenderPost(ped);
}

using RenderSceneFn = void (*)(int);
static RenderSceneFn gOrigRenderScene = nullptr;
static std::atomic<GTAIOSMappedEngine::PreRenderCallback> gPreRenderCallback{nullptr};
static std::atomic<GTAIOSMappedEngine::PostRenderCallback> gPostRenderCallback{nullptr};

static void RLHookRenderScene(int flag) {
    if (auto cb = gPreRenderCallback.load(std::memory_order_acquire)) {
        cb();
    }
    if (gOrigRenderScene) gOrigRenderScene(flag);
    if (flag != 0) {
        RealLifeEffectsIOS::shared().renderZoneDomes3D();
        // Drain queued entity/world mutations AFTER RenderScene finishes drawing
        // CRenderer::ms_aVisibleEntityPtrs[]. CRenderer::ConstructRenderList() runs
        // before RenderScene() in Idle(), so deleting entities before gOrigRenderScene()
        // leaves destroyed CPlaceable vtable (0x49BD50) pointers in ms_aVisibleEntityPtrs[]
        // that crash CRenderer::RenderOneNonRoad -> vtable[0xA0].
        if (auto postCb = gPostRenderCallback.load(std::memory_order_acquire)) {
            postCb();
        }
    }
}

using ComputeDamageResponseFn = void (*)(void*, void*, void*, uint32_t);
static ComputeDamageResponseFn gOrigComputeDamageResponse = nullptr;

using ComputeDamageAnimFn = void (*)(void*, void*, uint32_t);
static ComputeDamageAnimFn gOrigComputeDamageAnim = nullptr;

static std::atomic<GTAIOSMappedEngine::PedDamageCallback> gPedDamageCallback{nullptr};

// Verified in GTA:SA iOS v2.2.21 CPedDamageResponseCalculator::ctor (0x1001A71EC):
//   +0x00 CEntity* m_pDamager
//   +0x08 float    m_fDamageFactor
//   +0x0C int32_t  m_pedPieceType
//   +0x10 int32_t  m_weaponType
// Matches Android hooks.cpp CPedDamageResponseCalculator__ComputeDamageResponse_hook:
//   - Remote peds NEVER lose local GTA HP or collapse/die in singleplayer; exact melee + firearm
//     GiveDamage is forwarded to SA-MP instead.
//   - Local player damage is forwarded as TakeDamage and still updates local GTA vitals.
static void RLHookComputeDamageResponse(void* calcPtr, void* victimPed, void* damageResponse, uint32_t bSpeak) {
    if (!calcPtr || !victimPed || !damageResponse) return;

    const auto* calcBytes = reinterpret_cast<const uint8_t*>(calcPtr);
    void* damager = nullptr;
    float damageFactor = 0.0f;
    int32_t bodyPart = 3;
    int32_t weaponType = 0;
    std::memcpy(&damager, calcBytes + 0x00, sizeof(damager));
    std::memcpy(&damageFactor, calcBytes + 0x08, sizeof(damageFactor));
    std::memcpy(&bodyPart, calcBytes + 0x0C, sizeof(bodyPart));
    std::memcpy(&weaponType, calcBytes + 0x10, sizeof(weaponType));

    void* localPed = GTAIOSMappedEngine::shared().findPlayerPed(-1);
    const bool victimIsLocal = (localPed != nullptr && victimPed == localPed);

    auto cb = gPedDamageCallback.load(std::memory_order_acquire);
    if (!victimIsLocal) {
        if (cb && localPed != nullptr && damager == localPed) {
            cb(victimPed, damager, damageFactor, weaponType, bodyPart, false);
        }
        // Suppress singleplayer HP loss / collapse / death on remote SA-MP peds completely.
        auto* resp = reinterpret_cast<uint8_t*>(damageResponse);
        const float zero = 0.0f;
        std::memcpy(resp + 0x00, &zero, sizeof(zero)); // m_fDamageHealth
        std::memcpy(resp + 0x04, &zero, sizeof(zero)); // m_fDamageArmour
        resp[0x08] = 0; // m_bHealthZero
        resp[0x09] = 0; // m_bForceDeath
        resp[0x0A] = 1; // m_bDamageCalculated
        resp[0x0B] = 0; // m_bCheckIfAffectsPed
        return;
    }

    if (cb) {
        cb(victimPed, damager, damageFactor, weaponType, bodyPart, true);
    }
    if (gOrigComputeDamageResponse) {
        gOrigComputeDamageResponse(calcPtr, victimPed, damageResponse, bSpeak);
    }
}

// Verified in GTA:SA iOS v2.2.21 CEventDamage::ComputeDamageAnim (0x1001A8F54):
//   eventDamage + 0x24 = int32_t m_weaponType.
// Prevents singleplayer collapse / stagger / ragdoll animations when shot or hit in SA-MP.
static void RLHookComputeDamageAnim(void* eventDamage, void* victimPed, uint32_t bMakePedMove) {
    if (!eventDamage || !victimPed) return;
    void* localPed = GTAIOSMappedEngine::shared().findPlayerPed(-1);
    if (localPed != nullptr && victimPed != localPed) {
        // Remote SA-MP peds are driven solely by ID_PLAYER_SYNC animations.
        return;
    }
    const int32_t weaponType = *reinterpret_cast<const int32_t*>(
        reinterpret_cast<const uint8_t*>(eventDamage) + 0x24);
    if (weaponType >= 0 && weaponType <= 38) {
        // Never trigger singleplayer shot/melee collapse animations on local player in SA-MP.
        return;
    }
    if (gOrigComputeDamageAnim) {
        gOrigComputeDamageAnim(eventDamage, victimPed, bMakePedMove);
    }
}

static void* RLHookTexDbLoad(const char* name, bool fullLoad, int format) {
    void* res = gOrigTexDbLoad ? gOrigTexDbLoad(name, fullLoad, format) : nullptr;
    if (!gCustomTexDbsLoaded && name && strcasecmp(name, "gta3") == 0) {
        gCustomTexDbsLoaded = true;
        auto& eng = GTAIOSMappedEngine::shared();
        eng.loadCustomTextureDatabase("reallife");
        eng.loadCustomTextureDatabase("samp");
    }
    return res;
}

static void* RLHookDisplaySettingsScreenCtor(void* screen) {
    void* result = gOrigDisplaySettingsScreenCtor ? gOrigDisplaySettingsScreenCtor(screen) : screen;
    const uintptr_t base = gLimitHookGtasaBase;
    if (!result || !base) return result;

    using OpNewFn = void* (*)(size_t);
    using AddMenuItemFn = void (*)(void*, void*);
    auto opNew = reinterpret_cast<OpNewFn>(base + kOperatorNewRVA);
    auto addItem = reinterpret_cast<AddMenuItemFn>(base + kMobileMenuAddItemRVA);
    const uintptr_t itemVtable = base + kSettingMenuItemVTableRVA;

    // Unhide the graphics settings Rockstar kept in MobileSettings::ms_MobileSettings
    // but hid from the iOS Display menu:
    //   0 = Visual Effects (MOB_VS), 1 = Resolution (MOB_RES), 2 = Draw Distance (MOB_DD),
    //   5 = Shadows (MOB_SH), 7 = Car Reflections (CAR_REF), 30 = Frame Limiter (FEM_FRM).
    static constexpr int32_t kExtraDisplaySettings[] = { 0, 1, 2, 5, 7, 30 };
    for (int32_t settingId : kExtraDisplaySettings) {
        const char* label = *reinterpret_cast<const char* const*>(
            base + kMobileSettingsRVA + static_cast<uintptr_t>(settingId) * 0x28u);
        if (!label) continue;
        void* item = opNew(0x28);
        if (!item) continue;
        std::memset(item, 0, 0x28);
        *reinterpret_cast<uintptr_t*>(reinterpret_cast<uint8_t*>(item) + 0x00) = itemVtable;
        *reinterpret_cast<const char**>(reinterpret_cast<uint8_t*>(item) + 0x08) = label;
        *reinterpret_cast<int32_t*>(reinterpret_cast<uint8_t*>(item) + 0x10) = settingId;
        addItem(result, item);
    }
    return result;
}
} // namespace

bool GTAIOSMappedEngine::installModelLimitAdjusterHooks() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    gLimitHookGtasaBase = base;
    auto& hooks = GTAIOSStaticHooks::shared();
    bool pedOk = hooks.install("CModelInfo::AddPedModel",
                               reinterpret_cast<void*>(&RLHookAddPedModel),
                               reinterpret_cast<void**>(&gOrigAddPedModel));
    hooks.install("CModelInfo::AddVehicleModel",
                  reinterpret_cast<void*>(&RLHookAddVehicleModel),
                  reinterpret_cast<void**>(&gOrigAddVehicleModel));
    hooks.install("CModelInfo::AddAtomicModel",
                  reinterpret_cast<void*>(&RLHookAddAtomicModel),
                  reinterpret_cast<void**>(&gOrigAddAtomicModel));
    hooks.install("CModelInfo::AddTimeModel",
                  reinterpret_cast<void*>(&RLHookAddTimeModel),
                  reinterpret_cast<void**>(&gOrigAddTimeModel));
    hooks.install("CModelInfo::AddWeaponModel",
                  reinterpret_cast<void*>(&RLHookAddWeaponModel),
                  reinterpret_cast<void**>(&gOrigAddWeaponModel));
    hooks.install("CModelInfo::AddClumpModel",
                  reinterpret_cast<void*>(&RLHookAddClumpModel),
                  reinterpret_cast<void**>(&gOrigAddClumpModel));
    hooks.install("DisplaySettingsScreen::ctor",
                  reinterpret_cast<void*>(&RLHookDisplaySettingsScreenCtor),
                  reinterpret_cast<void**>(&gOrigDisplaySettingsScreenCtor));
    hooks.install("TextureDatabaseRuntime::Load",
                  reinterpret_cast<void*>(&RLHookTexDbLoad),
                  reinterpret_cast<void**>(&gOrigTexDbLoad));
    hooks.install("CFileLoader::LoadObjectTypes",
                  reinterpret_cast<void*>(&RLHookCFileLoader_LoadObjectTypes),
                  reinterpret_cast<void**>(&gOrigCFileLoader_LoadObjectTypes));
    hooks.install("CFileLoader::LoadCollisionFileFirstTime",
                  reinterpret_cast<void*>(&RLHookLoadCollisionFileFirstTime),
                  reinterpret_cast<void**>(&gOrigLoadCollisionFileFirstTime));
    hooks.install("CStreaming::InitImageList",
                  reinterpret_cast<void*>(&RLHookInitImageList),
                  reinterpret_cast<void**>(&gOrigInitImageList));
    hooks.install("CPed::Render",
                  reinterpret_cast<void*>(&RLHookPedRender),
                  reinterpret_cast<void**>(&gOrigPedRender));
    hooks.install("RenderScene",
                  reinterpret_cast<void*>(&RLHookRenderScene),
                  reinterpret_cast<void**>(&gOrigRenderScene));
    hooks.install("CPedDamageResponseCalculator::ComputeDamageResponse",
                  reinterpret_cast<void*>(&RLHookComputeDamageResponse),
                  reinterpret_cast<void**>(&gOrigComputeDamageResponse));
    hooks.install("CEventDamage::ComputeDamageAnim",
                  reinterpret_cast<void*>(&RLHookComputeDamageAnim),
                  reinterpret_cast<void**>(&gOrigComputeDamageAnim));
    return pedOk;
}

void GTAIOSMappedEngine::setPedDamageCallback(PedDamageCallback cb) const {
    gPedDamageCallback.store(cb, std::memory_order_release);
}

void GTAIOSMappedEngine::setPreRenderCallback(PreRenderCallback cb) const {
    gPreRenderCallback.store(cb, std::memory_order_release);
}

void GTAIOSMappedEngine::setPostRenderCallback(PostRenderCallback cb) const {
    gPostRenderCallback.store(cb, std::memory_order_release);
}

void GTAIOSMappedEngine::applyGraphicsQualityPreset(const char* presetName) const {
    const uintptr_t base = imageBase();
    if (!base) return;

    // Verified in GTA:SA iOS v2.2.21 (0x4E3A90 -> runtime 0x00790F28, stride 0x28):
    //   +0x00 int32_t value, +0x04 minVal, +0x08 maxVal, +0x0C isSlider
    //   +0x10 const char* name (kMobileSettingsRVA + id * 0x28)
    //   +0x18 const char** optionNames
    //   +0x20 void (*onChanged)(int)
    // Setting IDs:
    //   0 = MOB_VS (Visual Effects 0..3)
    //   1 = MOB_RES (Resolution 0..100, Rockstar default 65!)
    //   2 = MOB_DD (Draw Distance 0..100, Rockstar default 70)
    //   5 = MOB_SH (Shadows 0..2: 0=Off, 1=Classic, 2=Advanced)
    //   7 = CAR_REF (Car Reflections 0..3: 0=Off, 1=Low, 2=Med, 3=High)
    //  30 = FEM_FRM (Frame Limiter 0..1: 0=Off)
    int32_t visualFx = 2;
    int32_t resolution = 92;
    int32_t drawDist = 76;
    int32_t shadows = 1;
    int32_t carRef = 2;

    if (presetName) {
        if (strcasecmp(presetName, "Low") == 0) {
            visualFx = 0; resolution = 72; drawDist = 52; shadows = 0; carRef = 0;
        } else if (strcasecmp(presetName, "Medium") == 0 || strcasecmp(presetName, "Med") == 0) {
            visualFx = 1; resolution = 82; drawDist = 66; shadows = 1; carRef = 1;
        } else if (strcasecmp(presetName, "Ultra") == 0) {
            visualFx = 3; resolution = 100; drawDist = 90; shadows = 2; carRef = 3;
        }
    }

    auto setMobileSetting = [base](int32_t id, int32_t desired) {
        const uintptr_t entryAddr = base + (kMobileSettingsRVA - 0x10u) + static_cast<uintptr_t>(id) * 0x28u;
        const char* namePtr = *reinterpret_cast<const char* const*>(entryAddr + 0x10u);
        if (!namePtr) return;
        const int32_t minVal = *reinterpret_cast<const int32_t*>(entryAddr + 0x04u);
        const int32_t maxVal = *reinterpret_cast<const int32_t*>(entryAddr + 0x08u);
        if (maxVal < minVal) return;
        const int32_t clamped = std::max(minVal, std::min(maxVal, desired));
        // Write value directly; never invoke runtime onChanged() from UIKit main thread
        // (off-thread OpenGL/RenderWare calls can deadlock or crash).
        *reinterpret_cast<int32_t*>(entryAddr + 0x00u) = clamped;
    };

    setMobileSetting(0, visualFx);
    setMobileSetting(1, resolution);
    setMobileSetting(2, drawDist);
    setMobileSetting(5, shadows);
    setMobileSetting(7, carRef);
    setMobileSetting(30, 0); // Keep Rockstar's 30fps Frame Limiter OFF so DisplayLink paces FPS
}

uint32_t GTAIOSMappedEngine::gameState() const {
    const uintptr_t base = imageBase();
    if (!base) return 0;
    return *reinterpret_cast<const uint32_t*>(base + kGameStateRVA);
}

bool GTAIOSMappedEngine::isWorldRunning() const {
    return gameState() == 10 && findPlayerPed(-1) != nullptr;
}

bool GTAIOSMappedEngine::unblockRockstarBootFlags() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    bool called = false;
    if (*reinterpret_cast<const uint32_t*>(base + kRockstarLegalDoneFnRVA) == 0xb00011e8u) {
        reinterpret_cast<void (*)()>(base + kRockstarLegalDoneFnRVA)();
        called = true;
    }
    if (*reinterpret_cast<const uint32_t*>(base + kRockstarInitialDoneFnRVA) == 0xb00011e8u) {
        reinterpret_cast<void (*)()>(base + kRockstarInitialDoneFnRVA)();
        called = true;
    }
    return called;
}

bool GTAIOSMappedEngine::triggerSkipMainMenuToWorld() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    const uint32_t state = gameState();
    if (state == 3 || state == 5) {
        unblockRockstarBootFlags();
        return false;
    }
    if (state == 8) {
        // Clear gMobileMenu.m_bWantToLoad (+0x6D) so GTA:SA never invokes
        // CGenericGameStorage::GenericLoad() on top of SAMP/main.scm (which
        // corrupts CWorld::Players[0].m_pPed and crashes in
        // CColStore::LoadCollision -> FindPlayerVehicle).
        // Set gMobileMenu.m_bWantToRestart (+0x6C) = 1 so DoGameState takes the
        // clean New Game path into Case 9 (CGame::Initialise) -> Case 10 (InGame).
        *reinterpret_cast<uint8_t*>(base + kMobileMenuLoadGameFlagRVA) = 0;
        *reinterpret_cast<uint8_t*>(base + kMobileMenuRestartFlagRVA) = 1;
        return true;
    }
    return state == 10;
}

bool GTAIOSMappedEngine::dismissMobileMenuScreens() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    uint8_t* menu = reinterpret_cast<uint8_t*>(base + kMobileMenuRVA);
    uint32_t count = *reinterpret_cast<uint32_t*>(menu + 0x24);
    void* pending = *reinterpret_cast<void**>(menu + 0x30);
    if (count == 0 && pending == nullptr) {
        menu[0x74] = 0; // ensure pause/active flag is cleared even if stack is empty
        return false;
    }

    // Exact native screen-stack teardown from gtasa 0x1001db91c..0x1001db974:
    // unloads menu textures, clears pending screen, and pops/deletes all menu screens
    // (removing "Start Game" / "TAP MAP TO VIEW" so the live 3D world renders unpaused).
    using UnloadFn = void (*)(void*);
    reinterpret_cast<UnloadFn>(base + kMobileMenuUnloadFnRVA)(menu);
    menu[0x8D] = 0;
    *reinterpret_cast<void**>(menu + 0x30) = nullptr;

    while (true) {
        uint32_t cur = *reinterpret_cast<uint32_t*>(menu + 0x24);
        if (cur == 0) break;
        void** stack = *reinterpret_cast<void***>(menu + 0x28);
        cur -= 1;
        *reinterpret_cast<uint32_t*>(menu + 0x24) = cur;
        if (!stack) break;
        void* screen = stack[cur];
        if (screen) {
            auto* vtable = *reinterpret_cast<void* const* const*>(screen);
            if (vtable && vtable[1]) {
                using DtorFn = void (*)(void*);
                reinterpret_cast<DtorFn>(vtable[1])(screen);
            }
        }
    }
    menu[0x6D] = 0; // m_bWantToLoad (never load SP savegame on top of SAMP/main.scm)
    menu[0x74] = 0; // m_bActive / pause flag (0x790E5C)
    return true;
}

bool GTAIOSMappedEngine::resumeTouchControls() const {
    const uintptr_t base = imageBase();
    if (!base || !isWorldRunning()) return false;
    reinterpret_cast<void (*)()>(base + kMobileMenuResumeGameFnRVA)();
    uint8_t* menu = reinterpret_cast<uint8_t*>(base + kMobileMenuRVA);
    menu[0x74] = 0;
    return true;
}

bool GTAIOSMappedEngine::isMobileMenuOpen() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    const uint8_t* menu = reinterpret_cast<const uint8_t*>(base + kMobileMenuRVA);
    const uint32_t count = *reinterpret_cast<const uint32_t*>(menu + 0x24);
    const void* pending = *reinterpret_cast<void* const*>(menu + 0x30);
    return count > 0 || pending != nullptr || menu[0x74] != 0;
}

bool GTAIOSMappedEngine::isAdjustableHudOpen() const {
    const uintptr_t base = imageBase();
    if (!base || !isWorldRunning()) return false;
    // Verified in GTA:SA iOS v2.2.21 ControlsScreen::DoAdjustableHUD (0x1001C0F8C):
    // Global CAdjustableHUD* pointer lives at RVA 0x0078F050 (non-null while Touch Controls Editor is open).
    return (*reinterpret_cast<void* const*>(base + 0x0078F050)) != nullptr;
}

int GTAIOSMappedEngine::runScriptCommand(uint16_t opcode, const char* fmt, ...) const {
    const auto st = validate();
    if (!st.scriptCoreReady || !isWorldRunning()) return 0;
    const uint16_t masked = static_cast<uint16_t>(opcode & 0x7FFFu);
    if (masked > 0x0A8Bu) return 0;

    uint8_t scriptBuf[256] = {};
    std::memcpy(scriptBuf, &opcode, 2);
    size_t pos = 2;

    GTAScriptThreadIOS gst{};
    std::memcpy(gst.name, "sampios", 8);
    gst.baseIP = scriptBuf;
    gst.currentIP = scriptBuf + 2;
    gst.active = 1;
    gst.notFlag = (opcode & 0x8000u) ? 1 : 0;

    int32_t* outVars[18] = {};
    uint16_t varCount = 0;

    va_list ap;
    va_start(ap, fmt);
    for (const char* p = fmt ? fmt : ""; *p; ++p) {
        if (*p == 'i') {
            int32_t v = va_arg(ap, int32_t);
            if (pos + 5 > sizeof(scriptBuf)) { va_end(ap); return 0; }
            scriptBuf[pos++] = 0x01;
            std::memcpy(scriptBuf + pos, &v, 4);
            pos += 4;
        } else if (*p == 'f') {
            float v = static_cast<float>(va_arg(ap, double));
            if (pos + 5 > sizeof(scriptBuf)) { va_end(ap); return 0; }
            scriptBuf[pos++] = 0x06;
            std::memcpy(scriptBuf + pos, &v, 4);
            pos += 4;
        } else if (*p == 'v') {
            int32_t* v = va_arg(ap, int32_t*);
            if (!v || varCount >= 18 || pos + 3 > sizeof(scriptBuf)) { va_end(ap); return 0; }
            scriptBuf[pos++] = 0x03;
            outVars[varCount] = v;
            gst.localVars[varCount] = *v;
            std::memcpy(scriptBuf + pos, &varCount, 2);
            pos += 2;
            varCount++;
        } else if (*p == 's') {
            const char* s = va_arg(ap, const char*);
            if (!s) s = "";
            size_t slen = std::strlen(s);
            if (slen > 120) slen = 120;
            if (pos + 2 + slen > sizeof(scriptBuf)) { va_end(ap); return 0; }
            scriptBuf[pos++] = 0x0E;
            scriptBuf[pos++] = static_cast<uint8_t>(slen);
            if (slen > 0) std::memcpy(scriptBuf + pos, s, slen);
            pos += slen;
        } else if (*p == 'z') {
            if (pos + 1 > sizeof(scriptBuf)) { va_end(ap); return 0; }
            scriptBuf[pos++] = 0x00;
        }
    }
    va_end(ap);

    const uint32_t bucket = masked / 100u;
    const uintptr_t base = imageBase();
    const auto* entry = reinterpret_cast<const uintptr_t*>(base + kScriptCommandTableRVA + static_cast<uintptr_t>(bucket) * 16u);
    if (!entry[0]) return 0;
    using HandlerFn = int8_t (*)(void*, int32_t);
    auto fn = reinterpret_cast<HandlerFn>(entry[0]);
    void* thisPtr = reinterpret_cast<uint8_t*>(&gst) + (static_cast<intptr_t>(entry[1]) >> 1);
    fn(thisPtr, static_cast<int32_t>(masked));

    for (uint16_t i = 0; i < varCount; ++i) {
        if (outVars[i]) *outVars[i] = gst.localVars[i];
    }
    return static_cast<int>(gst.condResult);
}

int32_t GTAIOSMappedEngine::getLocalPlayerActorHandle() const {
    if (!isWorldRunning()) return 0;
    int32_t playerIdx = 0;
    int32_t actorHandle = 0;
    runScriptCommand(0x01F5, "vv", &playerIdx, &actorHandle);
    return actorHandle;
}

bool GTAIOSMappedEngine::suppressSinglePlayerTraffic() const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x01EB, "f", 0.0); // SET_CAR_DENSITY_MULTIPLIER 0
    runScriptCommand(0x03DE, "f", 0.0); // SET_PED_DENSITY_MULTIPLIER 0
    runScriptCommand(0x06D7, "i", 0);   // SWITCH_RANDOM_TRAINS 0
    runScriptCommand(0x0767, "i", 0);   // SWITCH_EMERGENCY_SERVICES 0
    runScriptCommand(0x0879, "i", 0);   // ENABLE_GANG_WARS 0 (stops ambient NPC shootouts)
    runScriptCommand(0x09BA, "i", 0);   // DISPLAY_ZONE_NAMES 0 (removes "Los Santos International" etc.)
    runScriptCommand(0x041E, "i", 12);  // SET_RADIO_CHANNEL 12 (Radio Off)
    runScriptCommand(0x040D, "i", 1);   // CLEAR_MISSION_AUDIO 1
    runScriptCommand(0x01F0, "i", 0);   // SET_MAX_WANTED_LEVEL 0 (blocks SP wanted stars/cops)
    runScriptCommand(0x03E6, "");       // CLEAR_HELP (clears SP tutorial help boxes)
    return true;
}

bool GTAIOSMappedEngine::applySampLoadingScene() const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x02EA, ""); // CLEAR_CUTSCENE (stops any intro audio/cutscene)
    runScriptCommand(0x02A3, "i", 0); // SET_WIDESCREEN_BORDERS 0
    suppressSinglePlayerTraffic();
    setDisplayHud(false);
    setDisplayRadar(false);
    setPlayerControllable(false);
    setPlayerInterior(0);
    setWorldWeather(1);
    setWorldTime(12, 0);
    // Exact SA-MP Santa Maria Beach Pier loading camera
    restartIfWastedAt(1093.0f, -2036.0f, 90.0f, 0.0f);
    loadSceneAt(1093.0f, -2036.0f, 90.0f);
    setCameraPos(1093.0f, -2036.0f, 90.0f);
    setCameraLookAt(384.0f, -1557.0f, 20.0f, 2);
    cameraFade(0, 1);
    return true;
}

bool GTAIOSMappedEngine::setCameraPos(float x, float y, float z) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x015F, "ffffff", (double)x, (double)y, (double)z, 0.0, 0.0, 0.0);
    return true;
}

bool GTAIOSMappedEngine::setCameraLookAt(float x, float y, float z, int cutStyle) const {
    if (!isWorldRunning()) return false;
    // Do NOT call 0x0925 (restore_camera_to_user) here — it wipes out the fixed position
    // just set by setCameraPos(0x015F) and snaps the camera back onto CJ!
    runScriptCommand(0x0160, "fffi", (double)x, (double)y, (double)z, cutStyle);
    return true;
}

bool GTAIOSMappedEngine::interpolateCameraPos(float fx, float fy, float fz,
                                              float tx, float ty, float tz,
                                              int timeMs, int cutStyle) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x0925, "");
    runScriptCommand(0x0930, "i", 1);
    runScriptCommand(0x0936, "ffffffii", (double)fx, (double)fy, (double)fz,
                     (double)tx, (double)ty, (double)tz, timeMs, cutStyle);
    return true;
}

bool GTAIOSMappedEngine::interpolateCameraLookAt(float fx, float fy, float fz,
                                                 float tx, float ty, float tz,
                                                 int timeMs, int cutStyle) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x0930, "i", 1);
    runScriptCommand(0x0920, "ffffffii", (double)fx, (double)fy, (double)fz,
                     (double)tx, (double)ty, (double)tz, timeMs, cutStyle);
    return true;
}

bool GTAIOSMappedEngine::setCameraBehindPlayer() const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x0930, "i", 0); // lock_camera_position 0
    runScriptCommand(0x0925, "");     // restore_camera_to_user
    runScriptCommand(0x0373, "");     // set_camera_behind_player
    runScriptCommand(0x02EB, "");     // restore_camera_jumpcut
    return true;
}

bool GTAIOSMappedEngine::getActiveCamera(GTAVec3& posOut, GTAVec3& lookAtOut) const {
    if (!isWorldRunning()) return false;
    int32_t cx = 0, cy = 0, cz = 0;
    int32_t lx = 0, ly = 0, lz = 0;
    runScriptCommand(0x068D, "vvv", &cx, &cy, &cz); // GET_ACTIVE_CAMERA_COORDINATES
    runScriptCommand(0x068E, "vvv", &lx, &ly, &lz); // GET_ACTIVE_CAMERA_POINT_AT
    std::memcpy(&posOut.x, &cx, sizeof(float));
    std::memcpy(&posOut.y, &cy, sizeof(float));
    std::memcpy(&posOut.z, &cz, sizeof(float));
    std::memcpy(&lookAtOut.x, &lx, sizeof(float));
    std::memcpy(&lookAtOut.y, &ly, sizeof(float));
    std::memcpy(&lookAtOut.z, &lz, sizeof(float));
    return std::isfinite(posOut.x) && std::isfinite(posOut.y) && std::isfinite(posOut.z) &&
           std::isfinite(lookAtOut.x) && std::isfinite(lookAtOut.y) && std::isfinite(lookAtOut.z);
}

bool GTAIOSMappedEngine::cameraFade(int timeMs, int direction) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x016A, "ii", timeMs, direction);
    return true;
}

bool GTAIOSMappedEngine::setDisplayHud(bool show) const {
    if (!isWorldRunning()) return false;
    if (const uintptr_t base = imageBase()) {
        *reinterpret_cast<uint8_t*>(base + kHudWantsToDrawRVA) = show ? 1 : 0;
    }
    runScriptCommand(0x0826, "i", show ? 1 : 0);
    return true;
}

bool GTAIOSMappedEngine::isHudDrawingEnabled() const {
    const uintptr_t base = imageBase();
    if (!base) return false;
    return *reinterpret_cast<const uint8_t*>(base + kHudWantsToDrawRVA) != 0;
}

bool GTAIOSMappedEngine::setDisplayRadar(bool show) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x0581, "i", show ? 1 : 0);
    return true;
}

bool GTAIOSMappedEngine::setPlayerControllable(bool controllable) const {
    if (!isWorldRunning()) return false;
    if (controllable) {
        // Ensure widescreen borders are off and HUD/touch controls are visible.
        // Avoid calling 0x02EA (CLEAR_CUTSCENE) repeatedly after animations/farming.
        runScriptCommand(0x02A3, "i", 0); // SET_WIDESCREEN_BORDERS 0
        runScriptCommand(0x0826, "i", 1); // DISPLAY_HUD 1
    }
    runScriptCommand(0x01B4, "ii", 0, controllable ? 1 : 0);
    int32_t actor = getLocalPlayerActorHandle();
    if (actor) {
        runScriptCommand(0x04D7, "ii", actor, controllable ? 0 : 1); // LOCK_CHAR_POSITION
    }
    return true;
}

bool GTAIOSMappedEngine::setPlayerInterior(int interiorId) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x04BB, "i", interiorId);
    int32_t actor = getLocalPlayerActorHandle();
    if (actor) runScriptCommand(0x0860, "ii", actor, interiorId);
    return true;
}

bool GTAIOSMappedEngine::setPlayerWantedLevel(int level) const {
    if (!isWorldRunning()) return false;
    const int clamped = std::max(0, std::min(6, level));
    runScriptCommand(0x010D, "ii", 0, clamped); // ALTER_WANTED_LEVEL
    return true;
}

bool GTAIOSMappedEngine::setLocalFightingStyle(int style) const {
    if (!isWorldRunning()) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    runScriptCommand(0x07FE, "iii", actor, style, 6); // GIVE_MELEE_ATTACK_TO_CHAR
    return true;
}

bool GTAIOSMappedEngine::setLocalWeaponSkill(int skillType, int level) const {
    if (!isWorldRunning() || skillType < 0 || skillType > 10) return false;
    const int clamped = std::max(0, std::min(1000, level));
    runScriptCommand(0x0629, "ii", 69 + skillType, clamped); // SET_INT_STAT (WEAPONTYPE_PISTOL_SKILL..SNIPER)
    return true;
}

bool GTAIOSMappedEngine::setWidescreenBorders(bool enable) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x02A3, "i", enable ? 1 : 0); // SET_WIDESCREEN_BORDERS
    return true;
}

bool GTAIOSMappedEngine::createExplosion(float x, float y, float z, int type) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x020C, "fffi", (double)x, (double)y, (double)z, type); // ADD_EXPLOSION
    return true;
}

bool GTAIOSMappedEngine::setPlayerHealth(float health) const {
    if (!isWorldRunning() || !std::isfinite(health)) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    int32_t hp = static_cast<int32_t>(std::max(0.0f, std::min(1000.0f, health)));
    runScriptCommand(0x0223, "ii", actor, hp);
    return true;
}

bool GTAIOSMappedEngine::reviveLocalPlayer(float health) const {
    if (!isWorldRunning()) return false;
    const uintptr_t base = imageBase();
    void* ped = findPlayerPed(-1);
    if (!base || !ped) return false;
    // Verified in gtasa v2.2.21 CGameLogic::Update (0x1000B7EB8) & CPlayerInfo::KillPlayer (0x100191914):
    // CPed::m_nPedState = +0x54C (1 = PEDSTATE_IDLE), CPed::m_nMoveState = +0x550 (1 = PEDMOVE_STILL),
    // CPlayerInfo::m_nPlayerState = kPlayerInfoArrayRVA + 0x118 (0 = PLAYERSTATE_PLAYING).
    *reinterpret_cast<uint32_t*>(bytes(ped) + 0x54C) = 1u;
    *reinterpret_cast<uint32_t*>(bytes(ped) + 0x550) = 1u;
    *reinterpret_cast<uint8_t*>(base + kPlayerInfoArrayRVA + 0x118) = 0u;
    clearLocalAnimations();
    setPlayerHealth(std::max(1.0f, health));
    setPlayerControllable(true);
    return true;
}

bool GTAIOSMappedEngine::restartIfWastedAt(float x, float y, float z, float angleDeg) const {
    if (!isWorldRunning() || !std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z) || !std::isfinite(angleDeg)) {
        return false;
    }
    // Exact SA-MP CPlayerPed::RestartIfWastedAt (0x016C "ffffi"): registers a valid
    // hospital restart point so GTA:SA's CGameLogic::Update never crashes on an empty
    // restart list when SAMP/main.scm is active and the local player dies.
    runScriptCommand(0x016C, "ffffi", (double)x, (double)y, (double)z, (double)angleDeg, 0);
    return true;
}

bool GTAIOSMappedEngine::setPlayerArmour(float armour) const {
    if (!isWorldRunning() || !std::isfinite(armour)) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    int32_t target = static_cast<int32_t>(std::max(0.0f, std::min(100.0f, armour)));
    int32_t current = 0;
    runScriptCommand(0x04DD, "iv", actor, &current);
    runScriptCommand(0x035F, "ii", actor, target - current);
    return true;
}

bool GTAIOSMappedEngine::setPlayerMoney(int32_t money) const {
    if (!isWorldRunning()) return false;
    int32_t current = 0;
    runScriptCommand(0x010B, "iv", 0, &current);
    runScriptCommand(0x0109, "ii", 0, money - current);
    return true;
}

static int weaponModelIdForWeapon(int weaponId) {
    switch (weaponId) {
        case 1: return 331;  case 2: return 333;  case 3: return 334;  case 4: return 335;
        case 5: return 336;  case 6: return 337;  case 7: return 338;  case 8: return 339;
        case 9: return 341;  case 10: return 321; case 11: return 322; case 12: return 323;
        case 13: return 324; case 14: return 325; case 15: return 326; case 16: return 342;
        case 17: return 343; case 18: return 344; case 22: return 346; case 23: return 347;
        case 24: return 348; case 25: return 349; case 26: return 350; case 27: return 351;
        case 28: return 352; case 29: return 353; case 30: return 355; case 31: return 356;
        case 32: return 372; case 33: return 357; case 34: return 358; case 35: return 359;
        case 36: return 360; case 37: return 361; case 38: return 362; case 39: return 363;
        case 40: return 364; case 41: return 365; case 42: return 366; case 43: return 367;
        case 44: return 368; case 45: return 369; case 46: return 371;
        default: return -1;
    }
}

bool GTAIOSMappedEngine::givePlayerWeapon(int weaponId, int ammo) const {
    if (!isWorldRunning() || weaponId < 0 || weaponId > 46) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    const int modelId = weaponModelIdForWeapon(weaponId);
    if (modelId > 0) prepareModel(modelId, 8);
    runScriptCommand(0x01B2, "iii", actor, weaponId, ammo);
    return true;
}

bool GTAIOSMappedEngine::resetPlayerWeapons() const {
    if (!isWorldRunning()) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    runScriptCommand(0x048F, "i", actor);
    return true;
}

static bool weaponNeedsNoAmmo(int weaponId) {
    return (weaponId >= 0 && weaponId <= 15) || weaponId == 44 || weaponId == 45 || weaponId == 46;
}

int GTAIOSMappedEngine::cycleLocalPlayerWeapon() const {
    if (!isWorldRunning() || isMobileMenuOpen()) return -1;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return -1;
    const int curWeapon = getLocalPlayerWeapon();
    std::vector<int> owned;
    owned.reserve(13);
    for (int slot = 1; slot <= 13; ++slot) {
        int32_t wType = 0, wAmmo = 0, wModel = 0;
        runScriptCommand(0x04B8, "iivvv", actor, slot, &wType, &wAmmo, &wModel); // GET_CHAR_WEAPON_IN_SLOT
        if (slot == 1) {
            owned.push_back(wType == 1 ? 1 : 0);
        } else if (wType > 0 && wType <= 46 && (wAmmo > 0 || weaponNeedsNoAmmo(wType))) {
            owned.push_back(static_cast<int>(wType));
        }
    }
    if (owned.size() <= 1) return curWeapon;
    size_t curIdx = 0;
    bool found = false;
    for (size_t i = 0; i < owned.size(); ++i) {
        if (owned[i] == curWeapon) {
            curIdx = i;
            found = true;
            break;
        }
    }
    const int nextWeapon = found ? owned[(curIdx + 1) % owned.size()] : owned[0];
    if (nextWeapon == curWeapon) return curWeapon;
    const int modelId = weaponModelIdForWeapon(nextWeapon);
    if (modelId > 0) prepareModel(modelId, 4);
    runScriptCommand(0x01B9, "ii", actor, nextWeapon); // SET_CURRENT_CHAR_WEAPON
    return nextWeapon;
}

bool GTAIOSMappedEngine::setPlayerSpecialAction(int action) const {
    if (!isWorldRunning() || isMobileMenuOpen()) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    switch (action) {
        case 0:
            runScriptCommand(0x0792, "i", actor); // CLEAR_CHAR_TASKS_IMMEDIATELY
            break;
        case 2:
            runScriptCommand(0x07A7, "i", actor); // TASK_JETPACK
            break;
        case 5:
            applyLocalAnimation("DANCING", "dance_loop", 4.0f, true, false, false, false, 0);
            break;
        case 6:
            applyLocalAnimation("DANCING", "DAN_Left_A", 4.0f, true, false, false, false, 0);
            break;
        case 7:
            applyLocalAnimation("DANCING", "DAN_Down_A", 4.0f, true, false, false, false, 0);
            break;
        case 8:
            applyLocalAnimation("DANCING", "DAN_Loop_A", 4.0f, true, false, false, false, 0);
            break;
        case 10:
            runScriptCommand(0x05C4, "ii", actor, 10000); // TASK_HANDS_UP
            break;
        case 11:
            applyLocalAnimation("PED", "phone_talk", 4.0f, true, false, false, false, 0);
            break;
        case 12:
            applyLocalAnimation("PED", "SEAT_idle", 4.0f, true, false, false, false, 0);
            break;
        case 20:
        case 22:
        case 23:
            applyLocalAnimation("BAR", "dnk_stndM_loop", 4.0f, true, false, false, false, 0);
            break;
        case 21:
            applyLocalAnimation("SMOKING", "M_smkstnd_loop", 4.0f, true, false, false, false, 0);
            break;
        case 24:
            applyLocalAnimation("PED", "handsup", 4.0f, false, false, false, true, 0);
            break;
        case 25:
            applyLocalAnimation("CARRY", "crry_prtial", 4.0f, false, false, false, true, 0);
            break;
        case 68:
            applyLocalAnimation("PAULNMAC", "Piss_loop", 4.0f, true, false, false, false, 0);
            break;
        default:
            break;
    }
    return true;
}

bool GTAIOSMappedEngine::applyPedSpecialAction(void* ped, int action) const {
    if (!isWorldRunning() || !ped) return false;
    switch (action) {
        case 0:
            return clearPedAnimations(ped);
        case 1:
            return applyPedAnimation(ped, "PED", "weapon_crouch", 4.0f, true, true, true, false, 0);
        case 5:
            return applyPedAnimation(ped, "DANCING", "dance_loop", 4.0f, true, true, true, false, 0);
        case 6:
            return applyPedAnimation(ped, "DANCING", "DAN_Left_A", 4.0f, true, true, true, false, 0);
        case 7:
            return applyPedAnimation(ped, "DANCING", "DAN_Down_A", 4.0f, true, true, true, false, 0);
        case 8:
            return applyPedAnimation(ped, "DANCING", "DAN_Loop_A", 4.0f, true, true, true, false, 0);
        case 10:
            return applyPedAnimation(ped, "ROB_BANK", "SHP_HandsUp_Scr", 4.0f, false, true, true, true, 0);
        case 11:
            return applyPedAnimation(ped, "PED", "phone_talk", 4.0f, true, true, true, false, 0);
        case 12:
            return applyPedAnimation(ped, "PED", "SEAT_idle", 4.0f, true, true, true, false, 0);
        case 20:
        case 22:
        case 23:
            return applyPedAnimation(ped, "BAR", "dnk_stndM_loop", 4.0f, true, true, true, false, 0);
        case 21:
            return applyPedAnimation(ped, "SMOKING", "M_smkstnd_loop", 4.0f, true, true, true, false, 0);
        case 24:
            return applyPedAnimation(ped, "PED", "handsup", 4.0f, false, true, true, true, 0);
        case 25:
            return applyPedAnimation(ped, "CARRY", "crry_prtial", 4.0f, false, true, true, true, 0);
        case 68:
            return applyPedAnimation(ped, "PAULNMAC", "Piss_loop", 4.0f, true, true, true, false, 0);
        default:
            return false;
    }
}

bool GTAIOSMappedEngine::setPlayerDrunkLevel(int32_t level) const {
    if (!isWorldRunning()) return false;
    int32_t clamped = std::max<int32_t>(0, std::min<int32_t>(level, 50000));
    // SA-MP drunk level 0..50000 -> GTA visual intensity 0..255 (active above 2000)
    int visual = (clamped > 2000) ? std::min(255, (int)((clamped - 2000) / 188)) : 0;
    runScriptCommand(0x052C, "ii", 0, visual); // SET_PLAYER_DRUNKENNESS
    runScriptCommand(0x03FD, "ii", 0, visual); // SET_PLAYER_DRUNK_HANDLING
    return true;
}

int32_t GTAIOSMappedEngine::getPedHandle(void* ped) const {
    if (!ped) return 0;
    const uintptr_t base = imageBase();
    if (!base) return 0;
    const void* pool = *reinterpret_cast<void* const*>(base + kPedPoolPtrRVA);
    if (!pool) return 0;
    const uint8_t* objs = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x00);
    const uint8_t* flags = *reinterpret_cast<const uint8_t* const*>(bytes(pool) + 0x08);
    const int32_t size = *reinterpret_cast<const int32_t*>(bytes(pool) + 0x10);
    if (!objs || !flags || size <= 0) return 0;
    const uintptr_t paddr = reinterpret_cast<uintptr_t>(ped);
    const uintptr_t oaddr = reinterpret_cast<uintptr_t>(objs);
    if (paddr < oaddr) return 0;
    const uintptr_t diff = paddr - oaddr;
    if (diff % kPedPoolStride != 0) return 0;
    const int32_t idx = static_cast<int32_t>(diff / kPedPoolStride);
    if (idx < 0 || idx >= size) return 0;
    if ((flags[idx] & 0x80u) != 0) return 0; // freed pool slot
    return (idx << 8) | static_cast<int32_t>(flags[idx]);
}

bool GTAIOSMappedEngine::spectateActorHandle(int32_t actorHandle, int mode) const {
    if (!isWorldRunning() || !actorHandle) return false;
    runScriptCommand(0x0159, "iii", actorHandle, mode, 2);
    return true;
}

bool GTAIOSMappedEngine::spectateVehicleHandle(int32_t vehHandle, int mode) const {
    if (!isWorldRunning() || !vehHandle) return false;
    runScriptCommand(0x0158, "iii", vehHandle, mode, 2);
    return true;
}

bool GTAIOSMappedEngine::setWorldTime(int hour, int minute) const {
    if (!isWorldRunning()) return false;
    const int safeHour = ((hour % 24) + 24) % 24;
    const int safeMinute = ((minute % 60) + 60) % 60;
    runScriptCommand(0x00C0, "ii", safeHour, safeMinute);
    return true;
}

bool GTAIOSMappedEngine::setWorldWeather(int weatherId) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x01B6, "i", weatherId & 0xFF);
    return true;
}

bool GTAIOSMappedEngine::playSound(int soundId, float x, float y, float z) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x018C, "fffi", (double)x, (double)y, (double)z, soundId);
    return true;
}

bool GTAIOSMappedEngine::loadSceneAt(float x, float y, float z) const {
    if (!isWorldRunning()) return false;
    runScriptCommand(0x04E4, "ff", (double)x, (double)y);
    runScriptCommand(0x03CB, "fff", (double)x, (double)y, (double)z);
    return true;
}

bool GTAIOSMappedEngine::applyLocalAnimation(const char* lib, const char* name, float delta,
                                             bool loop, bool lockX, bool lockY, bool freeze, int timeMs) const {
    if (!isWorldRunning() || isMobileMenuOpen() || !lib || !name || !lib[0] || !name[0]) return false;
    if (strcasecmp(name, "null") == 0) return true;
    if (strcasecmp(lib, "SEX") == 0 || strcasecmp(lib, "SAMP") == 0) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    if (strcasecmp(lib, "PED") != 0 && runScriptCommand(0x04EE, "s", lib) == 0) {
        runScriptCommand(0x04ED, "s", lib); // REQUEST_ANIMATION
        runScriptCommand(0x038B, "");       // LOAD_ALL_MODELS_NOW (synchronous so first call works)
        if (runScriptCommand(0x04EE, "s", lib) == 0) return false;
    }
    const float useDelta = (std::isfinite(delta) && delta > 0.01f) ? delta : 4.1f;
    runScriptCommand(0x0812, "issfiiiii", actor, name, lib, (double)useDelta,
                     loop ? 1 : 0, lockX ? 1 : 0, lockY ? 1 : 0, freeze ? 1 : 0, timeMs);
    return true;
}

bool GTAIOSMappedEngine::clearLocalAnimations() const {
    if (!isWorldRunning() || isMobileMenuOpen()) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    runScriptCommand(0x0792, "i", actor); // CLEAR_CHAR_TASKS_IMMEDIATELY
    return true;
}

bool GTAIOSMappedEngine::applyPedAnimation(void* ped, const char* lib, const char* name, float delta,
                                           bool loop, bool lockX, bool lockY, bool freeze, int timeMs) const {
    if (!isWorldRunning() || isMobileMenuOpen() || !ped || !lib || !name || !lib[0] || !name[0]) return false;
    if (strcasecmp(name, "null") == 0) return true;
    if (strcasecmp(lib, "SEX") == 0 || strcasecmp(lib, "SAMP") == 0) return false;
    const int32_t actor = getPedHandle(ped);
    if (!actor) return false;
    if (strcasecmp(lib, "PED") != 0 && runScriptCommand(0x04EE, "s", lib) == 0) {
        runScriptCommand(0x04ED, "s", lib); // REQUEST_ANIMATION
        runScriptCommand(0x038B, "");       // LOAD_ALL_MODELS_NOW (synchronous)
        if (runScriptCommand(0x04EE, "s", lib) == 0) return false;
    }
    const float useDelta = (std::isfinite(delta) && delta > 0.01f) ? delta : 4.1f;
    runScriptCommand(0x0812, "issfiiiii", actor, name, lib, (double)useDelta,
                     loop ? 1 : 0, lockX ? 1 : 0, lockY ? 1 : 0, freeze ? 1 : 0, timeMs);
    return true;
}

bool GTAIOSMappedEngine::clearPedAnimations(void* ped) const {
    if (!isWorldRunning() || isMobileMenuOpen() || !ped) return false;
    const int32_t actor = getPedHandle(ped);
    if (!actor) return false;
    runScriptCommand(0x0792, "i", actor); // CLEAR_CHAR_TASKS_IMMEDIATELY
    // Return directly to clean SA-MP PED:idle_stance instead of TASK_STAND_STILL so CCivilianPed
    // never plays singleplayer NPC idle/fidget/gang/civilian animations.
    runScriptCommand(0x0812, "issfiiiii", actor, "idle_stance", "PED", 4.0, 1, 0, 0, 0, 0);
    return true;
}

bool GTAIOSMappedEngine::givePedWeapon(void* ped, int weaponId, int ammo) const {
    if (!isWorldRunning() || !ped || weaponId < 0 || weaponId > 46) return false;
    const int32_t actor = getPedHandle(ped);
    if (!actor) return false;
    if (weaponId == 0) {
        runScriptCommand(0x048F, "i", actor); // REMOVE_ALL_CHAR_WEAPONS
        setCurrentWeapon(ped, 0);
        return true;
    }
    const int modelId = weaponModelIdForWeapon(weaponId);
    if (modelId > 0) prepareModel(modelId, 8);
    runScriptCommand(0x01B2, "iii", actor, weaponId, ammo > 0 ? ammo : 9999);
    setCurrentWeapon(ped, weaponId);
    return true;
}

bool GTAIOSMappedEngine::setLocalPlayerClothes(const char* texName, const char* modelName, int bodyPart) const {
    if (!isWorldRunning() || bodyPart < 0 || bodyPart >= 18) return false;
    void* ped = findPlayerPed(-1);
    if (!ped) return false;
    const int16_t modelIndex = *reinterpret_cast<const int16_t*>(bytes(ped) + 0x32);
    if (modelIndex != 0) return false; // Only CJ (skin 0) supports GIVE_PLAYER_CLOTHES
    const char* tex = (texName && texName[0]) ? texName : "";
    const char* mdl = (modelName && modelName[0]) ? modelName : "";
    // GIVE_PLAYER_CLOTHES (0x0784 "issi"): player 0, texture, model, bodyPart
    runScriptCommand(0x0784, "issi", 0, tex, mdl, bodyPart);
    return true;
}

bool GTAIOSMappedEngine::rebuildLocalPlayerModel() const {
    if (!isWorldRunning()) return false;
    void* ped = findPlayerPed(-1);
    if (!ped) return false;
    const int16_t modelIndex = *reinterpret_cast<const int16_t*>(bytes(ped) + 0x32);
    if (modelIndex != 0) return false; // Never call BUILD_PLAYER_MODEL on non-CJ skins (reverts skin to CJ!)
    // BUILD_PLAYER_MODEL (0x070D "i"): rebuilds CJ's RW clump with updated clothing
    runScriptCommand(0x070D, "i", 0);
    return true;
}

bool GTAIOSMappedEngine::loadCustomTextureDatabase(const char* name) const {
    if (!name || !name[0]) return false;
    const uintptr_t base = imageBase();
    if (!base) return false;
    using GetFn = void* (*)(const char*);
    using RegFn = void (*)(void*);
    auto getDb = reinterpret_cast<GetFn>(base + kTexDbGetRVA);
    auto loadDb = gOrigTexDbLoad ? gOrigTexDbLoad : reinterpret_cast<TexDbLoadFn>(base + kTexDbLoadRVA);
    auto regDb = reinterpret_cast<RegFn>(base + kTexDbRegisterRVA);
    if (void* existing = getDb(name)) {
        regDb(existing);
        return true;
    }

    // Strictly validate .txt, .tmb, .toc, and .dat consistency BEFORE calling GTA:SA iOS's
    // TextureDatabaseRuntime::Load. GTA:SA iOS has a NULL-deref bug in SortEntries (gtasa+0x2bfc00)
    // whenever LoadThumbs fails or a .tmb/.toc/.dat pack doesn't match its .txt entry count
    // (e.g. 0-byte .pvr.* stubs or mismatched .unc.toc from a different modpack).
    // Exact TextureDatabaseFormat enum values (verified against TextureDatabase.h & gtasa 2.2.21):
    //   DF_UNC = 0, DF_DXT = 1, DF_360 = 2, DF_PS3 = 3, DF_PVR = 4, DF_ETC = 5, DF_Default = 6.
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *docs = [[fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    NSURL *gd = [docs URLByAppendingPathComponent:@"gamedata" isDirectory:YES];
    NSString *nsName = [NSString stringWithUTF8String:name];
    auto resolveNonEmptyFile = [&](NSArray<NSString *> *relPaths, uint64_t *sizeOut) -> NSString * {
        for (NSString *p in relPaths) {
            NSString *full = [gd URLByAppendingPathComponent:p].path;
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
            uint64_t sz = attrs ? [attrs[NSFileSize] unsignedLongLongValue] : 0;
            if (sz > 0) {
                if (sizeOut) *sizeOut = sz;
                return full;
            }
        }
        return nil;
    };

    uint64_t txtSize = 0;
    NSString *txtPath = resolveNonEmptyFile(@[
        [NSString stringWithFormat:@"texdb/%@/%@.txt", nsName, nsName],
        [NSString stringWithFormat:@"texdb/%@.txt", nsName]
    ], &txtSize);
    if (!txtPath) return false;

    // Count entries in .txt so we can verify .toc and .tmb match before letting GTA parse them.
    NSString *txtContent = [NSString stringWithContentsOfFile:txtPath encoding:NSUTF8StringEncoding error:nil];
    if (!txtContent) {
        txtContent = [NSString stringWithContentsOfFile:txtPath encoding:NSISOLatin1StringEncoding error:nil];
    }
    if (!txtContent) return false;

    // TXD Tool sometimes wraps affiliate tokens in quotes ("affiliate=foo"), which breaks
    // GTA:SA iOS's LoadEntry parser (leaving flags&4 unset so LoadDataFile reads past EOF
    // on .tmb and crashes in SortEntries at gtasa+0x2bfc00). Sanitize in-place on disk.
    if ([txtContent containsString:@"\"affiliate="]) {
        NSMutableArray<NSString *> *fixedLines = [NSMutableArray array];
        for (NSString *rawLine in [txtContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
            NSString *line = rawLine;
            NSRange r = [line rangeOfString:@"\"affiliate="];
            if (r.location != NSNotFound) {
                NSRange tail = NSMakeRange(r.location + 1, line.length - (r.location + 1));
                NSRange closeQ = [line rangeOfString:@"\"" options:0 range:tail];
                if (closeQ.location != NSNotFound) {
                    NSString *inner = [line substringWithRange:NSMakeRange(r.location + 1, closeQ.location - (r.location + 1))];
                    line = [line stringByReplacingCharactersInRange:NSMakeRange(r.location, closeQ.location - r.location + 1)
                                                         withString:inner];
                }
            }
            [fixedLines addObject:line];
        }
        NSString *sanitized = [fixedLines componentsJoinedByString:@"\n"];
        [sanitized writeToFile:txtPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        txtContent = sanitized;
    }

    size_t totalEntries = 0;
    size_t nonAffiliateEntries = 0;
    for (NSString *rawLine in [txtContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length == 0 || [line hasPrefix:@"cat="] || [line hasPrefix:@"#"] || [line hasPrefix:@";"]) continue;
        if (![line containsString:@"\""]) continue;
        totalEntries++;
        if (![line containsString:@"affiliate="]) {
            nonAffiliateEntries++;
        }
    }
    if (totalEntries == 0 || nonAffiliateEntries == 0) return false;

    auto hasValidTriplet = [&](NSString *ext) -> bool {
        uint64_t tmbSize = 0, tocSize = 0, datSize = 0;
        NSString *tmbPath = resolveNonEmptyFile(@[
            [NSString stringWithFormat:@"texdb/%@/%@.%@.tmb", nsName, nsName, ext],
            [NSString stringWithFormat:@"texdb/%@.%@.tmb", nsName, ext]
        ], &tmbSize);
        NSString *tocPath = resolveNonEmptyFile(@[
            [NSString stringWithFormat:@"texdb/%@/%@.%@.toc", nsName, nsName, ext],
            [NSString stringWithFormat:@"texdb/%@.%@.toc", nsName, ext]
        ], &tocSize);
        NSString *datPath = resolveNonEmptyFile(@[
            [NSString stringWithFormat:@"texdb/%@/%@.%@.dat", nsName, nsName, ext],
            [NSString stringWithFormat:@"texdb/%@.%@.dat", nsName, ext]
        ], &datSize);
        if (!tmbPath || !tocPath || !datPath) return false;

        // 1. Validate .toc: must be (totalEntries + 1) * 4 bytes and toc[0] == datSize.
        if (tocSize != (uint64_t)(totalEntries + 1) * 4ULL) {
            NSLog(@"[RealLifeTexDB] Skipping %@.%@: .toc size %llu != expected %llu (%zu entries in .txt)",
                  nsName, ext, tocSize, (uint64_t)(totalEntries + 1) * 4ULL, totalEntries);
            return false;
        }
        NSData *tocData = [NSData dataWithContentsOfFile:tocPath];
        if (!tocData || tocData.length < 4) return false;
        uint32_t tocDatSize = 0;
        std::memcpy(&tocDatSize, tocData.bytes, sizeof(uint32_t));
        if ((uint64_t)tocDatSize != datSize) {
            NSLog(@"[RealLifeTexDB] Skipping %@.%@: .toc header datSize %u != .dat size %llu",
                  nsName, ext, tocDatSize, datSize);
            return false;
        }

        // 2. Validate .tmb: walk 12-byte record headers and verify exact EOF and record count.
        NSData *tmbData = [NSData dataWithContentsOfFile:tmbPath];
        if (!tmbData || tmbData.length < 16) return false;
        const uint8_t *bytes = static_cast<const uint8_t *>(tmbData.bytes);
        size_t len = tmbData.length;
        size_t off = 0;
        size_t parsedRecords = 0;
        while (off + 12 <= len) {
            uint32_t sz = 0;
            std::memcpy(&sz, bytes + off + 8, sizeof(uint32_t));
            if (sz < 4 || off + 12 + (size_t)sz > len) {
                NSLog(@"[RealLifeTexDB] Skipping %@.%@: corrupt .tmb record %zu (sz=%u, off=%zu, len=%zu)",
                      nsName, ext, parsedRecords, sz, off, len);
                return false;
            }
            off += 12 + (size_t)sz;
            parsedRecords++;
        }
        if (off != len || (parsedRecords != nonAffiliateEntries && parsedRecords != totalEntries)) {
            NSLog(@"[RealLifeTexDB] Skipping %@.%@: .tmb records=%zu endOff=%zu/%zu (expected %zu/%zu)",
                  nsName, ext, parsedRecords, off, len, nonAffiliateEntries, totalEntries);
            return false;
        }
        return true;
    };

    // GTA:SA iOS v2.2.21 LoadTOC (0x2bdb5c) jump table at 0x46672a skips case 0 (DF_UNC)
    // and returns immediately without opening .dat/.toc, causing SortEntries (0x2bfa48)
    // to SIGSEGV with toc == NULL. Only DF_PVR (4, texdb/<name>/<name>.pvr.{tmb,dat,toc})
    // is supported by GTA:SA iOS (note: individual records inside .pvr.{tmb,dat} can use
    // either PVRTC or uncompressed RGBA8888 0x1401).
    //
    // To support Android .dxt-only packs seamlessly on iOS (like Newthings iOS), if .pvr
    // is missing/invalid or older than .dxt.dat, decode .dxt -> .pvr (RGBA8888 0x1401) once.
    auto needsDxtToPvrConvert = [&]() -> bool {
        if (!hasValidTriplet(@"dxt")) return false;
        if (!hasValidTriplet(@"pvr")) return true;
        uint64_t dxtSz = 0, pvrSz = 0;
        NSString *dxtDat = resolveNonEmptyFile(@[
            [NSString stringWithFormat:@"texdb/%@/%@.dxt.dat", nsName, nsName],
            [NSString stringWithFormat:@"texdb/%@.dxt.dat", nsName]
        ], &dxtSz);
        NSString *pvrDat = resolveNonEmptyFile(@[
            [NSString stringWithFormat:@"texdb/%@/%@.pvr.dat", nsName, nsName],
            [NSString stringWithFormat:@"texdb/%@.pvr.dat", nsName]
        ], &pvrSz);
        if (!dxtDat || !pvrDat) return false;
        NSDate *dxtMtime = [fm attributesOfItemAtPath:dxtDat error:nil][NSFileModificationDate];
        NSDate *pvrMtime = [fm attributesOfItemAtPath:pvrDat error:nil][NSFileModificationDate];
        return (dxtMtime && pvrMtime && [dxtMtime compare:pvrMtime] == NSOrderedDescending);
    };

    if (needsDxtToPvrConvert()) {
        uint64_t dxtDatSz = 0, dxtTocSz = 0;
        NSString *dxtDatPath = resolveNonEmptyFile(@[
            [NSString stringWithFormat:@"texdb/%@/%@.dxt.dat", nsName, nsName],
            [NSString stringWithFormat:@"texdb/%@.dxt.dat", nsName]
        ], &dxtDatSz);
        NSString *dxtTocPath = resolveNonEmptyFile(@[
            [NSString stringWithFormat:@"texdb/%@/%@.dxt.toc", nsName, nsName],
            [NSString stringWithFormat:@"texdb/%@.dxt.toc", nsName]
        ], &dxtTocSz);
        if (dxtDatPath && dxtTocPath) {
            NSString *baseDir = [dxtDatPath stringByDeletingLastPathComponent];
            NSString *pvrDatPath = [baseDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.pvr.dat", nsName]];
            NSString *pvrTocPath = [baseDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.pvr.toc", nsName]];
            NSString *pvrTmbPath = [baseDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.pvr.tmb", nsName]];

            std::vector<bool> entryNoMip;
            entryNoMip.push_back(false); // index 0 = header
            for (NSString *rawLine in [txtContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (line.length == 0 || [line hasPrefix:@"cat="] || [line hasPrefix:@"#"] || [line hasPrefix:@";"]) continue;
                if (![line containsString:@"\""]) continue;
                entryNoMip.push_back([line containsString:@"mipmode=0"]);
            }

            NSData *dxtTocData = [NSData dataWithContentsOfFile:dxtTocPath];
            NSData *dxtDatData = [NSData dataWithContentsOfFile:dxtDatPath options:NSDataReadingMappedIfSafe error:nil];
            if (dxtTocData && dxtDatData && dxtTocData.length >= 8) {
                const int32_t *inToc = static_cast<const int32_t *>(dxtTocData.bytes);
                const size_t tocCount = dxtTocData.length / sizeof(int32_t);
                const uint8_t *datBytes = static_cast<const uint8_t *>(dxtDatData.bytes);
                const size_t datLen = dxtDatData.length;

                auto decodeWarDrumRle = [](const uint8_t *payload, size_t payloadLen, size_t blockBytes,
                                           size_t maxOutBytes, std::vector<uint8_t> &out) {
                    out.clear();
                    if (payloadLen < 4 || blockBytes == 0) return;
                    uint32_t esc = 0;
                    std::memcpy(&esc, payload, 4);
                    const uint8_t escByte = static_cast<uint8_t>(esc & 0xFFu);
                    out.reserve(maxOutBytes);
                    size_t pos = 4;
                    while (pos < payloadLen && out.size() < maxOutBytes) {
                        if (payload[pos] == escByte) {
                            if (pos + 2 + blockBytes > payloadLen) break;
                            const size_t cnt = payload[pos + 1];
                            for (size_t c = 0; c < cnt && out.size() < maxOutBytes; ++c) {
                                out.insert(out.end(), payload + pos + 2, payload + pos + 2 + blockBytes);
                            }
                            pos += 2 + blockBytes;
                        } else {
                            if (pos + blockBytes > payloadLen) break;
                            out.insert(out.end(), payload + pos, payload + pos + blockBytes);
                            pos += blockBytes;
                        }
                    }
                };

                auto decodeDxtToRgba = [](const uint8_t *dxt, size_t dxtLen, int w, int h, bool isDxt5,
                                          std::vector<uint8_t> &rgba) {
                    rgba.assign(static_cast<size_t>(w) * static_cast<size_t>(h) * 4u, 0);
                    const int bxCount = std::max(1, (w + 3) / 4);
                    const int byCount = std::max(1, (h + 3) / 4);
                    const size_t blockBytes = isDxt5 ? 16u : 8u;
                    size_t pos = 0;
                    uint8_t aLut[8]{};
                    uint8_t cLut[4][4]{};
                    for (int by = 0; by < byCount; ++by) {
                        for (int bx = 0; bx < bxCount; ++bx) {
                            if (pos + blockBytes > dxtLen) return;
                            uint64_t aBits = 0;
                            if (isDxt5) {
                                const uint8_t a0 = dxt[pos], a1 = dxt[pos + 1];
                                aLut[0] = a0; aLut[1] = a1;
                                if (a0 > a1) {
                                    for (int k = 1; k <= 6; ++k) aLut[k + 1] = static_cast<uint8_t>(((7 - k) * a0 + k * a1) / 7);
                                } else {
                                    for (int k = 1; k <= 4; ++k) aLut[k + 1] = static_cast<uint8_t>(((5 - k) * a0 + k * a1) / 5);
                                    aLut[6] = 0; aLut[7] = 255;
                                }
                                for (int k = 0; k < 6; ++k) aBits |= static_cast<uint64_t>(dxt[pos + 2 + k]) << (k * 8);
                            }
                            const size_t cOff = isDxt5 ? (pos + 8) : pos;
                            uint16_t c0 = 0, c1 = 0;
                            uint32_t cBits = 0;
                            std::memcpy(&c0, dxt + cOff, 2);
                            std::memcpy(&c1, dxt + cOff + 2, 2);
                            std::memcpy(&cBits, dxt + cOff + 4, 4);
                            cLut[0][0] = static_cast<uint8_t>(((c0 >> 11) & 31) * 255 / 31);
                            cLut[0][1] = static_cast<uint8_t>(((c0 >> 5) & 63) * 255 / 63);
                            cLut[0][2] = static_cast<uint8_t>((c0 & 31) * 255 / 31);
                            cLut[0][3] = 255;
                            cLut[1][0] = static_cast<uint8_t>(((c1 >> 11) & 31) * 255 / 31);
                            cLut[1][1] = static_cast<uint8_t>(((c1 >> 5) & 63) * 255 / 63);
                            cLut[1][2] = static_cast<uint8_t>((c1 & 31) * 255 / 31);
                            cLut[1][3] = 255;
                            if (isDxt5 || c0 > c1) {
                                for (int ch = 0; ch < 3; ++ch) {
                                    cLut[2][ch] = static_cast<uint8_t>((2 * cLut[0][ch] + cLut[1][ch]) / 3);
                                    cLut[3][ch] = static_cast<uint8_t>((cLut[0][ch] + 2 * cLut[1][ch]) / 3);
                                }
                                cLut[2][3] = 255; cLut[3][3] = 255;
                            } else {
                                for (int ch = 0; ch < 3; ++ch) {
                                    cLut[2][ch] = static_cast<uint8_t>((cLut[0][ch] + cLut[1][ch]) / 2);
                                    cLut[3][ch] = 0;
                                }
                                cLut[2][3] = 255; cLut[3][3] = 0;
                            }
                            for (int py = 0; py < 4; ++py) {
                                const int yy = by * 4 + py;
                                if (yy >= h) continue;
                                for (int px = 0; px < 4; ++px) {
                                    const int xx = bx * 4 + px;
                                    if (xx >= w) continue;
                                    const int pi = py * 4 + px;
                                    const int ci = static_cast<int>((cBits >> (pi * 2)) & 3u);
                                    const size_t dstIdx = (static_cast<size_t>(yy) * static_cast<size_t>(w) + static_cast<size_t>(xx)) * 4u;
                                    rgba[dstIdx + 0] = cLut[ci][0];
                                    rgba[dstIdx + 1] = cLut[ci][1];
                                    rgba[dstIdx + 2] = cLut[ci][2];
                                    rgba[dstIdx + 3] = isDxt5 ? aLut[(aBits >> (pi * 3)) & 7ull] : cLut[ci][3];
                                }
                            }
                            pos += blockBytes;
                        }
                    }
                };

                FILE *fDat = std::fopen(pvrDatPath.UTF8String, "wb");
                FILE *fTmb = std::fopen(pvrTmbPath.UTF8String, "wb");
                if (fDat && fTmb) {
                    std::vector<int32_t> outToc(tocCount, -1);
                    std::vector<uint8_t> dxtRaw, mip0, mipCur, mipNext, thumb(8 * 8 * 4);
                    uint32_t curDatOff = 0;
                    bool okConv = true;

                    for (size_t i = 1; i < tocCount; ++i) {
                        const int32_t off = inToc[i];
                        if (off < 0 || static_cast<size_t>(off) + 12 > datLen) {
                            outToc[i] = -1;
                            continue;
                        }
                        uint16_t crc = 0, glFmt = 0, w = 0, hRaw = 0;
                        uint32_t psz = 0;
                        std::memcpy(&crc, datBytes + off + 0, 2);
                        std::memcpy(&glFmt, datBytes + off + 2, 2);
                        std::memcpy(&w, datBytes + off + 4, 2);
                        std::memcpy(&hRaw, datBytes + off + 6, 2);
                        std::memcpy(&psz, datBytes + off + 8, 4);
                        const uint16_t h = static_cast<uint16_t>(hRaw & 0x7FFFu);
                        const bool rle = (hRaw & 0x8000u) != 0;
                        if (w == 0 || h == 0 || w > 4096 || h > 4096 ||
                            static_cast<size_t>(off) + 12 + psz > datLen) {
                            okConv = false;
                            break;
                        }
                        const bool isDxt5 = (glFmt == 0x83F3u);
                        const size_t blockBytes = isDxt5 ? 16u : 8u;
                        const size_t mip0DxtBytes = static_cast<size_t>(std::max(1, (w + 3) / 4)) *
                                                    static_cast<size_t>(std::max(1, (h + 3) / 4)) * blockBytes;
                        const uint8_t *dxtPtr = datBytes + off + 12;
                        size_t dxtPtrLen = psz;
                        if (rle) {
                            decodeWarDrumRle(dxtPtr, psz, blockBytes, mip0DxtBytes, dxtRaw);
                            dxtPtr = dxtRaw.data();
                            dxtPtrLen = dxtRaw.size();
                        } else if (psz >= 4) {
                            dxtPtr += 4;
                            dxtPtrLen -= 4;
                        }
                        decodeDxtToRgba(dxtPtr, dxtPtrLen, w, h, isDxt5, mip0);

                        const bool noMip = (i < entryNoMip.size() && entryNoMip[i]);
                        std::vector<uint8_t> uncPayload;
                        uncPayload.resize(4, 0); // 4-byte uncompressed prefix
                        uncPayload.insert(uncPayload.end(), mip0.begin(), mip0.end());
                        if (!noMip) {
                            int cw = w, ch = h;
                            mipCur = mip0;
                            while (cw > 1 || ch > 1) {
                                const int nw = std::max(1, cw / 2);
                                const int nh = std::max(1, ch / 2);
                                mipNext.resize(static_cast<size_t>(nw) * static_cast<size_t>(nh) * 4u);
                                for (int y = 0; y < nh; ++y) {
                                    for (int x = 0; x < nw; ++x) {
                                        int r = 0, g = 0, b = 0, a = 0;
                                        for (int dy = 0; dy < 2; ++dy) {
                                            const int sy = std::min(ch - 1, y * 2 + dy);
                                            for (int dx = 0; dx < 2; ++dx) {
                                                const int sx = std::min(cw - 1, x * 2 + dx);
                                                const size_t si = (static_cast<size_t>(sy) * cw + sx) * 4u;
                                                r += mipCur[si + 0]; g += mipCur[si + 1];
                                                b += mipCur[si + 2]; a += mipCur[si + 3];
                                            }
                                        }
                                        const size_t di = (static_cast<size_t>(y) * nw + x) * 4u;
                                        mipNext[di + 0] = static_cast<uint8_t>(r >> 2);
                                        mipNext[di + 1] = static_cast<uint8_t>(g >> 2);
                                        mipNext[di + 2] = static_cast<uint8_t>(b >> 2);
                                        mipNext[di + 3] = static_cast<uint8_t>(a >> 2);
                                    }
                                }
                                uncPayload.insert(uncPayload.end(), mipNext.begin(), mipNext.end());
                                mipCur.swap(mipNext);
                                cw = nw; ch = nh;
                            }
                        }

                        outToc[i] = static_cast<int32_t>(curDatOff);
                        const uint16_t outFmt = 0x1401u; // GL_UNSIGNED_BYTE (RGBA8888)
                        const uint32_t outPsz = static_cast<uint32_t>(uncPayload.size());
                        std::fwrite(&crc, 2, 1, fDat);
                        std::fwrite(&outFmt, 2, 1, fDat);
                        std::fwrite(&w, 2, 1, fDat);
                        std::fwrite(&h, 2, 1, fDat);
                        std::fwrite(&outPsz, 4, 1, fDat);
                        std::fwrite(uncPayload.data(), 1, uncPayload.size(), fDat);
                        curDatOff += 12u + outPsz;

                        for (int y = 0; y < 8; ++y) {
                            const int sy = y * h / 8;
                            for (int x = 0; x < 8; ++x) {
                                const int sx = x * w / 8;
                                const size_t si = (static_cast<size_t>(sy) * w + sx) * 4u;
                                const size_t di = (static_cast<size_t>(y) * 8u + x) * 4u;
                                std::memcpy(thumb.data() + di, mip0.data() + si, 4);
                            }
                        }
                        const uint16_t tw = 8u, th = 8u;
                        const uint32_t tPsz = 4u + static_cast<uint32_t>(thumb.size());
                        const uint32_t tZero = 0u;
                        std::fwrite(&crc, 2, 1, fTmb);
                        std::fwrite(&outFmt, 2, 1, fTmb);
                        std::fwrite(&tw, 2, 1, fTmb);
                        std::fwrite(&th, 2, 1, fTmb);
                        std::fwrite(&tPsz, 4, 1, fTmb);
                        std::fwrite(&tZero, 4, 1, fTmb);
                        std::fwrite(thumb.data(), 1, thumb.size(), fTmb);
                    }
                    std::fclose(fDat);
                    std::fclose(fTmb);

                    if (okConv) {
                        outToc[0] = static_cast<int32_t>(curDatOff);
                        FILE *fToc = std::fopen(pvrTocPath.UTF8String, "wb");
                        if (fToc) {
                            std::fwrite(outToc.data(), sizeof(int32_t), outToc.size(), fToc);
                            std::fclose(fToc);
                            NSLog(@"[RealLifeTexDB] Auto-converted %@.dxt -> %@.pvr (RGBA8888, %u bytes)",
                                  nsName, nsName, curDatOff);
                        }
                    }
                } else {
                    if (fDat) std::fclose(fDat);
                    if (fTmb) std::fclose(fTmb);
                }
            }
        }
    }

    struct FmtCandidate { const char* ext; int fmt; };
    static const FmtCandidate kCandidates[] = {
        { "pvr", 4 }, // DF_PVR
    };
    for (const auto& cand : kCandidates) {
        if (!hasValidTriplet([NSString stringWithUTF8String:cand.ext])) continue;
        void* db = loadDb(name, false, cand.fmt);
        if (db) {
            regDb(db);
            return true;
        }
    }
    return false;
}

void* GTAIOSMappedEngine::getTextureByName(const char* name) const {
    if (!name || !name[0]) return nullptr;
    const uintptr_t base = imageBase();
    if (!base) return nullptr;
    using GetTexFn = void* (*)(const char*);
    return reinterpret_cast<GetTexFn>(base + kTexDbGetTextureRVA)(name);
}

void GTAIOSMappedEngine::rwDefinedState() const {
    const uintptr_t base = imageBase();
    if (!base) return;
    using Fn = void (*)();
    reinterpret_cast<Fn>(base + kDefinedStateRVA)();
}

void GTAIOSMappedEngine::rwRenderStateSet(uint32_t state, void* value) const {
    const uintptr_t base = imageBase();
    if (!base) return;
    using Fn = int (*)(uint32_t, void*);
    reinterpret_cast<Fn>(base + kRwRenderStateSetRVA)(state, value);
}

void* GTAIOSMappedEngine::rwIm3DTransform(void* verts, uint32_t numVerts, void* ltm, uint32_t flags) const {
    const uintptr_t base = imageBase();
    if (!base || !verts || numVerts == 0) return nullptr;
    using Fn = void* (*)(void*, uint32_t, void*, uint32_t);
    return reinterpret_cast<Fn>(base + kRwIm3DTransformRVA)(verts, numVerts, ltm, flags);
}

void GTAIOSMappedEngine::rwIm3DRenderPrimitive(uint32_t primType) const {
    const uintptr_t base = imageBase();
    if (!base) return;
    using Fn = int (*)(uint32_t);
    reinterpret_cast<Fn>(base + kRwIm3DRenderPrimitiveRVA)(primType);
}

void GTAIOSMappedEngine::rwIm3DEnd() const {
    const uintptr_t base = imageBase();
    if (!base) return;
    using Fn = int (*)();
    reinterpret_cast<Fn>(base + kRwIm3DEndRVA)();
}

void* GTAIOSMappedEngine::rwStreamOpen(int type, int accessType, const void* data) const {
    const uintptr_t base = imageBase();
    if (!base) return nullptr;
    using Fn = void* (*)(int, int, const void*);
    return reinterpret_cast<Fn>(base + kRwStreamOpenRVA)(type, accessType, data);
}

int GTAIOSMappedEngine::rwStreamFindChunk(void* stream, uint32_t chunkId, uint32_t* lengthOut, uint32_t* versionOut) const {
    const uintptr_t base = imageBase();
    if (!base || !stream) return 0;
    using Fn = int (*)(void*, uint32_t, uint32_t*, uint32_t*);
    return reinterpret_cast<Fn>(base + kRwStreamFindChunkRVA)(stream, chunkId, lengthOut, versionOut);
}

void* GTAIOSMappedEngine::rpClumpStreamRead(void* stream) const {
    const uintptr_t base = imageBase();
    if (!base || !stream) return nullptr;
    using Fn = void* (*)(void*);
    return reinterpret_cast<Fn>(base + kRpClumpStreamReadRVA)(stream);
}

int GTAIOSMappedEngine::rwStreamClose(void* stream, void* data) const {
    const uintptr_t base = imageBase();
    if (!base || !stream) return 0;
    using Fn = int (*)(void*, void*);
    return reinterpret_cast<Fn>(base + kRwStreamCloseRVA)(stream, data);
}

int GTAIOSMappedEngine::rpClumpDestroy(void* clump) const {
    const uintptr_t base = imageBase();
    if (!base || !clump) return 0;
    using Fn = int (*)(void*);
    return reinterpret_cast<Fn>(base + kRpClumpDestroyRVA)(clump);
}

void* GTAIOSMappedEngine::rwImageCreate(int width, int height, int depth) const {
    const uintptr_t base = imageBase();
    if (!base) return nullptr;
    using Fn = void* (*)(int, int, int);
    return reinterpret_cast<Fn>(base + kRwImageCreateRVA)(width, height, depth);
}

void* GTAIOSMappedEngine::rwImageAllocatePixels(void* image) const {
    const uintptr_t base = imageBase();
    if (!base || !image) return nullptr;
    using Fn = void* (*)(void*);
    return reinterpret_cast<Fn>(base + kRwImageAllocatePixelsRVA)(image);
}

void* GTAIOSMappedEngine::rwImageFindRasterFormat(void* image, int type, int* w, int* h, int* d, int* flags) const {
    const uintptr_t base = imageBase();
    if (!base || !image) return nullptr;
    using Fn = void* (*)(void*, int, int*, int*, int*, int*);
    return reinterpret_cast<Fn>(base + kRwImageFindRasterFormatRVA)(image, type, w, h, d, flags);
}

int GTAIOSMappedEngine::rwImageDestroy(void* image) const {
    const uintptr_t base = imageBase();
    if (!base || !image) return 0;
    using Fn = int (*)(void*);
    return reinterpret_cast<Fn>(base + kRwImageDestroyRVA)(image);
}

void* GTAIOSMappedEngine::rwRasterCreate(int width, int height, int depth, int flags) const {
    const uintptr_t base = imageBase();
    if (!base) return nullptr;
    using Fn = void* (*)(int, int, int, int);
    return reinterpret_cast<Fn>(base + kRwRasterCreateRVA)(width, height, depth, flags);
}

void* GTAIOSMappedEngine::rwRasterSetFromImage(void* raster, void* image) const {
    const uintptr_t base = imageBase();
    if (!base || !raster || !image) return nullptr;
    using Fn = void* (*)(void*, void*);
    return reinterpret_cast<Fn>(base + kRwRasterSetFromImageRVA)(raster, image);
}

int GTAIOSMappedEngine::rwRasterDestroy(void* raster) const {
    const uintptr_t base = imageBase();
    if (!base || !raster) return 0;
    using Fn = int (*)(void*);
    return reinterpret_cast<Fn>(base + kRwRasterDestroyRVA)(raster);
}

void* GTAIOSMappedEngine::rwTextureCreate(void* raster) const {
    const uintptr_t base = imageBase();
    if (!base || !raster) return nullptr;
    using Fn = void* (*)(void*);
    return reinterpret_cast<Fn>(base + kRwTextureCreateRVA)(raster);
}

void* GTAIOSMappedEngine::rwTextureSetName(void* tex, const char* name) const {
    const uintptr_t base = imageBase();
    if (!base || !tex || !name) return nullptr;
    using Fn = void* (*)(void*, const char*);
    return reinterpret_cast<Fn>(base + kRwTextureSetNameRVA)(tex, name);
}

int GTAIOSMappedEngine::rwTextureDestroy(void* tex) const {
    const uintptr_t base = imageBase();
    if (!base || !tex) return 0;
    using Fn = int (*)(void*);
    return reinterpret_cast<Fn>(base + kRwTextureDestroyRVA)(tex);
}

void* GTAIOSMappedEngine::rpClumpGetSkinHierarchy(void* clump) const {
    const uintptr_t base = imageBase();
    if (!base || !clump) return nullptr;
    using FirstFn = void* (*)(void*);
    using GetHierFn = void* (*)(void*);
    void* atomic = reinterpret_cast<FirstFn>(base + kGetFirstSkinnedAtomicRVA)(clump);
    if (!atomic) return nullptr;
    return reinterpret_cast<GetHierFn>(base + kRpSkinAtomicGetHierRVA)(atomic);
}

void GTAIOSMappedEngine::rpSkinAtomicSetHAnimHierarchy(void* atomic, void* hierarchy) const {
    const uintptr_t base = imageBase();
    if (!base || !atomic) return;
    using Fn = void* (*)(void*, void*);
    reinterpret_cast<Fn>(base + kRpSkinAtomicSetHierRVA)(atomic, hierarchy);
}

bool GTAIOSMappedEngine::rpGeometryHasSkin(void* geometry) const {
    const uintptr_t base = imageBase();
    if (!base || !geometry) return false;
    using Fn = void* (*)(void*);
    return reinterpret_cast<Fn>(base + kRpSkinGeomGetSkinRVA)(geometry) != nullptr;
}

void GTAIOSMappedEngine::rpAtomicSetFrame(void* atomic, void* frame) const {
    const uintptr_t base = imageBase();
    if (!base || !atomic) return;
    using Fn = void (*)(void*, void*);
    reinterpret_cast<Fn>(base + kRwObjHasFrameSetFrameRVA)(atomic, frame);
    // Mark rpATOMICPRIVATEWORLDBOUNDDIRTY (bit 0 of RwObject::privateFlags at +0x03)
    bytes(atomic)[3] |= 0x01u;
}

bool GTAIOSMappedEngine::putLocalPlayerInVehicleHandle(int32_t vehHandle, int seatId) const {
    if (!isWorldRunning() || !vehHandle) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    if (seatId <= 0) {
        runScriptCommand(0x036A, "ii", actor, vehHandle);
    } else {
        runScriptCommand(0x0430, "iii", actor, vehHandle, seatId - 1);
    }
    return true;
}

bool GTAIOSMappedEngine::removeLocalPlayerFromVehicle(float x, float y, float z) const {
    if (!isWorldRunning()) return false;
    int32_t actor = getLocalPlayerActorHandle();
    if (!actor) return false;
    runScriptCommand(0x0362, "ifff", actor, (double)x, (double)y, (double)z);
    return true;
}

bool GTAIOSMappedEngine::putPedInVehicle(void* ped, void* vehicle, int seatId) const {
    if (!isWorldRunning() || !ped || !vehicle) return false;
    const int32_t actor = getPedHandle(ped);
    const int32_t vehHandle = getVehicleHandle(vehicle);
    if (!actor || !vehHandle) return false;
    // CRITICAL: Release on-foot stay-in-place & idle_stance task before seating, otherwise
    // GTA freezes the driver in mid-air at the entry spot while the car drives away!
    runScriptCommand(0x0619, "ii", actor, 0); // SET_CHAR_STAY_IN_SAME_PLACE(actor, false)
    runScriptCommand(0x0792, "i", actor);     // CLEAR_CHAR_TASKS_IMMEDIATELY
    if (seatId <= 0) {
        runScriptCommand(0x036A, "ii", actor, vehHandle); // WARP_CHAR_INTO_CAR
    } else {
        runScriptCommand(0x0430, "iii", actor, vehHandle, seatId - 1); // WARP_CHAR_INTO_CAR_AS_PASSENGER
    }
    return true;
}

bool GTAIOSMappedEngine::removePedFromVehicle(void* ped, float x, float y, float z) const {
    if (!isWorldRunning() || !ped) return false;
    const int32_t actor = getPedHandle(ped);
    if (!actor) return false;
    runScriptCommand(0x0362, "ifff", actor, (double)x, (double)y, (double)z); // WARP_CHAR_FROM_CAR_TO_COORD
    runScriptCommand(0x0619, "ii", actor, 1); // Restore SET_CHAR_STAY_IN_SAME_PLACE(actor, true) for on-foot
    return true;
}

int32_t GTAIOSMappedEngine::createScriptPickup(int modelId, int type, float x, float y, float z) const {
    if (!isWorldRunning() || modelId <= 0) return 0;
    int useModel = modelId;
    if (!prepareModel(useModel, 8)) {
        // Fallback to vanilla GTA arrow pickup (1318) if custom SA-MP model (e.g. 19134) isn't mounted.
        useModel = 1318;
        if (!prepareModel(useModel, 8)) return 0;
    }
    // SA-MP pickup type 23 (non-disappearing) is invalid for GTA 0x0213; map to visible type 1.
    const int gtaType = (type >= 1 && type <= 19) ? type : 1;
    int32_t handle = 0;
    runScriptCommand(0x0213, "iifffv", useModel, gtaType, (double)x, (double)y, (double)z, &handle);
    return handle;
}

bool GTAIOSMappedEngine::destroyScriptPickup(int32_t handle) const {
    if (!isWorldRunning() || !handle) return false;
    runScriptCommand(0x0215, "i", handle);
    return true;
}

int32_t GTAIOSMappedEngine::createScriptCheckpoint(int type, float x, float y, float z,
                                                   float nx, float ny, float nz, float radius) const {
    if (!isWorldRunning()) return 0;
    int32_t handle = 0;
    runScriptCommand(0x06D5, "ifffffffv", type, (double)x, (double)y, (double)z,
                     (double)nx, (double)ny, (double)nz, (double)radius, &handle);
    return handle;
}

bool GTAIOSMappedEngine::destroyScriptCheckpoint(int32_t handle) const {
    if (!isWorldRunning() || !handle) return false;
    runScriptCommand(0x06D6, "i", handle);
    return true;
}

int32_t GTAIOSMappedEngine::createScriptMapIcon(float x, float y, float z, int iconId) const {
    if (!isWorldRunning() || !std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) return 0;
    int32_t handle = 0;
    if (iconId >= 1 && iconId <= 63) {
        // ADD_SHORT_RANGE_SPRITE_BLIP_FOR_COORD (valid radar sprite IDs 1..63 only)
        runScriptCommand(0x0570, "fffiv", (double)x, (double)y, (double)z, iconId, &handle);
    } else {
        // ADD_BLIP_FOR_COORD (standard square marker for iconId == 0 / out-of-range)
        runScriptCommand(0x0167, "fffv", (double)x, (double)y, (double)z, &handle);
    }
    return handle;
}

bool GTAIOSMappedEngine::destroyScriptMapIcon(int32_t handle) const {
    if (!isWorldRunning() || !handle) return false;
    runScriptCommand(0x0164, "i", handle);
    return true;
}

} // namespace zonaapple
