#pragma once

#include <cstddef>
#include <cstdint>

namespace zonaapple {

// Shared binary protocol with Android Client, PC RealLife.asi, and open.mp rl_weaponskins.inc.
namespace WeaponSkinProtocolIOS {
    static constexpr uint8_t  kPacketId          = 250;
    static constexpr uint16_t kLocalPlayerTarget = 0xFFFF;
    static constexpr uint8_t  kMaxWeaponId       = 47; // 0..46

    static constexpr uint8_t  kSubSetSkin        = 1;
    static constexpr uint8_t  kSubClearWeapon    = 2;
    static constexpr uint8_t  kSubClearAll       = 3;

    static constexpr uint8_t  kFlagCustomModel   = 0x01;
    static constexpr uint8_t  kFlagTexture       = 0x02;
    static constexpr uint8_t  kFlagColor         = 0x04;
    static constexpr uint8_t  kFlagTransform     = 0x08;
} // namespace WeaponSkinProtocolIOS

class WeaponSkinIOS {
public:
    static WeaponSkinIOS& shared();

    void onPacket(const uint8_t* data, size_t length, uint16_t localPlayerId);
    void bindPed(uint16_t playerId, void* ped);
    void unbindPed(void* ped);
    void clearPlayer(uint16_t playerId);
    void clearAll();

    // Called around CPed::Render on GTA's render thread
    void onPedRenderPre(void* ped);
    void onPedRenderPost(void* ped);

private:
    WeaponSkinIOS() = default;
};

} // namespace zonaapple
