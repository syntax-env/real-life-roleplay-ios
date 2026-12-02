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

    bool setPedModelIndex(void* ped, unsigned model) const;
    bool changePedModel(void* ped, int model, int flags = 8) const;
    bool setCurrentWeapon(void* ped, int weapon) const;

    bool getEntityPosition(void* entity, GTAVec3& out) const;
    float getEntityHeadingRadians(void* entity) const;
    bool setEntityPosition(void* entity, const GTAVec3& position, bool updateWorld = true) const;
    bool setEntityHeadingRadians(void* entity, float headingRadians, bool updateWorld = true) const;
    bool setEntityTransform(void* entity, const GTAVec3& position, float headingRadians,
                            bool updateWorld = true) const;

    // Runtime multiplayer bridge: remote peds, vehicles (all 11 classes), and world objects.
    void* createRemoteCivilianPed(int model, int pedType, const GTAVec3& position,
                                  float headingRadians) const;
    bool destroyRemoteCivilianPed(void* ped) const;

    void* createVehicle(int modelId, const GTAVec3& position, float headingRadians,
                        int color1 = -1, int color2 = -1, float health = 1000.0f) const;
    bool destroyVehicle(void* vehicle) const;
    bool setVehicleHealth(void* vehicle, float health) const;
    bool setVehicleColors(void* vehicle, int color1, int color2) const;

    void* createWorldObject(int modelId, const GTAVec3& position, float headingRadians) const;
    bool destroyWorldObject(void* object) const;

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
