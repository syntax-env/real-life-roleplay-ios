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

struct SampScoreboardPlayer {
    uint16_t id = 0;
    std::string name;
    int32_t score = 0;
    int32_t ping = 0;
    uint32_t color = 0xFFFFFFFF;
    bool isLocal = false;
};

struct SampLocalTelemetry {
    bool connected = false;
    bool spawned = false;
    int health = 100;
    int armour = 0;
    int32_t money = 0;
    bool inVehicle = false;
    bool isDriver = false;
    uint16_t vehicleId = 0;
    int vehicleModelId = 0;
    float vehicleHealth = 1000.0f;
    float speedKmh = 0.0f;
    int ping = 0;
    int onlinePlayers = 0;
    std::string serverName;
};

struct SampTextDraw {
    uint16_t id = 0;
    bool visible = false;
    bool selectable = false;
    bool hasBox = false;
    uint8_t align = 1; // 1=left, 2=center, 3=right
    float x = 0.0f;    // 0..640 virtual canvas
    float y = 0.0f;    // 0..480 virtual canvas
    float width = 0.0f;
    float height = 0.0f;
    float letterWidth = 0.4f;
    float letterHeight = 1.0f;
    uint32_t letterColor = 0xFFFFFFFF;
    uint32_t boxColor = 0x00000088;
    std::string text;
};

struct Samp3DTextLabel {
    uint16_t id = 0;
    uint32_t color = 0xFFFFFFFF;
    float x = 0.0f, y = 0.0f, z = 0.0f;
    float distance = 30.0f;
    uint16_t attachedPlayerId = 0xFFFF;
    uint16_t attachedVehicleId = 0xFFFF;
    std::string text;
};

struct SampRemoteNameTag {
    uint16_t playerId = 0;
    std::string name;
    uint32_t color = 0xFFFFFFFF;
    float x = 0.0f, y = 0.0f, z = 0.0f;
    float health = 100.0f;
    float armour = 0.0f;
    std::string chatBubble;
    uint32_t chatBubbleColor = 0xFFFFFFFF;
    float chatBubbleDistance = 30.0f;
};

struct SampKillFeedEntry {
    uint16_t killerId = 0xFFFF;
    uint16_t victimId = 0xFFFF;
    std::string killerName;
    std::string victimName;
    uint8_t reason = 0;
};

struct SampGangZone {
    uint16_t id = 0;
    float minX = 0.0f;
    float minY = 0.0f;
    float maxX = 0.0f;
    float maxY = 0.0f;
    uint32_t color = 0;
    uint32_t flashColor = 0;
    bool flashing = false;
};

class SampIOSSession {
public:
    using StatusCallback = std::function<void(const SampStatus&)>;
    using ChatCallback = std::function<void(const SampChatMessage&)>;
    using DialogCallback = std::function<void(const SampDialog&)>;
    using CustomPacketCallback = std::function<void(const SampCustomPacket&)>;
    using TextDrawCallback = std::function<void(const std::vector<SampTextDraw>&, bool selectMode)>;
    using KillFeedCallback = std::function<void(const SampKillFeedEntry&)>;

    SampIOSSession();
    ~SampIOSSession();

    SampIOSSession(const SampIOSSession&) = delete;
    SampIOSSession& operator=(const SampIOSSession&) = delete;

    void setChatCallback(ChatCallback callback);
    void setDialogCallback(DialogCallback callback);
    void setCustomPacketCallback(CustomPacketCallback callback);
    void setTextDrawCallback(TextDrawCallback callback);
    void setKillFeedCallback(KillFeedCallback callback);

    bool start(const std::string& host,
               unsigned short port,
               const std::string& nickname,
               const std::string& password,
               StatusCallback callback);
    void stop();
    bool running() const;
    SampStatus status() const;
    SampLocalTelemetry telemetry() const;
    std::vector<SampScoreboardPlayer> scoreboardPlayers() const;
    std::vector<Samp3DTextLabel> text3DLabels() const;
    std::vector<SampRemoteNameTag> remoteNameTags() const;
    std::vector<SampGangZone> gangZones() const;

    bool sendChatOrCommand(const std::string& text);
    bool sendDialogResponse(int16_t dialogId,
                            uint8_t buttonId,
                            int16_t listItem,
                            const std::string& inputText);
    bool requestSpawn();
    bool requestScoreboardUpdate();
    bool injectVirtualKeys(uint16_t keys, uint8_t exKey, int durationMs = 260);
    bool requestEnterOrExitNearestVehicle(bool asPassenger = false);
    bool clickTextDraw(uint16_t textDrawId);
    bool cancelSelectTextDraw();
    bool sendRawPacket(const uint8_t* data, size_t length);
    bool sendCefEvent(const std::string& jsonOrPayload);

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace zonaapple
