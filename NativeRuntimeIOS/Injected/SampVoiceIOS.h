#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace zonaapple {

struct VoiceStreamTag {
    uint32_t streamId = 0;
    uint32_t color = 0;        // SampVoice ImU32 ABGR color (0 = hidden tag)
    std::string name;          // Server-assigned stream name, e.g. "Local", "Global"
    bool isLocal = false;
    bool isLocalAtPlayer = false;
    uint32_t targetId = 0;
    float distance = 30.0f;
};

struct ActiveSpeakerInfo {
    uint16_t playerId = 0;
    std::vector<VoiceStreamTag> streams;
};

// Native iOS SampVoice v3.1 client (100% wire-compatible with CyberMor/sampvoice
// PC & Android plugins: 48 kHz mono 100 ms Opus frames, CRC32C VoicePacket,
// RakNet packet 222 control channel, AVAudioEngine playback & mic capture).
class SampVoiceIOS {
public:
    using SendControlFn = std::function<bool(uint16_t packetType, const void* data, uint16_t len)>;
    using StatusFn = std::function<void(const std::string& message)>;

    static constexpr uint8_t  kRaknetPacketId = 222;
    static constexpr uint32_t kSignature      = 0xDeadBeef;
    static constexpr uint8_t  kVersion        = 11;

    static SampVoiceIOS& shared();

    void setSendControlCallback(SendControlFn fn);
    void setStatusCallback(StatusFn fn);

    // Called when SA-MP RakNet session connects/disconnects.
    void onRaknetConnect(const std::string& host, uint16_t gamePort);
    void onRaknetDisconnect();

    // Called when RakNet packet 222 arrives (payload after the 1-byte packet id).
    void onControlPacket(const uint8_t* payload, size_t length);

    // Toggle or set microphone transmit state (sends pressKey/releaseKey control packet).
    void setTalking(bool talking);
    bool isTalking() const;
    bool isConnected() const;
    bool isServerMuted() const;

    // Update listener position (local player) for 3D local stream volume attenuation.
    void updateListenerPosition(float x, float y, float z);
    // Returns SA-MP player IDs currently speaking (within last 600 ms).
    std::vector<uint16_t> activeSpeakers() const;
    // Returns active speakers with their active SampVoice stream tags (name, color, distance).
    std::vector<ActiveSpeakerInfo> activeSpeakerInfos() const;

private:
    SampVoiceIOS();
    ~SampVoiceIOS();
    SampVoiceIOS(const SampVoiceIOS&) = delete;
    SampVoiceIOS& operator=(const SampVoiceIOS&) = delete;

    struct Impl;
    Impl* impl_;
};

} // namespace zonaapple
