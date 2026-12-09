#pragma once

#include <cstdint>

namespace zonaapple {

namespace OutfitProtocolIOS {
constexpr uint8_t kGenderOff    = 0;
constexpr uint8_t kGenderMale   = 1;
constexpr uint8_t kGenderFemale = 2;

constexpr uint8_t kSlotHead       = 0;
constexpr uint8_t kSlotHair       = 1;
constexpr uint8_t kSlotTop        = 2;
constexpr uint8_t kSlotUndershirt = 3;
constexpr uint8_t kSlotLegs       = 4;
constexpr uint8_t kSlotFeet       = 5;
constexpr uint8_t kSlotGlasses    = 6;
constexpr uint8_t kSlotMask       = 7;
constexpr uint8_t kSlotBag        = 8;
constexpr uint8_t kSlotNecklace   = 9;
constexpr uint8_t kSlotCount      = 10;
constexpr uint8_t kTattooCount    = 6;

constexpr uint8_t kMakeupBlush     = 0;
constexpr uint8_t kMakeupEyeshadow = 1;
constexpr uint8_t kMakeupEyebrows  = 2;
constexpr uint8_t kMakeupEyecolor  = 3;
constexpr uint8_t kMakeupLipstick  = 4;
constexpr uint8_t kMakeupBeard     = 5;
constexpr uint8_t kMakeupCount     = 6;
} // namespace OutfitProtocolIOS

struct OutfitSlotValueIOS {
    uint16_t itemId = 0;
    uint8_t colorIdx = 0;
};

struct FaceMakeupLayerIOS {
    uint16_t itemId = 0;
    uint32_t colorRGBA = 0xFFFFFFFFu;
    uint8_t opacity = 255;
};

struct PlayerOutfitStateIOS {
    uint8_t genderMode = 0; // 0=off, 1=male, 2=female
    uint8_t skinTone = 0;   // 0=default, 1=whi, 2=lat, 3=ara, 4=chi, 5=pak, 6=bla
    uint32_t hairColorRGBA = 0xFFFFFFFFu;
    OutfitSlotValueIOS slots[OutfitProtocolIOS::kSlotCount]{};
    uint16_t tattoos[OutfitProtocolIOS::kTattooCount]{};
    FaceMakeupLayerIOS makeup[OutfitProtocolIOS::kMakeupCount]{};

    bool isActive() const {
        return genderMode == OutfitProtocolIOS::kGenderMale ||
               genderMode == OutfitProtocolIOS::kGenderFemale;
    }

    bool hasAnyTattoo() const {
        for (uint8_t i = 0; i < OutfitProtocolIOS::kTattooCount; ++i) {
            if (tattoos[i] != 0) return true;
        }
        return false;
    }

    bool hasAnyMakeup() const {
        for (uint8_t i = 0; i < OutfitProtocolIOS::kMakeupCount; ++i) {
            if (makeup[i].itemId != 0 && makeup[i].opacity > 0) return true;
        }
        return false;
    }
};

class OutfitSystemIOS {
public:
    static OutfitSystemIOS& shared();

    bool ensureCatalogLoaded();
    bool isAvailable();
    bool renderOutfitOnPed(void* ped, const PlayerOutfitStateIOS& outfit);
    void clearCaches();
    void reloadCatalogs();

private:
    OutfitSystemIOS() = default;
};

} // namespace zonaapple
