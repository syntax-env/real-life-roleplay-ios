#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace zonaapple {

enum class SampPhase {
    Idle,
    Connecting,
    Authenticated,
    JoinSent,
    InitGameReceived,
    ClassRequested,
    SpawnRequested,
    GameplayActive,
    ConnectionFailed,
    ServerFull,
    Banned,
    InvalidPassword,
    Disconnected,
    Stopped
};

struct SampStatus {
    SampPhase phase = SampPhase::Idle;
    std::string message;
    int ping = 0;
    bool transportConnected = false;
    bool joinSent = false;
    bool initGameReceived = false;
    bool localSpawned = false;
    bool gameplayActive = false;
    uint16_t localPlayerId = 0xFFFF;
    int remotePlayers = 0;
    int vehicles = 0;
    int objects = 0;
};

struct SampChatMessage {
    uint32_t rgbaColor = 0xFFFFFFFF;
    std::string text;
};

struct SampDialog {
    int16_t id = -1;
    uint8_t style = 0; // 0=MSGBOX, 1=INPUT, 2=LIST, 3=PASSWORD, 4=TABLIST, 5=TABLIST_HEADERS
    std::string title;
    std::string button1;
    std::string button2;
    std::string info;
};

struct SampCustomPacket {
    uint8_t packetId = 0; // 220=CEF, 253=ZoneDome, 254=PedClothes
    std::vector<uint8_t> payload;
};

class SampIOSSession {
public:
    using StatusCallback = std::function<void(const SampStatus&)>;
    using ChatCallback = std::function<void(const SampChatMessage&)>;
    using DialogCallback = std::function<void(const SampDialog&)>;
    using CustomPacketCallback = std::function<void(const SampCustomPacket&)>;

    SampIOSSession();
    ~SampIOSSession();

    SampIOSSession(const SampIOSSession&) = delete;
    SampIOSSession& operator=(const SampIOSSession&) = delete;

    void setChatCallback(ChatCallback callback);
    void setDialogCallback(DialogCallback callback);
    void setCustomPacketCallback(CustomPacketCallback callback);

    bool start(const std::string& host,
               unsigned short port,
               const std::string& nickname,
               const std::string& password,
               StatusCallback callback);
    void stop();
    bool running() const;
    SampStatus status() const;

    bool sendChatOrCommand(const std::string& text);
    bool sendDialogResponse(int16_t dialogId,
                            uint8_t buttonId,
                            int16_t listItem,
                            const std::string& inputText);
    bool requestSpawn();
    bool sendRawPacket(const uint8_t* data, size_t length);
    bool sendCefEvent(const std::string& jsonOrPayload);

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zonaapple
