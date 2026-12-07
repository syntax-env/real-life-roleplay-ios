#pragma once

#include <cstddef>
#include <cstdint>

namespace zonaapple {

class PedClothesIOS {
public:
    static PedClothesIOS& shared();

    // Packet 254 (PedClothesProtocol) handler for all 7 sub-IDs (local + remote players).
    void onPacket(const uint8_t* data, size_t length, uint16_t localPlayerId);

    // Track live CPed* -> playerId mapping for CPed::Render material overrides.
    void bindPed(uint16_t playerId, void* ped);
    void unbindPed(void* ped);
    void clearPlayer(uint16_t playerId);
    void clearAll();

    // Called from W^X-safe static hook around CPed::Render (0x00244F54).
    void onPedRenderPre(void* ped);
    void onPedRenderPost(void* ped);
};

} // namespace zonaapple
