#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>
#include "GTAIOSMappedEngine.h"
#include "SampIOSSession.h"

#ifdef __OBJC__
@class UIView;
#endif

namespace zonaapple {

class RealLifeEffectsIOS {
public:
    static RealLifeEffectsIOS& shared();

    // Packet 253 (ZoneDomeProtocol), Packet 252 (KillFxProtocol) & Packet 249 (SongkranFxProtocol)
    void onZoneDomePacket(const uint8_t* data, size_t length);
    void onKillFxPacket(const uint8_t* data, size_t length);
    void onSongkranFxPacket(const uint8_t* data, size_t length);
    void addBulletTracer(float ox, float oy, float oz, float hx, float hy, float hz, uint8_t hitType);
    void clearAll();

    // True 3D depth-tested RenderWare ZoneDome pass (called from GTA RenderScene hook)
    void renderZoneDomes3D();

#ifdef __OBJC__
    // Called on main thread at 60/120 FPS from CADisplayLink
    void renderOverlay(UIView* hostLayer,
                       const GTAVec3& camPos,
                       const GTAVec3& camLook,
                       const std::vector<SampRemoteNameTag>& remoteTags,
                       const GTAVec3& localPos,
                       bool hasLocalPos);
#endif

private:
    RealLifeEffectsIOS() = default;
};

} // namespace zonaapple
