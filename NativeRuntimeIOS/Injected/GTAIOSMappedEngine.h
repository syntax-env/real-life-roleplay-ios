#pragma once
#include <cstddef>
#include <cstdint>
#include <string>

namespace zonaapple {

struct GTAVec3 { float x{}, y{}, z{}; };

struct GTAIOSMappedStatus {
    bool buildMatched = false;
    bool signaturesValid = false;
    bool playerCoreReady = false;
    bool streamingCoreReady = false;
    bool pedCoreReady = false;
    bool entityCoreReady = false;
    bool remotePedCoreReady = false;
    bool vehicleCoreReady = false;
    bool objectCoreReady = false;
    bool scriptCoreReady = false;
    bool staticHooksReady = false;
    bool gtaImageResolved = false;
    uint32_t gtaImageIndex = UINT32_MAX;
    uint32_t staticHookCount = 0;
    intptr_t gtaImageSlide = 0;
    uintptr_t gtaImageBase = 0;
    std::string diagnostic;
};

class GTAIOSMappedEngine {
public:
    static GTAIOSMappedEngine& shared();
    GTAIOSMappedStatus validate() const;

    void* findPlayerPed(int player = -1) const;
    bool findPlayerCoors(int player, GTAVec3& out) const;
    float findPlayerHeading(int player) const;

    bool requestModel(int model, int flags = 8) const;
    bool loadRequestedModels() const;
    bool isModelLoaded(int model) const;
    bool prepareModel(int model, int flags = 8) const;
    std::string describeModelStreamState(int model) const;

    bool setPedModelIndex(void* ped, unsigned model) const;
    bool changePedModel(void* ped, int model, int flags = 8) const;
    bool setCurrentWeapon(void* ped, int weapon) const;

    bool getEntityPosition(void* entity, GTAVec3& out) const;
    float getEntityHeadingRadians(void* entity) const;
    bool getEntityQuaternion(void* entity, float& qw, float& qx, float& qy, float& qz) const;
    bool setEntityPosition(void* entity, const GTAVec3& position, bool updateWorld = true) const;
    bool syncEntityRenderOnly(void* entity) const;
    bool setEntityHeadingRadians(void* entity, float headingRadians, bool updateWorld = true) const;
    bool setEntityTransform(void* entity, const GTAVec3& position, float headingRadians,
                            bool updateWorld = true) const;
    bool setEntityTransformEuler(void* entity, const GTAVec3& position,
                                 float rxDeg, float ryDeg, float rzDeg,
                                 bool updateWorld = true) const;
    bool setEntityTransformEulerScaled(void* entity, const GTAVec3& position,
                                       float rxDeg, float ryDeg, float rzDeg,
                                       float scaleX, float scaleY, float scaleZ,
                                       bool updateWorld = true) const;
    bool updateAttachedObjectToPedBone(void* obj, void* ped, int sampBoneId,
                                       float ox, float oy, float oz,
                                       float rxDeg, float ryDeg, float rzDeg,
                                       float scaleX, float scaleY, float scaleZ) const;
    void setObjectCollision(void* object, bool enabled) const;
    bool setEntityTransformQuat(void* entity, const GTAVec3& position,
                                float qw, float qx, float qy, float qz,
                                bool updateWorld = true) const;
    bool setPedTransform(void* ped, const GTAVec3& position, float headingRadians,
                         bool updateWorld = true) const;
    bool setPedHeadingRadians(void* ped, float headingRadians, bool updateWorld = true) const;
    bool setPhysicalMoveSpeed(void* entity, float vx, float vy, float vz) const;
    bool setPhysicalTurnSpeed(void* entity, float tx, float ty, float tz) const;
    bool getPhysicalMoveSpeed(void* entity, GTAVec3& out) const;
    bool getPhysicalTurnSpeed(void* entity, GTAVec3& out) const;

    // Runtime multiplayer bridge: remote peds, vehicles (all 11 classes), and world objects.
    void* createRemoteCivilianPed(int model, int pedType, const GTAVec3& position,
                                  float headingRadians) const;
    bool destroyRemoteCivilianPed(void* ped) const;

    void* createVehicle(int modelId, const GTAVec3& position, float headingRadians,
                        int color1 = -1, int color2 = -1, float health = 1000.0f) const;
    bool destroyVehicle(void* vehicle) const;
    void destroyAllPoolVehicles() const;
    bool setVehicleHealth(void* vehicle, float health) const;
    bool setVehicleColors(void* vehicle, int color1, int color2) const;
    int32_t getVehicleHandle(void* vehicle) const;
    void* getVehicleByHandle(int32_t handle) const;
    float getVehicleHealthByHandle(int32_t vehHandle) const;
    float getVehicleSpeedMetersPerSec(int32_t vehHandle) const;
    bool setVehicleParams(int32_t vehHandle, int engine, int lights, int doorsLocked) const;
    bool setVehicleParamsEx(int32_t vehHandle, int engine, int lights, int alarm, int doorsLocked, int siren = -1) const;
    bool setVehicleDamageStatus(int32_t vehHandle, uint32_t panels, uint32_t doors, uint8_t lights, uint8_t tires) const;
    bool setVehicleTireStatus(int32_t vehHandle, uint8_t tires) const;
    bool addVehicleComponent(int32_t vehHandle, int componentModelId) const;
    bool removeVehicleComponent(int32_t vehHandle, int componentModelId) const;
    bool setVehiclePaintjob(int32_t vehHandle, int paintjobId) const;
    bool attachTrailerToCab(int32_t trailerHandle, int32_t cabHandle) const;
    bool detachTrailerFromCab(int32_t trailerHandle, int32_t cabHandle) const;
    bool linkVehicleToInterior(int32_t vehHandle, int interiorId) const;
    bool getVehicleSirenState(int32_t vehHandle) const;
    bool setVehicleSirenState(int32_t vehHandle, bool on) const;
    bool setVehicleNumberPlateForNextCar(int modelId, const char* plate) const;
    bool setVehicleCollisionEnabled(int32_t vehHandle, bool enabled) const;

    // Live local player & vehicle state queries (via CRunningScript opcodes).
    int getLocalPlayerHealth() const;
    int getLocalPlayerArmour() const;
    int getLocalPlayerWeapon() const;
    int getLocalPlayerWeaponAmmo(int weaponId) const;
    bool getLocalPlayerWeaponSlots(uint8_t weapons[13], uint16_t ammo[13]) const;
    bool getLocalPlayerCombatState(bool& aiming, bool& firing, bool& crouching) const;
    int getLocalPlayerMoveState() const;
    bool isLocalPlayerUsingJetpack() const;
    int getActiveInterior() const;
    bool playBulletImpactEffect(float ox, float oy, float oz, float hx, float hy, float hz, int weaponId, uint8_t hitType) const;
    bool isLocalPlayerDead() const;
    bool isLocalPlayerInAnyVehicle() const;
    int32_t getLocalPlayerVehicleHandle() const;
    bool isLocalPlayerDriverOfVehicle(int32_t vehHandle) const;
    int getLocalPlayerVehicleSeat(int32_t vehHandle) const;
    bool taskEnterVehicleAsDriver(int32_t vehHandle) const;
    bool taskEnterVehicleAsPassenger(int32_t vehHandle, int seat) const;
    bool taskLeaveVehicle(int32_t vehHandle) const;

    void* createWorldObject(int modelId, const GTAVec3& position,
                            float rxDeg, float ryDeg, float rzDeg) const;
    bool destroyWorldObject(void* object) const;
    int32_t getObjectHandle(void* object) const;
    bool attachObjectToPed(void* object, void* ped, float ox, float oy, float oz,
                           float rx, float ry, float rz) const;
    bool attachObjectToVehicle(void* object, void* vehicle, float ox, float oy, float oz,
                               float rx, float ry, float rz) const;
    bool attachObjectToObject(void* object, void* targetObject, float ox, float oy, float oz,
                              float rx, float ry, float rz) const;
    int removeBuildingInSphere(int32_t modelId, float x, float y, float z, float radius) const;

    // Boot state machine & full SA-MP RP script opcode bridge (GTA SA iOS 2.2.21).
    bool installModelLimitAdjusterHooks() const;
    using PedDamageCallback = void (*)(void* victimPed, void* damagerPed,
                                       float damageFactor, int32_t weaponType,
                                       int32_t bodyPart, bool victimIsLocal);
    void setPedDamageCallback(PedDamageCallback cb) const;
    using PreRenderCallback = void (*)();
    void setPreRenderCallback(PreRenderCallback cb) const;
    using PostRenderCallback = void (*)();
    void setPostRenderCallback(PostRenderCallback cb) const;
    uint32_t gameState() const;
    bool isWorldRunning() const;
    bool unblockRockstarBootFlags() const;
    bool triggerSkipMainMenuToWorld() const;
    bool dismissMobileMenuScreens() const;
    bool resumeTouchControls() const;
    bool isMobileMenuOpen() const;
    bool isAdjustableHudOpen() const;
    int runScriptCommand(uint16_t opcode, const char* fmt, ...) const;

    // Camera, HUD, World, Player, Vehicle & Map RP helpers.
    int32_t getLocalPlayerActorHandle() const;
    bool applySampLoadingScene() const;
    void applyGraphicsQualityPreset(const char* presetName) const;
    bool setCameraPos(float x, float y, float z) const;
    bool setCameraLookAt(float x, float y, float z, int cutStyle = 2) const;
    bool interpolateCameraPos(float fx, float fy, float fz, float tx, float ty, float tz, int timeMs, int cutStyle) const;
    bool interpolateCameraLookAt(float fx, float fy, float fz, float tx, float ty, float tz, int timeMs, int cutStyle) const;
    bool setCameraBehindPlayer() const;
    bool getActiveCamera(GTAVec3& posOut, GTAVec3& lookAtOut) const;
    bool cameraFade(int timeMs, int direction) const;
    bool setDisplayHud(bool show) const;
    bool isHudDrawingEnabled() const;
    bool setDisplayRadar(bool show) const;
    bool setPlayerControllable(bool controllable) const;
    bool setPlayerInterior(int interiorId) const;
    bool setPlayerWantedLevel(int level) const;
    bool setLocalFightingStyle(int style) const;
    bool setLocalWeaponSkill(int skillType, int level) const;
    bool setWidescreenBorders(bool enable) const;
    bool createExplosion(float x, float y, float z, int type) const;
    bool setPlayerHealth(float health) const;
    bool reviveLocalPlayer(float health = 100.0f) const;
    bool restartIfWastedAt(float x, float y, float z, float angleDeg) const;
    bool setPlayerArmour(float armour) const;
    bool setPlayerMoney(int32_t money) const;
    bool givePlayerWeapon(int weaponId, int ammo) const;
    bool resetPlayerWeapons() const;
    int cycleLocalPlayerWeapon() const;
    bool setPlayerSpecialAction(int action) const;
    bool applyPedSpecialAction(void* ped, int action) const;
    bool setPlayerDrunkLevel(int32_t level) const;
    int32_t getPedHandle(void* ped) const;
    bool spectateActorHandle(int32_t actorHandle, int mode = 4) const;
    bool spectateVehicleHandle(int32_t vehHandle, int mode = 3) const;
    bool setWorldTime(int hour, int minute) const;
    bool setWorldWeather(int weatherId) const;
    bool playSound(int soundId, float x, float y, float z) const;
    bool loadSceneAt(float x, float y, float z) const;
    bool applyLocalAnimation(const char* lib, const char* name, float delta,
                             bool loop, bool lockX, bool lockY, bool freeze, int timeMs) const;
    bool clearLocalAnimations() const;
    bool applyPedAnimation(void* ped, const char* lib, const char* name, float delta,
                           bool loop, bool lockX, bool lockY, bool freeze, int timeMs) const;
    bool clearPedAnimations(void* ped) const;
    bool givePedWeapon(void* ped, int weaponId, int ammo = 9999) const;
    bool setLocalPlayerClothes(const char* texName, const char* modelName, int bodyPart) const;
    bool rebuildLocalPlayerModel() const;
    bool loadCustomTextureDatabase(const char* name) const;
    void* getTextureByName(const char* name) const;
    // RenderWare 3D immediate-mode & state helpers (call only from GTA render thread inside RenderScene)
    void rwDefinedState() const;
    void rwRenderStateSet(uint32_t state, void* value) const;
    void* rwIm3DTransform(void* verts, uint32_t numVerts, void* ltm, uint32_t flags) const;
    void rwIm3DRenderPrimitive(uint32_t primType) const;
    void rwIm3DEnd() const;
    // RenderWare Clump/Stream/Image/Raster/Texture/Skin helpers for OutfitSystemIOS
    void* rwStreamOpen(int type, int accessType, const void* data) const;
    int   rwStreamFindChunk(void* stream, uint32_t chunkId, uint32_t* lengthOut, uint32_t* versionOut) const;
    void* rpClumpStreamRead(void* stream) const;
    int   rwStreamClose(void* stream, void* data) const;
    int   rpClumpDestroy(void* clump) const;
    void* rwImageCreate(int width, int height, int depth) const;
    void* rwImageAllocatePixels(void* image) const;
    void* rwImageFindRasterFormat(void* image, int type, int* w, int* h, int* d, int* flags) const;
    int   rwImageDestroy(void* image) const;
    void* rwRasterCreate(int width, int height, int depth, int flags) const;
    void* rwRasterSetFromImage(void* raster, void* image) const;
    int   rwRasterDestroy(void* raster) const;
    void* rwTextureCreate(void* raster) const;
    void* rwTextureSetName(void* tex, const char* name) const;
    int   rwTextureDestroy(void* tex) const;
    void* rpClumpGetSkinHierarchy(void* clump) const;
    void  rpSkinAtomicSetHAnimHierarchy(void* atomic, void* hierarchy) const;
    bool  rpGeometryHasSkin(void* geometry) const;
    void  rpAtomicSetFrame(void* atomic, void* frame) const;
    bool putLocalPlayerInVehicleHandle(int32_t vehHandle, int seatId) const;
    bool removeLocalPlayerFromVehicle(float x, float y, float z) const;
    bool putPedInVehicle(void* ped, void* vehicle, int seatId) const;
    bool removePedFromVehicle(void* ped, float x, float y, float z) const;
    int32_t createScriptPickup(int modelId, int type, float x, float y, float z) const;
    bool destroyScriptPickup(int32_t handle) const;
    int32_t createScriptCheckpoint(int type, float x, float y, float z, float nx, float ny, float nz, float radius) const;
    bool destroyScriptCheckpoint(int32_t handle) const;
    int32_t createScriptMapIcon(float x, float y, float z, int iconId) const;
    bool destroyScriptMapIcon(int32_t handle) const;
    bool suppressSinglePlayerTraffic() const;

private:
    GTAIOSMappedEngine() = default;
    uintptr_t imageBase() const;
    uint32_t imageIndex() const;
    intptr_t imageSlide() const;
    bool checkBytes(uintptr_t rva, const uint8_t* expected, size_t length) const;
    bool checkCString(uintptr_t rva, const char* expected) const;
    bool validateRemotePedLayout() const;
    bool validateVehicleAndObjectLayouts() const;
    bool syncEntityRenderAndSectors(void* entity) const;
};

} // namespace zonaapple
