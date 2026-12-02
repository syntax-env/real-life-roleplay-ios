#include "SampIOSSession.h"

#include <atomic>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

#include "RakClient.h"
#include "BitStream.h"
#include "PacketEnumerations.h"
#include "StringCompressor.h"

#if defined(__APPLE__)
#include <dispatch/dispatch.h>
#include <CoreFoundation/CoreFoundation.h>
#include <pthread.h>
#include "GTAIOSMappedEngine.h"
extern "C" void RLStartOmpCef(const char* host, uint16_t gamePort, int32_t playerId);
extern "C" void RLStopOmpCef(void);
extern "C" void RLShowGameText(const char* text, int durationMs);
extern "C" void RLNotifyServerCameraActive(void);
#endif

void gen_auth_key(char buf[260], char* auth_in);

namespace zonaapple {
namespace {
constexpr int kRpcClientJoin = 25;
constexpr int kRpcServerCommand = 50;
constexpr int kRpcSpawn = 52;
constexpr int kRpcDialogBox = 61;
constexpr int kRpcDialogResponse = 62;
constexpr int kRpcClientMessage = 93;
constexpr int kRpcChat = 101;
constexpr int kRpcRequestClass = 128;
constexpr int kRpcRequestSpawn = 129;
constexpr int kRpcServerJoin = 137;
constexpr int kRpcServerQuit = 138;
constexpr int kRpcInitGame = 139;
constexpr int kRpcWorldPlayerAdd = 32;
constexpr int kRpcCreateObject = 44;
constexpr int kRpcSetObjectPos = 45;
constexpr int kRpcDestroyObject = 47;
constexpr int kRpcWorldVehicleAdd = 164;
constexpr int kRpcWorldVehicleRemove = 165;
constexpr int kRpcWorldPlayerDeath = 166;
constexpr int kRpcWorldPlayerRemove = 163;
constexpr int kRpcSetPlayerSkin = 153;
constexpr int kRpcSetPlayerPos = 12;
constexpr int kRpcSetPlayerFacingAngle = 19;
constexpr int kRpcSetSpawnInfo = 68;
constexpr int kRpcSetArmedWeapon = 67;
// Full RP world, camera, player, vehicle, checkpoint, pickup & UI RPCs
constexpr int kRpcSetPlayerPosFindZ = 13;
constexpr int kRpcSetPlayerHealth = 14;
constexpr int kRpcTogglePlayerControllable = 15;
constexpr int kRpcPlaySound = 16;
constexpr int kRpcGivePlayerMoney = 18;
constexpr int kRpcResetPlayerMoney = 20;
constexpr int kRpcResetPlayerWeapons = 21;
constexpr int kRpcGivePlayerWeapon = 22;
constexpr int kRpcSetPlayerTime = 29;
constexpr int kRpcDisableCheckpoint = 37;
constexpr int kRpcSetRaceCheckpoint = 38;
constexpr int kRpcDisableRaceCheckpoint = 39;
constexpr int kRpcSetPlayerMapIcon = 56;
constexpr int kRpcDestroyPickup = 63;
constexpr int kRpcSetPlayerArmour = 66;
constexpr int kRpcPutPlayerInVehicle = 70;
constexpr int kRpcRemovePlayerFromVehicle = 71;
constexpr int kRpcScrDisplayGameText = 73;
constexpr int kRpcInterpolateCamera = 82;
constexpr int kRpcApplyAnimation = 86;
constexpr int kRpcClearAnimations = 87;
constexpr int kRpcSetWorldTime = 94;
constexpr int kRpcCreatePickup = 95;
constexpr int kRpcSetCheckpoint = 107;
constexpr int kRpcTogglePlayerSpectating = 124;
constexpr int kRpcRemovePlayerMapIcon = 144;
constexpr int kRpcSetVehicleHealth = 147;
constexpr int kRpcSetWeather = 152;
constexpr int kRpcSetPlayerInterior = 156;
constexpr int kRpcSetPlayerCameraPos = 157;
constexpr int kRpcSetPlayerCameraLookAt = 158;
constexpr int kRpcSetVehiclePos = 159;
constexpr int kRpcSetVehicleZAngle = 160;
constexpr int kRpcSetCameraBehindPlayer = 162;
constexpr uint8_t kPktVehicleSync = 200;
constexpr uint8_t kPktCef = 220;
constexpr uint8_t kPktZoneDome = 253;
constexpr uint8_t kPktPedClothes = 254;
constexpr int32_t kSampNetVersionDL = 4062;
constexpr int32_t kSampNetVersion037 = 4057;
constexpr const char* kAuthBS = "E02262CF28BC542486C558D4BE9EFB716592AFAF8B";
constexpr const char* kClientVersionDL = "0.3.DL-R1";
constexpr const char* kClientVersion037 = "0.3.7-R4";
constexpr float kPi = 3.14159265358979323846f;
constexpr uint16_t kInvalidPlayerId = 0xFFFF;

static std::atomic<void*> gActiveImpl{nullptr};

#pragma pack(push, 1)
struct SpawnInfoNet {
    uint8_t team = 0;
    int32_t skin = 0;
    uint8_t unknown = 0;
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
    float rotationDegrees = 0.0f;
    int32_t weapons[3]{};
    int32_t ammo[3]{};
};

struct OnFootSyncRaw {
    uint16_t lrAnalog = 0;
    uint16_t udAnalog = 0;
    uint16_t keys = 0;
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
    float quatW = 1.0f;
    float quatX = 0.0f;
    float quatY = 0.0f;
    float quatZ = 0.0f;
    uint8_t health = 100;
    uint8_t armour = 0;
    uint8_t currentWeapon = 0;
    uint8_t specialAction = 0;
    float moveX = 0.0f;
    float moveY = 0.0f;
    float moveZ = 0.0f;
    float surfX = 0.0f;
    float surfY = 0.0f;
    float surfZ = 0.0f;
    uint16_t surfId = 0;
    uint32_t animation = 0x80000000u;
};
#pragma pack(pop)

static_assert(sizeof(SpawnInfoNet) == 46, "SA-MP spawn info layout changed");
static_assert(sizeof(OnFootSyncRaw) == 68, "SA-MP on-foot layout changed");

static unsigned char packetIdentifier(Packet* packet) {
    if (!packet || !packet->data || packet->length == 0) return 255;
    // RakNetTime in this client is always a 32-bit value. sizeof(unsigned long)
    // is 8 on arm64 iOS and must not be used here.
    if (packet->data[0] == ID_TIMESTAMP && packet->length > 5) return packet->data[5];
    return packet->data[0];
}

static float degreesToRadians(float degrees) {
    return degrees * (kPi / 180.0f);
}

static float quaternionYaw(float w, float x, float y, float z) {
    const float siny = 2.0f * (w * z + x * y);
    const float cosy = 1.0f - 2.0f * (y * y + z * z);
    return std::atan2(siny, cosy);
}

#if defined(__APPLE__)
template <typename F>
static void runOnMainSync(F&& f) {
    if (pthread_main_np() != 0) {
        f();
        return;
    }
    std::function<void()> work(std::forward<F>(f));
    dispatch_sync_f(dispatch_get_main_queue(), &work, [](void* context) {
        (*static_cast<std::function<void()>*>(context))();
    });
}
#endif
} // namespace

struct SampIOSSession::Impl {
    struct RemotePedState {
        uint16_t playerId = kInvalidPlayerId;
        uint8_t team = 0;
        int skin = 0;
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
        float headingRadians = 0.0f;
        uint8_t weapon = 0;
        void* ped = nullptr;
        bool pendingSpawn = true;
        bool pendingModelChange = false;
    };

    struct RemoteVehicleState {
        uint16_t vehicleId = 0;
        int modelId = 411;
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
        float headingRadians = 0.0f;
        int color1 = 0;
        int color2 = 0;
        float health = 1000.0f;
        void* vehicle = nullptr;
        bool pendingSpawn = true;
    };

    struct WorldObjectState {
        uint16_t objectId = 0;
        int modelId = 0;
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
        float headingRadians = 0.0f;
        void* object = nullptr;
        bool pendingSpawn = true;
    };

    struct PlayerDirectoryEntry {
        std::string name;
        uint32_t color = 0xFFFFFFFF;
    };

    struct OutgoingAction {
        enum class Kind { Chat, Command, DialogResponse, RequestSpawn, RawPacket };
        Kind kind = Kind::Chat;
        std::string text;
        std::vector<uint8_t> rawBytes;
        int16_t dialogId = -1;
        uint8_t buttonId = 0;
        int16_t listItem = -1;
    };

    std::atomic<bool> shouldStop{false};
    std::atomic<bool> isRunning{false};
    std::thread worker;
    mutable std::mutex mutex;
    std::mutex outgoingMutex;
    std::vector<OutgoingAction> outgoingQueue;
    SampStatus current;
    StatusCallback callback;
    ChatCallback chatCallback;
    DialogCallback dialogCallback;
    CustomPacketCallback customPacketCallback;
    RakClient* activeClient = nullptr;
    std::string activeHost;
    unsigned short activePort = 7777;
    bool cefStarted = false;
    std::string localNickname;
    int32_t localMoney = 0;
    uint8_t localHealth = 100;
    uint8_t localArmour = 0;
    int32_t activeCheckpointHandle = 0;
    int32_t activeRaceCheckpointHandle = 0;
    std::unordered_map<int32_t, int32_t> scriptPickups; // sampPickupId -> gtaHandle
    std::unordered_map<uint8_t, int32_t> scriptMapIcons; // iconSlot -> gtaHandle

    int rpcInitGame = kRpcInitGame;
    int rpcClientJoin = kRpcClientJoin;
    int rpcServerCommand = kRpcServerCommand;
    int rpcDialogBox = kRpcDialogBox;
    int rpcDialogResponse = kRpcDialogResponse;
    int rpcClientMessage = kRpcClientMessage;
    int rpcChat = kRpcChat;
    int rpcRequestClass = kRpcRequestClass;
    int rpcRequestSpawn = kRpcRequestSpawn;
    int rpcSpawn = kRpcSpawn;
    int rpcWorldPlayerAdd = kRpcWorldPlayerAdd;
    int rpcWorldPlayerRemove = kRpcWorldPlayerRemove;
    int rpcWorldPlayerDeath = kRpcWorldPlayerDeath;
    int rpcWorldVehicleAdd = kRpcWorldVehicleAdd;
    int rpcWorldVehicleRemove = kRpcWorldVehicleRemove;
    int rpcCreateObject = kRpcCreateObject;
    int rpcSetObjectPos = kRpcSetObjectPos;
    int rpcDestroyObject = kRpcDestroyObject;
    int rpcServerJoin = kRpcServerJoin;
    int rpcServerQuit = kRpcServerQuit;
    int rpcSetPlayerSkin = kRpcSetPlayerSkin;
    int rpcSetPlayerPos = kRpcSetPlayerPos;
    int rpcSetPlayerFacingAngle = kRpcSetPlayerFacingAngle;
    int rpcSetSpawnInfo = kRpcSetSpawnInfo;
    int rpcSetArmedWeapon = kRpcSetArmedWeapon;
    int rpcSetPlayerPosFindZ = kRpcSetPlayerPosFindZ;
    int rpcSetPlayerHealth = kRpcSetPlayerHealth;
    int rpcTogglePlayerControllable = kRpcTogglePlayerControllable;
    int rpcPlaySound = kRpcPlaySound;
    int rpcGivePlayerMoney = kRpcGivePlayerMoney;
    int rpcResetPlayerMoney = kRpcResetPlayerMoney;
    int rpcResetPlayerWeapons = kRpcResetPlayerWeapons;
    int rpcGivePlayerWeapon = kRpcGivePlayerWeapon;
    int rpcSetPlayerTime = kRpcSetPlayerTime;
    int rpcDisableCheckpoint = kRpcDisableCheckpoint;
    int rpcSetRaceCheckpoint = kRpcSetRaceCheckpoint;
    int rpcDisableRaceCheckpoint = kRpcDisableRaceCheckpoint;
    int rpcSetPlayerMapIcon = kRpcSetPlayerMapIcon;
    int rpcDestroyPickup = kRpcDestroyPickup;
    int rpcSetPlayerArmour = kRpcSetPlayerArmour;
    int rpcPutPlayerInVehicle = kRpcPutPlayerInVehicle;
    int rpcRemovePlayerFromVehicle = kRpcRemovePlayerFromVehicle;
    int rpcScrDisplayGameText = kRpcScrDisplayGameText;
    int rpcInterpolateCamera = kRpcInterpolateCamera;
    int rpcApplyAnimation = kRpcApplyAnimation;
    int rpcClearAnimations = kRpcClearAnimations;
    int rpcSetWorldTime = kRpcSetWorldTime;
    int rpcCreatePickup = kRpcCreatePickup;
    int rpcSetCheckpoint = kRpcSetCheckpoint;
    int rpcTogglePlayerSpectating = kRpcTogglePlayerSpectating;
    int rpcRemovePlayerMapIcon = kRpcRemovePlayerMapIcon;
    int rpcSetVehicleHealth = kRpcSetVehicleHealth;
    int rpcSetWeather = kRpcSetWeather;
    int rpcSetPlayerInterior = kRpcSetPlayerInterior;
    int rpcSetPlayerCameraPos = kRpcSetPlayerCameraPos;
    int rpcSetPlayerCameraLookAt = kRpcSetPlayerCameraLookAt;
    int rpcSetVehiclePos = kRpcSetVehiclePos;
    int rpcSetVehicleZAngle = kRpcSetVehicleZAngle;
    int rpcSetCameraBehindPlayer = kRpcSetCameraBehindPlayer;

    std::unordered_map<uint16_t, RemotePedState> remotePeds;
    std::unordered_map<uint16_t, RemoteVehicleState> remoteVehicles;
    std::unordered_map<uint16_t, WorldObjectState> worldObjects;
    std::unordered_map<uint16_t, PlayerDirectoryEntry> playerDirectory;
    SpawnInfoNet localSpawnInfo{};
    bool hasLocalSpawnInfo = false;
    bool localSpawnPending = false;
    uint8_t localCurrentWeapon = 0;
    int pendingLocalModel = -1;
    int spawnsAvailable = 0;
    std::chrono::steady_clock::time_point lastLocalSync{};

    void emitChat(uint32_t rgbaColor, std::string text) {
        ChatCallback cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            cb = chatCallback;
        }
        if (cb) cb(SampChatMessage{rgbaColor, std::move(text)});
    }

    void emitDialog(SampDialog dialog) {
        DialogCallback cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            cb = dialogCallback;
        }
        if (cb) cb(dialog);
    }

    void emitCustomPacket(uint8_t packetId, const uint8_t* data, size_t len) {
        CustomPacketCallback cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            cb = customPacketCallback;
        }
        if (cb && data && len > 0) {
            SampCustomPacket pkt;
            pkt.packetId = packetId;
            pkt.payload.assign(data, data + len);
            cb(pkt);
        }
    }

    void publish(SampPhase phase, std::string message, RakClient* client = nullptr) {
        SampStatus snapshot;
        StatusCallback cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            current.phase = phase;
            current.message = std::move(message);
            if (client) {
                current.transportConnected = client->IsConnected();
                current.ping = client->GetLastPing();
            }
            current.remotePlayers = static_cast<int>(remotePeds.size());
            current.vehicles = static_cast<int>(remoteVehicles.size());
            current.objects = static_cast<int>(worldObjects.size());
            snapshot = current;
            cb = callback;
        }
        if (cb) cb(snapshot);
    }

    void updateGameplayStatus(const std::string& message) {
        SampStatus snapshot;
        StatusCallback cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            current.phase = current.localSpawned ? SampPhase::GameplayActive : current.phase;
            current.gameplayActive = current.localSpawned;
            current.remotePlayers = static_cast<int>(remotePeds.size());
            current.vehicles = static_cast<int>(remoteVehicles.size());
            current.objects = static_cast<int>(worldObjects.size());
            current.message = message;
            snapshot = current;
            cb = callback;
        }
        if (cb) cb(snapshot);
    }

    static Impl* active() { return static_cast<Impl*>(gActiveImpl.load()); }
    static void onInitGame(RPCParameters* p) { if (auto* impl = active()) impl->handleInitGame(p); }
    static void onDialogBox(RPCParameters* p) { if (auto* impl = active()) impl->handleDialogBox(p); }
    static void onClientMessage(RPCParameters* p) { if (auto* impl = active()) impl->handleClientMessage(p); }
    static void onChat(RPCParameters* p) { if (auto* impl = active()) impl->handleChat(p); }
    static void onRequestClass(RPCParameters* p) { if (auto* impl = active()) impl->handleRequestClass(p); }
    static void onRequestSpawn(RPCParameters* p) { if (auto* impl = active()) impl->handleRequestSpawn(p); }
    static void onWorldPlayerAdd(RPCParameters* p) { if (auto* impl = active()) impl->handleWorldPlayerAdd(p); }
    static void onWorldPlayerRemove(RPCParameters* p) { if (auto* impl = active()) impl->handleWorldPlayerRemove(p); }
    static void onWorldPlayerDeath(RPCParameters* p) { if (auto* impl = active()) impl->handleWorldPlayerRemove(p); }
    static void onWorldVehicleAdd(RPCParameters* p) { if (auto* impl = active()) impl->handleWorldVehicleAdd(p); }
    static void onWorldVehicleRemove(RPCParameters* p) { if (auto* impl = active()) impl->handleWorldVehicleRemove(p); }
    static void onCreateObject(RPCParameters* p) { if (auto* impl = active()) impl->handleCreateObject(p); }
    static void onSetObjectPos(RPCParameters* p) { if (auto* impl = active()) impl->handleSetObjectPos(p); }
    static void onDestroyObject(RPCParameters* p) { if (auto* impl = active()) impl->handleDestroyObject(p); }
    static void onServerJoin(RPCParameters* p) { if (auto* impl = active()) impl->handleServerJoin(p); }
    static void onServerQuit(RPCParameters* p) { if (auto* impl = active()) impl->handleServerQuit(p); }
    static void onSetPlayerSkin(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerSkin(p); }
    static void onSetPlayerPos(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerPos(p); }
    static void onSetPlayerFacingAngle(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerFacingAngle(p); }
    static void onSetSpawnInfo(RPCParameters* p) { if (auto* impl = active()) impl->handleSetSpawnInfo(p); }
    static void onSetArmedWeapon(RPCParameters* p) { if (auto* impl = active()) impl->handleSetArmedWeapon(p); }
    static void onSetPlayerPosFindZ(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerPosFindZ(p); }
    static void onSetPlayerHealth(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerHealth(p); }
    static void onTogglePlayerControllable(RPCParameters* p) { if (auto* impl = active()) impl->handleTogglePlayerControllable(p); }
    static void onPlaySound(RPCParameters* p) { if (auto* impl = active()) impl->handlePlaySound(p); }
    static void onGivePlayerMoney(RPCParameters* p) { if (auto* impl = active()) impl->handleGivePlayerMoney(p); }
    static void onResetPlayerMoney(RPCParameters* p) { if (auto* impl = active()) impl->handleResetPlayerMoney(p); }
    static void onResetPlayerWeapons(RPCParameters* p) { if (auto* impl = active()) impl->handleResetPlayerWeapons(p); }
    static void onGivePlayerWeapon(RPCParameters* p) { if (auto* impl = active()) impl->handleGivePlayerWeapon(p); }
    static void onSetPlayerTime(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerTime(p); }
    static void onDisableCheckpoint(RPCParameters* p) { if (auto* impl = active()) impl->handleDisableCheckpoint(p); }
    static void onSetRaceCheckpoint(RPCParameters* p) { if (auto* impl = active()) impl->handleSetRaceCheckpoint(p); }
    static void onDisableRaceCheckpoint(RPCParameters* p) { if (auto* impl = active()) impl->handleDisableRaceCheckpoint(p); }
    static void onSetPlayerMapIcon(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerMapIcon(p); }
    static void onDestroyPickup(RPCParameters* p) { if (auto* impl = active()) impl->handleDestroyPickup(p); }
    static void onSetPlayerArmour(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerArmour(p); }
    static void onPutPlayerInVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handlePutPlayerInVehicle(p); }
    static void onRemovePlayerFromVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handleRemovePlayerFromVehicle(p); }
    static void onScrDisplayGameText(RPCParameters* p) { if (auto* impl = active()) impl->handleScrDisplayGameText(p); }
    static void onInterpolateCamera(RPCParameters* p) { if (auto* impl = active()) impl->handleInterpolateCamera(p); }
    static void onApplyAnimation(RPCParameters* p) { if (auto* impl = active()) impl->handleApplyAnimation(p); }
    static void onClearAnimations(RPCParameters* p) { if (auto* impl = active()) impl->handleClearAnimations(p); }
    static void onSetWorldTime(RPCParameters* p) { if (auto* impl = active()) impl->handleSetWorldTime(p); }
    static void onCreatePickup(RPCParameters* p) { if (auto* impl = active()) impl->handleCreatePickup(p); }
    static void onSetCheckpoint(RPCParameters* p) { if (auto* impl = active()) impl->handleSetCheckpoint(p); }
    static void onTogglePlayerSpectating(RPCParameters* p) { if (auto* impl = active()) impl->handleTogglePlayerSpectating(p); }
    static void onRemovePlayerMapIcon(RPCParameters* p) { if (auto* impl = active()) impl->handleRemovePlayerMapIcon(p); }
    static void onSetVehicleHealth(RPCParameters* p) { if (auto* impl = active()) impl->handleSetVehicleHealth(p); }
    static void onSetWeather(RPCParameters* p) { if (auto* impl = active()) impl->handleSetWeather(p); }
    static void onSetPlayerInterior(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerInterior(p); }
    static void onSetPlayerCameraPos(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerCameraPos(p); }
    static void onSetPlayerCameraLookAt(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerCameraLookAt(p); }
    static void onSetVehiclePos(RPCParameters* p) { if (auto* impl = active()) impl->handleSetVehiclePos(p); }
    static void onSetVehicleZAngle(RPCParameters* p) { if (auto* impl = active()) impl->handleSetVehicleZAngle(p); }
    static void onSetCameraBehindPlayer(RPCParameters* p) { if (auto* impl = active()) impl->handleSetCameraBehindPlayer(p); }

    void registerGameplayRPCs(RakClient& client) {
        client.RegisterAsRemoteProcedureCall(&rpcInitGame, &Impl::onInitGame);
        client.RegisterAsRemoteProcedureCall(&rpcDialogBox, &Impl::onDialogBox);
        client.RegisterAsRemoteProcedureCall(&rpcClientMessage, &Impl::onClientMessage);
        client.RegisterAsRemoteProcedureCall(&rpcChat, &Impl::onChat);
        client.RegisterAsRemoteProcedureCall(&rpcRequestClass, &Impl::onRequestClass);
        client.RegisterAsRemoteProcedureCall(&rpcRequestSpawn, &Impl::onRequestSpawn);
        client.RegisterAsRemoteProcedureCall(&rpcWorldPlayerAdd, &Impl::onWorldPlayerAdd);
        client.RegisterAsRemoteProcedureCall(&rpcWorldPlayerRemove, &Impl::onWorldPlayerRemove);
        client.RegisterAsRemoteProcedureCall(&rpcWorldPlayerDeath, &Impl::onWorldPlayerDeath);
        client.RegisterAsRemoteProcedureCall(&rpcWorldVehicleAdd, &Impl::onWorldVehicleAdd);
        client.RegisterAsRemoteProcedureCall(&rpcWorldVehicleRemove, &Impl::onWorldVehicleRemove);
        client.RegisterAsRemoteProcedureCall(&rpcCreateObject, &Impl::onCreateObject);
        client.RegisterAsRemoteProcedureCall(&rpcSetObjectPos, &Impl::onSetObjectPos);
        client.RegisterAsRemoteProcedureCall(&rpcDestroyObject, &Impl::onDestroyObject);
        client.RegisterAsRemoteProcedureCall(&rpcServerJoin, &Impl::onServerJoin);
        client.RegisterAsRemoteProcedureCall(&rpcServerQuit, &Impl::onServerQuit);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerSkin, &Impl::onSetPlayerSkin);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerPos, &Impl::onSetPlayerPos);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerFacingAngle, &Impl::onSetPlayerFacingAngle);
        client.RegisterAsRemoteProcedureCall(&rpcSetSpawnInfo, &Impl::onSetSpawnInfo);
        client.RegisterAsRemoteProcedureCall(&rpcSetArmedWeapon, &Impl::onSetArmedWeapon);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerPosFindZ, &Impl::onSetPlayerPosFindZ);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerHealth, &Impl::onSetPlayerHealth);
        client.RegisterAsRemoteProcedureCall(&rpcTogglePlayerControllable, &Impl::onTogglePlayerControllable);
        client.RegisterAsRemoteProcedureCall(&rpcPlaySound, &Impl::onPlaySound);
        client.RegisterAsRemoteProcedureCall(&rpcGivePlayerMoney, &Impl::onGivePlayerMoney);
        client.RegisterAsRemoteProcedureCall(&rpcResetPlayerMoney, &Impl::onResetPlayerMoney);
        client.RegisterAsRemoteProcedureCall(&rpcResetPlayerWeapons, &Impl::onResetPlayerWeapons);
        client.RegisterAsRemoteProcedureCall(&rpcGivePlayerWeapon, &Impl::onGivePlayerWeapon);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerTime, &Impl::onSetPlayerTime);
        client.RegisterAsRemoteProcedureCall(&rpcDisableCheckpoint, &Impl::onDisableCheckpoint);
        client.RegisterAsRemoteProcedureCall(&rpcSetRaceCheckpoint, &Impl::onSetRaceCheckpoint);
        client.RegisterAsRemoteProcedureCall(&rpcDisableRaceCheckpoint, &Impl::onDisableRaceCheckpoint);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerMapIcon, &Impl::onSetPlayerMapIcon);
        client.RegisterAsRemoteProcedureCall(&rpcDestroyPickup, &Impl::onDestroyPickup);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerArmour, &Impl::onSetPlayerArmour);
        client.RegisterAsRemoteProcedureCall(&rpcPutPlayerInVehicle, &Impl::onPutPlayerInVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcRemovePlayerFromVehicle, &Impl::onRemovePlayerFromVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcScrDisplayGameText, &Impl::onScrDisplayGameText);
        client.RegisterAsRemoteProcedureCall(&rpcInterpolateCamera, &Impl::onInterpolateCamera);
        client.RegisterAsRemoteProcedureCall(&rpcApplyAnimation, &Impl::onApplyAnimation);
        client.RegisterAsRemoteProcedureCall(&rpcClearAnimations, &Impl::onClearAnimations);
        client.RegisterAsRemoteProcedureCall(&rpcSetWorldTime, &Impl::onSetWorldTime);
        client.RegisterAsRemoteProcedureCall(&rpcCreatePickup, &Impl::onCreatePickup);
        client.RegisterAsRemoteProcedureCall(&rpcSetCheckpoint, &Impl::onSetCheckpoint);
        client.RegisterAsRemoteProcedureCall(&rpcTogglePlayerSpectating, &Impl::onTogglePlayerSpectating);
        client.RegisterAsRemoteProcedureCall(&rpcRemovePlayerMapIcon, &Impl::onRemovePlayerMapIcon);
        client.RegisterAsRemoteProcedureCall(&rpcSetVehicleHealth, &Impl::onSetVehicleHealth);
        client.RegisterAsRemoteProcedureCall(&rpcSetWeather, &Impl::onSetWeather);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerInterior, &Impl::onSetPlayerInterior);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerCameraPos, &Impl::onSetPlayerCameraPos);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerCameraLookAt, &Impl::onSetPlayerCameraLookAt);
        client.RegisterAsRemoteProcedureCall(&rpcSetVehiclePos, &Impl::onSetVehiclePos);
        client.RegisterAsRemoteProcedureCall(&rpcSetVehicleZAngle, &Impl::onSetVehicleZAngle);
        client.RegisterAsRemoteProcedureCall(&rpcSetCameraBehindPlayer, &Impl::onSetCameraBehindPlayer);
    }

    void unregisterGameplayRPCs(RakClient& client) {
        client.UnregisterAsRemoteProcedureCall(&rpcInitGame);
        client.UnregisterAsRemoteProcedureCall(&rpcDialogBox);
        client.UnregisterAsRemoteProcedureCall(&rpcClientMessage);
        client.UnregisterAsRemoteProcedureCall(&rpcChat);
        client.UnregisterAsRemoteProcedureCall(&rpcRequestClass);
        client.UnregisterAsRemoteProcedureCall(&rpcRequestSpawn);
        client.UnregisterAsRemoteProcedureCall(&rpcWorldPlayerAdd);
        client.UnregisterAsRemoteProcedureCall(&rpcWorldPlayerRemove);
        client.UnregisterAsRemoteProcedureCall(&rpcWorldPlayerDeath);
        client.UnregisterAsRemoteProcedureCall(&rpcWorldVehicleAdd);
        client.UnregisterAsRemoteProcedureCall(&rpcWorldVehicleRemove);
        client.UnregisterAsRemoteProcedureCall(&rpcCreateObject);
        client.UnregisterAsRemoteProcedureCall(&rpcSetObjectPos);
        client.UnregisterAsRemoteProcedureCall(&rpcDestroyObject);
        client.UnregisterAsRemoteProcedureCall(&rpcServerJoin);
        client.UnregisterAsRemoteProcedureCall(&rpcServerQuit);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerSkin);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerPos);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerFacingAngle);
        client.UnregisterAsRemoteProcedureCall(&rpcSetSpawnInfo);
        client.UnregisterAsRemoteProcedureCall(&rpcSetArmedWeapon);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerPosFindZ);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerHealth);
        client.UnregisterAsRemoteProcedureCall(&rpcTogglePlayerControllable);
        client.UnregisterAsRemoteProcedureCall(&rpcPlaySound);
        client.UnregisterAsRemoteProcedureCall(&rpcGivePlayerMoney);
        client.UnregisterAsRemoteProcedureCall(&rpcResetPlayerMoney);
        client.UnregisterAsRemoteProcedureCall(&rpcResetPlayerWeapons);
        client.UnregisterAsRemoteProcedureCall(&rpcGivePlayerWeapon);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerTime);
        client.UnregisterAsRemoteProcedureCall(&rpcDisableCheckpoint);
        client.UnregisterAsRemoteProcedureCall(&rpcSetRaceCheckpoint);
        client.UnregisterAsRemoteProcedureCall(&rpcDisableRaceCheckpoint);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerMapIcon);
        client.UnregisterAsRemoteProcedureCall(&rpcDestroyPickup);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerArmour);
        client.UnregisterAsRemoteProcedureCall(&rpcPutPlayerInVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcRemovePlayerFromVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcScrDisplayGameText);
        client.UnregisterAsRemoteProcedureCall(&rpcInterpolateCamera);
        client.UnregisterAsRemoteProcedureCall(&rpcApplyAnimation);
        client.UnregisterAsRemoteProcedureCall(&rpcClearAnimations);
        client.UnregisterAsRemoteProcedureCall(&rpcSetWorldTime);
        client.UnregisterAsRemoteProcedureCall(&rpcCreatePickup);
        client.UnregisterAsRemoteProcedureCall(&rpcSetCheckpoint);
        client.UnregisterAsRemoteProcedureCall(&rpcTogglePlayerSpectating);
        client.UnregisterAsRemoteProcedureCall(&rpcRemovePlayerMapIcon);
        client.UnregisterAsRemoteProcedureCall(&rpcSetVehicleHealth);
        client.UnregisterAsRemoteProcedureCall(&rpcSetWeather);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerInterior);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerCameraPos);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerCameraLookAt);
        client.UnregisterAsRemoteProcedureCall(&rpcSetVehiclePos);
        client.UnregisterAsRemoteProcedureCall(&rpcSetVehicleZAngle);
        client.UnregisterAsRemoteProcedureCall(&rpcSetCameraBehindPlayer);
    }

    bool sendRequestClass(int classIndex) {
        if (!activeClient) return false;
        RakNet::BitStream bs;
        bs.Write(static_cast<int32_t>(classIndex));
        const bool ok = activeClient->RPC(&rpcRequestClass, &bs, HIGH_PRIORITY, RELIABLE, 0,
                                          false, UNASSIGNED_NETWORK_ID, nullptr);
        if (ok) publish(SampPhase::ClassRequested, "InitGame OK; requested initial class from server.", activeClient);
        return ok;
    }

    bool sendRequestSpawn() {
        if (!activeClient) return false;
        RakNet::BitStream bs;
        const bool ok = activeClient->RPC(&rpcRequestSpawn, &bs, HIGH_PRIORITY, RELIABLE, 0,
                                          false, UNASSIGNED_NETWORK_ID, nullptr);
        if (ok) publish(SampPhase::SpawnRequested, "Class accepted; requesting local player spawn.", activeClient);
        return ok;
    }

    void pumpOutgoing(RakClient& client) {
        std::vector<OutgoingAction> batch;
        {
            std::lock_guard<std::mutex> lock(outgoingMutex);
            if (outgoingQueue.empty()) return;
            batch.swap(outgoingQueue);
        }

        for (const auto& action : batch) {
            if (action.kind == OutgoingAction::Kind::Command) {
                const auto len = static_cast<int32_t>(std::min<size_t>(144, action.text.size()));
                if (len <= 0) continue;
                RakNet::BitStream bs;
                bs.Write(len);
                bs.Write(action.text.data(), len);
                client.RPC(&rpcServerCommand, &bs, HIGH_PRIORITY, RELIABLE, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            } else if (action.kind == OutgoingAction::Kind::Chat) {
                const auto len = static_cast<uint8_t>(std::min<size_t>(144, action.text.size()));
                if (len == 0) continue;
                RakNet::BitStream bs;
                bs.Write(len);
                bs.Write(action.text.data(), len);
                client.RPC(&rpcChat, &bs, HIGH_PRIORITY, RELIABLE, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            } else if (action.kind == OutgoingAction::Kind::DialogResponse) {
                const auto len = static_cast<uint8_t>(std::min<size_t>(128, action.text.size()));
                RakNet::BitStream bs;
                bs.Write(action.dialogId);
                bs.Write(action.buttonId);
                bs.Write(action.listItem);
                bs.Write(len);
                if (len > 0) bs.Write(action.text.data(), len);
                client.RPC(&rpcDialogResponse, &bs, HIGH_PRIORITY, RELIABLE_ORDERED, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            } else if (action.kind == OutgoingAction::Kind::RequestSpawn) {
                sendRequestSpawn();
            } else if (action.kind == OutgoingAction::Kind::RawPacket && !action.rawBytes.empty()) {
                RakNet::BitStream bs;
                bs.Write(reinterpret_cast<const char*>(action.rawBytes.data()),
                         static_cast<unsigned int>(action.rawBytes.size()));
                client.Send(&bs, HIGH_PRIORITY, RELIABLE_ORDERED, 0);
            }
        }
    }

    void handleDialogBox(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData <= 0) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);

        SampDialog dialog{};
        uint8_t len = 0;
        char titleBuf[257] = {};
        char btn1Buf[257] = {};
        char btn2Buf[257] = {};
        char infoBuf[4097] = {};

        if (!bs.Read(dialog.id) || !bs.Read(dialog.style)) return;

        if (!bs.Read(len)) return;
        if (len > 0 && !bs.Read(titleBuf, len)) return;
        titleBuf[len] = '\0';
        dialog.title = titleBuf;

        len = 0;
        if (!bs.Read(len)) return;
        if (len > 0 && !bs.Read(btn1Buf, len)) return;
        btn1Buf[len] = '\0';
        dialog.button1 = btn1Buf;

        len = 0;
        if (!bs.Read(len)) return;
        if (len > 0 && !bs.Read(btn2Buf, len)) return;
        btn2Buf[len] = '\0';
        dialog.button2 = btn2Buf;

        if (auto* sc = StringCompressor::Instance()) {
            sc->DecodeString(infoBuf, 4096, &bs);
        }
        infoBuf[4096] = '\0';
        dialog.info = infoBuf;

        emitDialog(std::move(dialog));
    }

    void handleClientMessage(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData <= 0) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);

        uint32_t color = 0xFFFFFFFF;
        uint32_t strLen = 0;
        if (!bs.Read(color) || !bs.Read(strLen) || strLen > 255) return;

        char msgBuf[256] = {};
        if (strLen > 0 && !bs.Read(msgBuf, static_cast<int>(strLen))) return;
        msgBuf[strLen] = '\0';
        emitChat(color, msgBuf);
    }

    void handleChat(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData <= 0) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);

        uint16_t playerId = kInvalidPlayerId;
        uint8_t msgLen = 0;
        if (!bs.Read(playerId) || !bs.Read(msgLen)) return;

        char msgBuf[256] = {};
        if (msgLen > 0 && !bs.Read(msgBuf, msgLen)) return;
        msgBuf[msgLen] = '\0';

        uint16_t localId = kInvalidPlayerId;
        {
            std::lock_guard<std::mutex> lock(mutex);
            localId = current.localPlayerId;
        }

        std::string senderName;
        uint32_t senderColor = 0xFFFFFFFF;
        if (playerId == localId) {
            senderName = localNickname.empty() ? "You" : localNickname;
        } else {
            auto it = playerDirectory.find(playerId);
            if (it != playerDirectory.end() && !it->second.name.empty()) {
                senderName = it->second.name;
                if (it->second.color != 0) senderColor = it->second.color;
            } else {
                senderName = "Player_" + std::to_string(playerId);
            }
        }

        std::string line = senderName + "[" + std::to_string(playerId) + "]: {FFFFFF}" + msgBuf;
        emitChat(senderColor, std::move(line));
    }

    void handleServerJoin(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData <= 0) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);

        uint16_t playerId = kInvalidPlayerId;
        uint32_t color = 0xFFFFFFFF;
        uint8_t isNpc = 0;
        uint8_t nameLen = 0;
        if (!bs.Read(playerId) || !bs.Read(color) || !bs.Read(isNpc) || !bs.Read(nameLen)) return;
        if (nameLen > 24) return;

        char nameBuf[32] = {};
        if (nameLen > 0 && !bs.Read(nameBuf, nameLen)) return;
        nameBuf[nameLen] = '\0';
        playerDirectory[playerId] = PlayerDirectoryEntry{nameBuf, color};
    }

    void handleInitGame(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData <= 0) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);

        bool zoneNames = false, useCJWalk = false, allowWeapons = false, limitChat = false;
        bool stuntBonus = false, disableEnterExits = false, nameTagLOS = false, manualVeh = false;
        float globalChatRadius = 0.0f, nameTagDistance = 0.0f;
        int32_t spawns = 0;
        uint16_t localId = kInvalidPlayerId;

        const bool parsed = bs.ReadCompressed(zoneNames) &&
            bs.ReadCompressed(useCJWalk) &&
            bs.ReadCompressed(allowWeapons) &&
            bs.ReadCompressed(limitChat) &&
            bs.Read(globalChatRadius) &&
            bs.ReadCompressed(stuntBonus) &&
            bs.Read(nameTagDistance) &&
            bs.ReadCompressed(disableEnterExits) &&
            bs.ReadCompressed(nameTagLOS) &&
            bs.ReadCompressed(manualVeh) &&
            bs.Read(spawns) &&
            bs.Read(localId);

        std::string serverHostName;
        uint8_t initHour = 12, initWeather = 1;
        bool hasWorldMeta = false;
        if (parsed) {
            bool showNameTags = false, lanMode = false, instagib = false;
            int32_t showMarkers = 0, deathDrop = 0;
            int32_t onFootRate = 0, inCarRate = 0, firingRate = 0, sendMult = 0, lagComp = 0;
            uint8_t hour = 0, weather = 0, hostLen = 0;
            float gravity = 0.0f;
            if (bs.ReadCompressed(showNameTags) &&
                bs.Read(showMarkers) &&
                bs.Read(hour) &&
                bs.Read(weather) &&
                bs.Read(gravity) &&
                bs.ReadCompressed(lanMode) &&
                bs.Read(deathDrop) &&
                bs.ReadCompressed(instagib) &&
                bs.Read(onFootRate) &&
                bs.Read(inCarRate) &&
                bs.Read(firingRate) &&
                bs.Read(sendMult) &&
                bs.Read(lagComp) &&
                bs.Read(hostLen) && hostLen > 0) {
                initHour = hour;
                initWeather = weather;
                hasWorldMeta = true;
                char hostBuf[257] = {};
                if (bs.Read(hostBuf, hostLen)) {
                    hostBuf[hostLen] = '\0';
                    serverHostName = hostBuf;
                }
            }
        }

        {
            std::lock_guard<std::mutex> lock(mutex);
            current.phase = SampPhase::InitGameReceived;
            current.initGameReceived = true;
            current.transportConnected = true;
            current.localPlayerId = parsed ? localId : kInvalidPlayerId;
            current.message = parsed
                ? "InitGame received; preparing spawn, chat & dialogs."
                : "InitGame received, but payload prefix could not be parsed.";
            spawnsAvailable = parsed ? spawns : 0;
        }
#if defined(__APPLE__)
        if (hasWorldMeta) {
            runOnMainSync([initHour, initWeather] {
                auto& engine = GTAIOSMappedEngine::shared();
                engine.setWorldTime(static_cast<int>(initHour), 0);
                engine.setWorldWeather(static_cast<int>(initWeather));
            });
        }
        // Start Aurora CEF AFTER InitGame so omp-server's OnPlayerConnect has 100% registered our localId!
        if (!cefStarted && !activeHost.empty() && parsed && localId != kInvalidPlayerId) {
            cefStarted = true;
            RLStartOmpCef(activeHost.c_str(), activePort, static_cast<int32_t>(localId));
        }
#endif
        publish(SampPhase::InitGameReceived,
                parsed ? "InitGame received; starting SA-MP spawn flow." : "InitGame received; unrecognized payload.",
                activeClient);
        if (!serverHostName.empty()) {
            emitChat(0xA9C4E4FF, "Connected to {FFFFFF}" + serverHostName);
        } else {
            emitChat(0xA9C4E4FF, "Connected to SA-MP server.");
        }
        if (parsed && spawns > 0) sendRequestClass(0);
    }

    void handleRequestClass(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t outcome = 0;
        SpawnInfoNet info{};
        bool ok = bs.Read(outcome);
        ok = ok && bs.Read(info.team) && bs.Read(info.skin) && bs.Read(info.unknown) &&
             bs.Read(info.x) && bs.Read(info.y) && bs.Read(info.z) && bs.Read(info.rotationDegrees);
        for (int i = 0; ok && i < 3; ++i) ok = bs.Read(info.weapons[i]);
        for (int i = 0; ok && i < 3; ++i) ok = bs.Read(info.ammo[i]);
        if (!ok || outcome == 0) {
            publish(SampPhase::InitGameReceived, "Server declined class 0; waiting for gamemode login/spawn flow.", activeClient);
            return;
        }
        localSpawnInfo = info;
        hasLocalSpawnInfo = true;
        sendRequestSpawn();
    }

    void handleRequestSpawn(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t outcome = 0;
        if (!bs.Read(outcome) || outcome == 0 || !hasLocalSpawnInfo) {
            publish(SampPhase::InitGameReceived, "Waiting for server to allow spawn (complete login/dialog if open).", activeClient);
            return;
        }
        localSpawnPending = true;
        pumpLocalSpawn();
    }

    void handleWorldPlayerAdd(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        RemotePedState state{};
        uint32_t color = 0;
        uint8_t fightingStyle = 0;
        std::array<uint16_t, 11> skill{};
        float rotationDegrees = 0.0f;
        bool ok = bs.Read(state.playerId) && bs.Read(state.team) && bs.Read(state.skin) &&
                  bs.Read(state.x) && bs.Read(state.y) && bs.Read(state.z) && bs.Read(rotationDegrees) &&
                  bs.Read(color) && bs.Read(fightingStyle) &&
                  bs.Read(reinterpret_cast<char*>(skill.data()), static_cast<int>(skill.size() * sizeof(uint16_t)));
        if (!ok || state.playerId == kInvalidPlayerId) return;
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (state.playerId == current.localPlayerId) return;
        }
        state.headingRadians = degreesToRadians(rotationDegrees);
        state.pendingSpawn = true;

        auto old = remotePeds.find(state.playerId);
        if (old != remotePeds.end()) {
#if defined(__APPLE__)
            if (old->second.ped) {
                void* ped = old->second.ped;
                runOnMainSync([ped] { GTAIOSMappedEngine::shared().destroyRemoteCivilianPed(ped); });
            }
#endif
            remotePeds.erase(old);
        }
        remotePeds[state.playerId] = state;
        pumpRemoteSpawns();
    }

    void handleWorldPlayerRemove(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        if (!bs.Read(playerId)) return;
        removeRemotePlayer(playerId);
    }

    void handleServerQuit(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        uint8_t reason = 0;
        if (!bs.Read(playerId)) return;
        bs.Read(reason);
        playerDirectory.erase(playerId);
        removeRemotePlayer(playerId);
    }

    void handleSetPlayerSkin(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t playerId = -1, model = -1;
        if (!bs.Read(playerId) || !bs.Read(model) || model < 0 || model > 311) return;
#if defined(__APPLE__)
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        if (playerId == static_cast<int32_t>(localId)) {
            pendingLocalModel = model;
            return;
        }
        auto it = remotePeds.find(static_cast<uint16_t>(playerId));
        if (it != remotePeds.end()) {
            it->second.skin = model;
            it->second.pendingModelChange = it->second.ped != nullptr;
        }
#else
        (void)playerId; (void)model;
#endif
    }

    void handleSetSpawnInfo(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData < static_cast<int>(sizeof(SpawnInfoNet) * 8)) return;
        SpawnInfoNet info{};
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        if (!bs.Read(reinterpret_cast<char*>(&info), static_cast<int>(sizeof(info)))) return;
        if (info.skin < 0 || info.skin > 311 || !std::isfinite(info.x) || !std::isfinite(info.y) ||
            !std::isfinite(info.z) || !std::isfinite(info.rotationDegrees)) return;
        localSpawnInfo = info;
        hasLocalSpawnInfo = true;
    }

    void handleSetArmedWeapon(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint32_t weapon = 0;
        if (!bs.Read(weapon) || weapon > 46) return;
        localCurrentWeapon = static_cast<uint8_t>(weapon);
#if defined(__APPLE__)
        runOnMainSync([weapon] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (void* ped = engine.findPlayerPed(-1)) engine.setCurrentWeapon(ped, static_cast<int>(weapon));
        });
#endif
    }

    void handleSetPlayerPos(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float x = 0, y = 0, z = 0;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
#if defined(__APPLE__)
        runOnMainSync([x, y, z] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (void* ped = engine.findPlayerPed(-1)) engine.setEntityPosition(ped, {x, y, z}, true);
        });
#endif
    }

    void handleSetPlayerFacingAngle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float degrees = 0.0f;
        if (!bs.Read(degrees)) return;
#if defined(__APPLE__)
        const float radians = degreesToRadians(degrees);
        runOnMainSync([radians] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (void* ped = engine.findPlayerPed(-1)) engine.setEntityHeadingRadians(ped, radians, true);
        });
#endif
    }

    void handleSetPlayerPosFindZ(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float x = 0, y = 0, z = 0;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
#if defined(__APPLE__)
        runOnMainSync([x, y, z] {
            auto& engine = GTAIOSMappedEngine::shared();
            engine.loadSceneAt(x, y, z);
            if (void* ped = engine.findPlayerPed(-1)) engine.setEntityPosition(ped, {x, y, z + 0.5f}, true);
        });
#endif
    }

    void handleSetPlayerHealth(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float hp = 100.0f;
        if (!bs.Read(hp) || !std::isfinite(hp)) return;
        localHealth = static_cast<uint8_t>(std::max(0.0f, std::min(255.0f, hp)));
#if defined(__APPLE__)
        runOnMainSync([hp] { GTAIOSMappedEngine::shared().setPlayerHealth(hp); });
#endif
    }

    void handleSetPlayerArmour(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float ar = 0.0f;
        if (!bs.Read(ar) || !std::isfinite(ar)) return;
        localArmour = static_cast<uint8_t>(std::max(0.0f, std::min(255.0f, ar)));
#if defined(__APPLE__)
        runOnMainSync([ar] { GTAIOSMappedEngine::shared().setPlayerArmour(ar); });
#endif
    }

    void handleTogglePlayerControllable(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t controllable = 1;
        if (!bs.Read(controllable)) return;
#if defined(__APPLE__)
        runOnMainSync([controllable] {
            GTAIOSMappedEngine::shared().setPlayerControllable(controllable != 0);
        });
#endif
    }

    void handlePlaySound(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t soundId = 0;
        float x = 0, y = 0, z = 0;
        if (!bs.Read(soundId) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
#if defined(__APPLE__)
        runOnMainSync([soundId, x, y, z] {
            GTAIOSMappedEngine::shared().playSound(soundId, x, y, z);
        });
#endif
    }

    void handleGivePlayerMoney(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t delta = 0;
        if (!bs.Read(delta)) return;
        localMoney += delta;
        const int32_t total = localMoney;
#if defined(__APPLE__)
        runOnMainSync([total] { GTAIOSMappedEngine::shared().setPlayerMoney(total); });
#endif
    }

    void handleResetPlayerMoney(RPCParameters* params) {
        (void)params;
        localMoney = 0;
#if defined(__APPLE__)
        runOnMainSync([] { GTAIOSMappedEngine::shared().setPlayerMoney(0); });
#endif
    }

    void handleGivePlayerWeapon(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t weaponId = 0, ammo = 0;
        if (!bs.Read(weaponId) || !bs.Read(ammo) || weaponId < 0 || weaponId > 46) return;
#if defined(__APPLE__)
        runOnMainSync([weaponId, ammo] {
            GTAIOSMappedEngine::shared().givePlayerWeapon(weaponId, ammo);
        });
#endif
    }

    void handleResetPlayerWeapons(RPCParameters* params) {
        (void)params;
        localCurrentWeapon = 0;
#if defined(__APPLE__)
        runOnMainSync([] { GTAIOSMappedEngine::shared().resetPlayerWeapons(); });
#endif
    }

    void handleSetWorldTime(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t hour = 12;
        if (!bs.Read(hour)) return;
#if defined(__APPLE__)
        runOnMainSync([hour] { GTAIOSMappedEngine::shared().setWorldTime(static_cast<int>(hour), 0); });
#endif
    }

    void handleSetPlayerTime(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t hour = 12, minute = 0;
        if (!bs.Read(hour) || !bs.Read(minute)) return;
#if defined(__APPLE__)
        runOnMainSync([hour, minute] {
            GTAIOSMappedEngine::shared().setWorldTime(static_cast<int>(hour), static_cast<int>(minute));
        });
#endif
    }

    void handleSetWeather(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t weather = 1;
        if (!bs.Read(weather)) return;
#if defined(__APPLE__)
        runOnMainSync([weather] { GTAIOSMappedEngine::shared().setWorldWeather(static_cast<int>(weather)); });
#endif
    }

    void handleSetPlayerInterior(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t interior = 0;
        if (!bs.Read(interior)) return;
#if defined(__APPLE__)
        runOnMainSync([interior] { GTAIOSMappedEngine::shared().setPlayerInterior(static_cast<int>(interior)); });
#endif
    }

    void handleSetPlayerCameraPos(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float x = 0, y = 0, z = 0;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
#if defined(__APPLE__)
        RLNotifyServerCameraActive();
        runOnMainSync([x, y, z] {
            auto& engine = GTAIOSMappedEngine::shared();
            engine.setCameraPos(x, y, z);
            engine.cameraFade(0, 1);
        });
#endif
    }

    void handleSetPlayerCameraLookAt(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float x = 0, y = 0, z = 0;
        uint8_t cutStyle = 2;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
        bs.Read(cutStyle);
#if defined(__APPLE__)
        RLNotifyServerCameraActive();
        runOnMainSync([x, y, z, cutStyle] {
            auto& engine = GTAIOSMappedEngine::shared();
            engine.setCameraLookAt(x, y, z, static_cast<int>(cutStyle));
            engine.cameraFade(0, 1);
        });
#endif
    }

    void handleSetCameraBehindPlayer(RPCParameters* params) {
        (void)params;
#if defined(__APPLE__)
        RLNotifyServerCameraActive();
        runOnMainSync([] {
            auto& engine = GTAIOSMappedEngine::shared();
            engine.setCameraBehindPlayer();
            engine.cameraFade(0, 1);
        });
#endif
    }

    void handleInterpolateCamera(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        bool setPos = true;
        float fx = 0, fy = 0, fz = 0, tx = 0, ty = 0, tz = 0;
        int32_t timeMs = 1000;
        uint8_t cutStyle = 1;
        if (!bs.Read(setPos) || !bs.Read(fx) || !bs.Read(fy) || !bs.Read(fz) ||
            !bs.Read(tx) || !bs.Read(ty) || !bs.Read(tz) || !bs.Read(timeMs) || !bs.Read(cutStyle)) return;
#if defined(__APPLE__)
        RLNotifyServerCameraActive();
        runOnMainSync([setPos, fx, fy, fz, tx, ty, tz, timeMs, cutStyle] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (setPos) {
                engine.interpolateCameraPos(fx, fy, fz, tx, ty, tz, timeMs, static_cast<int>(cutStyle));
            } else {
                engine.interpolateCameraLookAt(fx, fy, fz, tx, ty, tz, timeMs, static_cast<int>(cutStyle));
            }
            engine.cameraFade(0, 1);
        });
#endif
    }

    void handleTogglePlayerSpectating(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t spectating = 0;
        if (!bs.Read(spectating)) return;
#if defined(__APPLE__)
        const bool isSpec = (spectating != 0);
        runOnMainSync([isSpec] {
            auto& engine = GTAIOSMappedEngine::shared();
            engine.setPlayerControllable(!isSpec);
            engine.setDisplayHud(!isSpec);
            engine.setDisplayRadar(!isSpec);
            if (!isSpec) engine.setCameraBehindPlayer();
        });
#endif
    }

    void handleApplyAnimation(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        uint8_t libLen = 0, nameLen = 0;
        char libBuf[65] = {}, nameBuf[65] = {};
        float delta = 4.1f;
        bool loop = false, lockX = false, lockY = false, freeze = false;
        uint32_t timeMs = 0;
        if (!bs.Read(playerId) || !bs.Read(libLen) || libLen > 64) return;
        if (libLen > 0 && !bs.Read(libBuf, libLen)) return;
        if (!bs.Read(nameLen) || nameLen > 64) return;
        if (nameLen > 0 && !bs.Read(nameBuf, nameLen)) return;
        if (!bs.Read(delta) || !bs.Read(loop) || !bs.Read(lockX) || !bs.Read(lockY) ||
            !bs.Read(freeze) || !bs.Read(timeMs)) return;

        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        if (playerId != localId) return;
#if defined(__APPLE__)
        std::string lib(libBuf), name(nameBuf);
        runOnMainSync([lib, name, delta, loop, lockX, lockY, freeze, timeMs] {
            GTAIOSMappedEngine::shared().applyLocalAnimation(
                lib.c_str(), name.c_str(), delta, loop, lockX, lockY, freeze, static_cast<int>(timeMs));
        });
#endif
    }

    void handleClearAnimations(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        if (!bs.Read(playerId)) return;
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        if (playerId != localId) return;
#if defined(__APPLE__)
        runOnMainSync([] { GTAIOSMappedEngine::shared().clearLocalAnimations(); });
#endif
    }

    void handlePutPlayerInVehicle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        uint8_t seatId = 0;
        if (!bs.Read(vehId) || !bs.Read(seatId)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end() || !it->second.vehicle) return;
#if defined(__APPLE__)
        void* veh = it->second.vehicle;
        runOnMainSync([veh, seatId] {
            auto& engine = GTAIOSMappedEngine::shared();
            int32_t handle = engine.getVehicleHandle(veh);
            if (handle) engine.putLocalPlayerInVehicleHandle(handle, static_cast<int>(seatId));
        });
#endif
    }

    void handleRemovePlayerFromVehicle(RPCParameters* params) {
        (void)params;
#if defined(__APPLE__)
        runOnMainSync([] {
            auto& engine = GTAIOSMappedEngine::shared();
            GTAVec3 pos{};
            if (void* ped = engine.findPlayerPed(-1)) {
                if (engine.getEntityPosition(ped, pos)) {
                    engine.removeLocalPlayerFromVehicle(pos.x, pos.y, pos.z + 0.5f);
                }
            }
        });
#endif
    }

    void handleSetVehiclePos(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        float x = 0, y = 0, z = 0;
        if (!bs.Read(vehId) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        it->second.x = x; it->second.y = y; it->second.z = z;
#if defined(__APPLE__)
        if (void* veh = it->second.vehicle) {
            runOnMainSync([veh, x, y, z] {
                GTAIOSMappedEngine::shared().setEntityPosition(veh, {x, y, z}, true);
            });
        }
#endif
    }

    void handleSetVehicleZAngle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        float angle = 0;
        if (!bs.Read(vehId) || !bs.Read(angle)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        it->second.headingRadians = degreesToRadians(angle);
#if defined(__APPLE__)
        if (void* veh = it->second.vehicle) {
            const float rad = it->second.headingRadians;
            runOnMainSync([veh, rad] {
                GTAIOSMappedEngine::shared().setEntityHeadingRadians(veh, rad, true);
            });
        }
#endif
    }

    void handleSetVehicleHealth(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        float health = 1000.0f;
        if (!bs.Read(vehId) || !bs.Read(health)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        it->second.health = health;
#if defined(__APPLE__)
        if (void* veh = it->second.vehicle) {
            runOnMainSync([veh, health] {
                GTAIOSMappedEngine::shared().setVehicleHealth(veh, health);
            });
        }
#endif
    }

    void handleSetCheckpoint(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float x = 0, y = 0, z = 0, radius = 3.0f;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z) || !bs.Read(radius)) return;
#if defined(__APPLE__)
        int32_t oldHandle = activeCheckpointHandle;
        int32_t newHandle = 0;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (oldHandle) engine.destroyScriptCheckpoint(oldHandle);
            newHandle = engine.createScriptCheckpoint(2, x, y, z, x, y, z, radius);
        });
        activeCheckpointHandle = newHandle;
#endif
    }

    void handleDisableCheckpoint(RPCParameters* params) {
        (void)params;
#if defined(__APPLE__)
        if (int32_t h = activeCheckpointHandle) {
            activeCheckpointHandle = 0;
            runOnMainSync([h] { GTAIOSMappedEngine::shared().destroyScriptCheckpoint(h); });
        }
#endif
    }

    void handleSetRaceCheckpoint(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t type = 0;
        float x = 0, y = 0, z = 0, nx = 0, ny = 0, nz = 0, radius = 4.0f;
        if (!bs.Read(type) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z) ||
            !bs.Read(nx) || !bs.Read(ny) || !bs.Read(nz) || !bs.Read(radius)) return;
#if defined(__APPLE__)
        int32_t oldHandle = activeRaceCheckpointHandle;
        int32_t newHandle = 0;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (oldHandle) engine.destroyScriptCheckpoint(oldHandle);
            newHandle = engine.createScriptCheckpoint(static_cast<int>(type), x, y, z, nx, ny, nz, radius);
        });
        activeRaceCheckpointHandle = newHandle;
#endif
    }

    void handleDisableRaceCheckpoint(RPCParameters* params) {
        (void)params;
#if defined(__APPLE__)
        if (int32_t h = activeRaceCheckpointHandle) {
            activeRaceCheckpointHandle = 0;
            runOnMainSync([h] { GTAIOSMappedEngine::shared().destroyScriptCheckpoint(h); });
        }
#endif
    }

    void handleCreatePickup(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t pickupId = 0, modelId = 0, type = 0;
        float x = 0, y = 0, z = 0;
        if (!bs.Read(pickupId) || !bs.Read(modelId) || !bs.Read(type) ||
            !bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
#if defined(__APPLE__)
        int32_t oldHandle = 0;
        auto it = scriptPickups.find(pickupId);
        if (it != scriptPickups.end()) oldHandle = it->second;
        int32_t newHandle = 0;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (oldHandle) engine.destroyScriptPickup(oldHandle);
            newHandle = engine.createScriptPickup(modelId, type, x, y, z);
        });
        if (newHandle) scriptPickups[pickupId] = newHandle;
#endif
    }

    void handleDestroyPickup(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t pickupId = 0;
        if (!bs.Read(pickupId)) return;
        auto it = scriptPickups.find(pickupId);
        if (it == scriptPickups.end()) return;
#if defined(__APPLE__)
        int32_t h = it->second;
        runOnMainSync([h] { GTAIOSMappedEngine::shared().destroyScriptPickup(h); });
#endif
        scriptPickups.erase(it);
    }

    void handleSetPlayerMapIcon(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t iconSlot = 0, iconType = 0;
        float x = 0, y = 0, z = 0;
        uint32_t color = 0;
        if (!bs.Read(iconSlot) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z) ||
            !bs.Read(iconType) || !bs.Read(color)) return;
#if defined(__APPLE__)
        int32_t oldHandle = 0;
        auto it = scriptMapIcons.find(iconSlot);
        if (it != scriptMapIcons.end()) oldHandle = it->second;
        int32_t newHandle = 0;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (oldHandle) engine.destroyScriptMapIcon(oldHandle);
            newHandle = engine.createScriptMapIcon(x, y, z, static_cast<int>(iconType));
        });
        if (newHandle) scriptMapIcons[iconSlot] = newHandle;
#endif
    }

    void handleRemovePlayerMapIcon(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t iconSlot = 0;
        if (!bs.Read(iconSlot)) return;
        auto it = scriptMapIcons.find(iconSlot);
        if (it == scriptMapIcons.end()) return;
#if defined(__APPLE__)
        int32_t h = it->second;
        runOnMainSync([h] { GTAIOSMappedEngine::shared().destroyScriptMapIcon(h); });
#endif
        scriptMapIcons.erase(it);
    }

    void handleScrDisplayGameText(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t style = 0, timeMs = 3000, len = 0;
        if (!bs.Read(style) || !bs.Read(timeMs) || !bs.Read(len) || len <= 0 || len > 512) return;
        char buf[513] = {};
        if (!bs.Read(buf, len)) return;
        buf[len] = '\0';
#if defined(__APPLE__)
        RLShowGameText(buf, timeMs);
#endif
    }

    void removeRemotePlayer(uint16_t playerId) {
        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
#if defined(__APPLE__)
        if (it->second.ped) {
            void* ped = it->second.ped;
            runOnMainSync([ped] { GTAIOSMappedEngine::shared().destroyRemoteCivilianPed(ped); });
        }
#endif
        remotePeds.erase(it);
        updateGameplayStatus("Remote player left stream.");
    }

    void clearRemotePlayers() {
#if defined(__APPLE__)
        std::vector<void*> peds;
        for (auto& entry : remotePeds) if (entry.second.ped) peds.push_back(entry.second.ped);
        std::vector<void*> vehs;
        for (auto& entry : remoteVehicles) if (entry.second.vehicle) vehs.push_back(entry.second.vehicle);
        std::vector<void*> objs;
        for (auto& entry : worldObjects) if (entry.second.object) objs.push_back(entry.second.object);
        std::vector<int32_t> pickups;
        for (auto& entry : scriptPickups) if (entry.second) pickups.push_back(entry.second);
        std::vector<int32_t> icons;
        for (auto& entry : scriptMapIcons) if (entry.second) icons.push_back(entry.second);
        const int32_t cp = activeCheckpointHandle;
        const int32_t rcp = activeRaceCheckpointHandle;
        if (!peds.empty() || !vehs.empty() || !objs.empty() || !pickups.empty() || !icons.empty() || cp || rcp) {
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                for (void* ped : peds) engine.destroyRemoteCivilianPed(ped);
                for (void* veh : vehs) engine.destroyVehicle(veh);
                for (void* obj : objs) engine.destroyWorldObject(obj);
                for (int32_t p : pickups) engine.destroyScriptPickup(p);
                for (int32_t m : icons) engine.destroyScriptMapIcon(m);
                if (cp) engine.destroyScriptCheckpoint(cp);
                if (rcp) engine.destroyScriptCheckpoint(rcp);
            });
        }
#endif
        activeCheckpointHandle = 0;
        activeRaceCheckpointHandle = 0;
        scriptPickups.clear();
        scriptMapIcons.clear();
        remotePeds.clear();
        remoteVehicles.clear();
        worldObjects.clear();
    }

    void handleWorldVehicleAdd(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData < 24 * 8) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        int32_t modelId = 0;
        float x = 0.0f, y = 0.0f, z = 0.0f, angle = 0.0f;
        uint8_t c1 = 0, c2 = 0;
        float health = 1000.0f;
        if (!bs.Read(vehId) || !bs.Read(modelId) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z) ||
            !bs.Read(angle) || !bs.Read(c1) || !bs.Read(c2) || !bs.Read(health)) return;
        if (modelId < 400 || modelId > 611) return;

        auto& st = remoteVehicles[vehId];
        st.vehicleId = vehId;
        st.modelId = modelId;
        st.x = x; st.y = y; st.z = z;
        st.headingRadians = degreesToRadians(angle);
        st.color1 = c1;
        st.color2 = c2;
        st.health = health;
        st.pendingSpawn = (st.vehicle == nullptr);
        pumpVehicles();
    }

    void handleWorldVehicleRemove(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        if (!bs.Read(vehId)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
#if defined(__APPLE__)
        if (it->second.vehicle) {
            void* veh = it->second.vehicle;
            runOnMainSync([veh] { GTAIOSMappedEngine::shared().destroyVehicle(veh); });
        }
#endif
        remoteVehicles.erase(it);
    }

    void handleVehicleSync(Packet* packet) {
        if (!packet || !packet->data || packet->length < 30) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        uint16_t playerId = 0, vehId = 0;
        uint16_t lr = 0, ud = 0, keys = 0;
        float qw = 1.0f, qx = 0.0f, qy = 0.0f, qz = 0.0f;
        float x = 0.0f, y = 0.0f, z = 0.0f;
        if (!bs.Read(pktId) || pktId != kPktVehicleSync || !bs.Read(playerId) || !bs.Read(vehId)) return;
        if (!bs.Read(lr) || !bs.Read(ud) || !bs.Read(keys)) return;
        if (!bs.Read(qw) || !bs.Read(qx) || !bs.Read(qy) || !bs.Read(qz)) return;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;

        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        const float yaw = std::atan2(2.0f * (qw * qz + qx * qy), 1.0f - 2.0f * (qy * qy + qz * qz));
        it->second.x = x; it->second.y = y; it->second.z = z;
        it->second.headingRadians = yaw;
#if defined(__APPLE__)
        if (it->second.vehicle) {
            void* veh = it->second.vehicle;
            runOnMainSync([veh, x, y, z, yaw] {
                GTAIOSMappedEngine::shared().setEntityTransform(veh, {x, y, z}, yaw, true);
            });
        }
#endif
    }

    void handleCreateObject(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData < 30 * 8) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objId = 0;
        uint32_t modelId = 0;
        float x = 0.0f, y = 0.0f, z = 0.0f, rx = 0.0f, ry = 0.0f, rz = 0.0f;
        if (!bs.Read(objId) || !bs.Read(modelId) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z) ||
            !bs.Read(rx) || !bs.Read(ry) || !bs.Read(rz)) return;
        if (modelId == 0 || modelId >= 20000) return;

        auto& st = worldObjects[objId];
        st.objectId = objId;
        st.modelId = static_cast<int>(modelId);
        st.x = x; st.y = y; st.z = z;
        st.headingRadians = degreesToRadians(rz);
        st.pendingSpawn = (st.object == nullptr);
        pumpObjects();
    }

    void handleSetObjectPos(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objId = 0;
        float x = 0.0f, y = 0.0f, z = 0.0f;
        if (!bs.Read(objId) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
        auto it = worldObjects.find(objId);
        if (it == worldObjects.end()) return;
        it->second.x = x; it->second.y = y; it->second.z = z;
#if defined(__APPLE__)
        if (it->second.object) {
            void* obj = it->second.object;
            runOnMainSync([obj, x, y, z] {
                GTAIOSMappedEngine::shared().setEntityPosition(obj, {x, y, z}, true);
            });
        }
#endif
    }

    void handleDestroyObject(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objId = 0;
        if (!bs.Read(objId)) return;
        auto it = worldObjects.find(objId);
        if (it == worldObjects.end()) return;
#if defined(__APPLE__)
        if (it->second.object) {
            void* obj = it->second.object;
            runOnMainSync([obj] { GTAIOSMappedEngine::shared().destroyWorldObject(obj); });
        }
#endif
        worldObjects.erase(it);
    }

    void pumpVehicles() {
#if defined(__APPLE__)
        for (auto& pair : remoteVehicles) {
            auto& st = pair.second;
            if (!st.pendingSpawn || st.vehicle) continue;
            void* created = nullptr;
            const int model = st.modelId;
            const GTAVec3 pos{st.x, st.y, st.z};
            const float heading = st.headingRadians;
            const int c1 = st.color1, c2 = st.color2;
            const float hp = st.health;
            runOnMainSync([&] {
                created = GTAIOSMappedEngine::shared().createVehicle(model, pos, heading, c1, c2, hp);
            });
            if (created) {
                st.vehicle = created;
                st.pendingSpawn = false;
            }
        }
#endif
    }

    void pumpObjects() {
#if defined(__APPLE__)
        for (auto& pair : worldObjects) {
            auto& st = pair.second;
            if (!st.pendingSpawn || st.object) continue;
            void* created = nullptr;
            const int model = st.modelId;
            const GTAVec3 pos{st.x, st.y, st.z};
            const float heading = st.headingRadians;
            runOnMainSync([&] {
                created = GTAIOSMappedEngine::shared().createWorldObject(model, pos, heading);
            });
            if (created) {
                st.object = created;
                st.pendingSpawn = false;
            }
        }
#endif
    }

    void pumpLocalModelChange() {
#if defined(__APPLE__)
        if (pendingLocalModel < 0) return;
        const int model = pendingLocalModel;
        bool changed = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (void* ped = engine.findPlayerPed(-1)) changed = engine.changePedModel(ped, model, 8);
        });
        if (changed && pendingLocalModel == model) pendingLocalModel = -1;
#endif
    }

    void pumpRemoteSpawns() {
#if defined(__APPLE__)
        bool changed = false;
        for (auto& pair : remotePeds) {
            auto& state = pair.second;
            if (state.ped && state.pendingModelChange) {
                bool modelChanged = false;
                void* ped = state.ped;
                const int model = state.skin;
                runOnMainSync([&] { modelChanged = GTAIOSMappedEngine::shared().changePedModel(ped, model, 8); });
                if (modelChanged) {
                    state.pendingModelChange = false;
                    changed = true;
                }
            }
            if (!state.pendingSpawn || state.ped) continue;
            void* created = nullptr;
            const int model = state.skin;
            const int pedType = 4; // CIVMALE-compatible neutral remote representation.
            const GTAVec3 pos{state.x, state.y, state.z};
            const float heading = state.headingRadians;
            runOnMainSync([&] {
                created = GTAIOSMappedEngine::shared().createRemoteCivilianPed(model, pedType, pos, heading);
            });
            if (created) {
                state.ped = created;
                state.pendingSpawn = false;
                changed = true;
            }
        }
        if (changed) updateGameplayStatus("On-foot bridge active: remote players spawned.");
#endif
    }

    void pumpLocalSpawn() {
#if defined(__APPLE__)
        if (!localSpawnPending || !hasLocalSpawnInfo || !activeClient) return;
        bool applied = false;
        const SpawnInfoNet info = localSpawnInfo;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning()) return;
            if (!engine.prepareModel(info.skin, 8)) return;
            void* ped = engine.findPlayerPed(-1);
            if (!ped) return;
            if (!engine.setPedModelIndex(ped, static_cast<unsigned>(info.skin))) return;
            engine.loadSceneAt(info.x, info.y, info.z);
            GTAVec3 position{info.x, info.y, info.z + 0.5f};
            applied = engine.setEntityTransform(ped, position, degreesToRadians(info.rotationDegrees), true);
            if (applied) {
                RLNotifyServerCameraActive();
                engine.resetPlayerWeapons();
                for (int i = 0; i < 3; ++i) {
                    if (info.weapons[i] > 0 && info.weapons[i] <= 46 && info.ammo[i] > 0) {
                        engine.givePlayerWeapon(info.weapons[i], info.ammo[i]);
                    }
                }
                engine.setPlayerHealth(100.0f);
                engine.setPlayerControllable(true);
                engine.setDisplayHud(true);
                engine.setDisplayRadar(true);
                engine.setCameraBehindPlayer();
                engine.cameraFade(0, 1);
            }
        });
        if (!applied) return;

        RakNet::BitStream empty;
        const bool sent = activeClient->RPC(&rpcSpawn, &empty, HIGH_PRIORITY, RELIABLE_ORDERED, 0,
                                             false, UNASSIGNED_NETWORK_ID, nullptr);
        if (!sent) return;
        localSpawnPending = false;
        {
            std::lock_guard<std::mutex> lock(mutex);
            current.localSpawned = true;
            current.gameplayActive = true;
            current.phase = SampPhase::GameplayActive;
        }
        lastLocalSync = std::chrono::steady_clock::now() - std::chrono::seconds(1);
        updateGameplayStatus("Local spawn confirmed; on-foot sync & remote players active.");
        emitChat(0x66EE88FF, "Spawned in Real Life Roleplay.");
#endif
    }

    void handlePlayerSync(Packet* packet) {
        if (!packet || !packet->data || packet->length < 4) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            // SA-MP/RakNet timestamp envelope is: ID_TIMESTAMP + uint32 time + real packet id.
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t packetId = 0;
        uint16_t playerId = kInvalidPlayerId;
        bool hasLR = false, hasUD = false;
        uint16_t lr = 0, ud = 0, keys = 0;
        float x = 0, y = 0, z = 0;
        float qw = 1, qx = 0, qy = 0, qz = 0;
        uint8_t healthArmour = 0, weapon = 0, special = 0;
        float moveX = 0, moveY = 0, moveZ = 0;
        bool hasSurf = false, hasAnim = false;

        if (!bs.Read(packetId) || packetId != ID_PLAYER_SYNC || !bs.Read(playerId) || !bs.Read(hasLR)) return;
        if (hasLR && !bs.Read(lr)) return;
        if (!bs.Read(hasUD)) return;
        if (hasUD && !bs.Read(ud)) return;
        if (!bs.Read(keys) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
        if (!bs.ReadNormQuat(qw, qx, qy, qz)) return;
        if (!bs.Read(healthArmour) || !bs.Read(weapon) || !bs.Read(special)) return;
        if (!bs.ReadVector(moveX, moveY, moveZ)) return;
        if (!bs.Read(hasSurf)) return;
        if (hasSurf) {
            uint16_t surf = 0; float sx = 0, sy = 0, sz = 0;
            if (!bs.Read(surf) || !bs.Read(sx) || !bs.Read(sy) || !bs.Read(sz)) return;
        }
        if (!bs.Read(hasAnim)) return;
        if (hasAnim) { uint32_t anim = 0; if (!bs.Read(anim)) return; }

        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
        it->second.x = x; it->second.y = y; it->second.z = z;
        it->second.headingRadians = quaternionYaw(qw, qx, qy, qz);
        it->second.weapon = weapon & 0x3F;
        if (!it->second.ped) { it->second.pendingSpawn = true; return; }

#if defined(__APPLE__)
        void* ped = it->second.ped;
        const GTAVec3 pos{x, y, z};
        const float heading = it->second.headingRadians;
        const int currentWeapon = it->second.weapon;
        runOnMainSync([ped, pos, heading, currentWeapon] {
            auto& engine = GTAIOSMappedEngine::shared();
            engine.setEntityTransform(ped, pos, heading, true);
            if (currentWeapon >= 0 && currentWeapon <= 46) engine.setCurrentWeapon(ped, currentWeapon);
        });
#else
        (void)healthArmour; (void)special;
#endif
    }

    void sendLocalOnFoot(RakClient& client, std::chrono::steady_clock::time_point now) {
#if defined(__APPLE__)
        bool spawned = false;
        { std::lock_guard<std::mutex> lock(mutex); spawned = current.localSpawned; }
        if (!spawned || now - lastLocalSync < std::chrono::milliseconds(100)) return;

        OnFootSyncRaw sync{};
        bool ok = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            void* ped = engine.findPlayerPed(-1);
            if (!ped) return;
            GTAVec3 pos{};
            if (!engine.getEntityPosition(ped, pos)) return;
            const float heading = engine.getEntityHeadingRadians(ped);
            sync.x = pos.x; sync.y = pos.y; sync.z = pos.z;
            const float half = heading * 0.5f;
            sync.quatW = std::cos(half);
            sync.quatX = 0.0f;
            sync.quatY = 0.0f;
            sync.quatZ = std::sin(half);
            sync.health = localHealth;
            sync.armour = localArmour;
            sync.currentWeapon = localCurrentWeapon & 0x3F;
            ok = true;
        });
        if (!ok) return;

        RakNet::BitStream packet;
        packet.Write(static_cast<uint8_t>(ID_PLAYER_SYNC));
        packet.Write(reinterpret_cast<const char*>(&sync), sizeof(sync));
        client.Send(&packet, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
        lastLocalSync = now;
#else
        (void)client; (void)now;
#endif
    }

    void pumpGameplay(RakClient& client, std::chrono::steady_clock::time_point now) {
        pumpOutgoing(client);
        pumpLocalSpawn();
        pumpLocalModelChange();
        pumpRemoteSpawns();
        pumpVehicles();
        pumpObjects();
        sendLocalOnFoot(client, now);
    }

    void run(std::string host, unsigned short port, std::string nickname, std::string password) {
        isRunning = true;
        shouldStop = false;
        activeHost = host;
        activePort = port;
        cefStarted = false;
        localMoney = 0;
        localHealth = 100;
        localArmour = 0;
        localNickname = nickname;
        gActiveImpl = this;

        RakClient client;
        activeClient = &client;
        registerGameplayRPCs(client);
        client.SetPassword(password.c_str());
        publish(SampPhase::Connecting, "Connecting to " + host + ":" + std::to_string(port) + "...", &client);
        emitChat(0xA9C4E4FF, "Connecting to " + host + ":" + std::to_string(port) + "...");

        if (!client.Connect(host.c_str(), port, 0, 0, 2)) {
            publish(SampPhase::ConnectionFailed, "RakNet failed to start UDP connection.", &client);
            emitChat(0xFF5555FF, "Connection failed: RakNet could not open UDP socket.");
            unregisterGameplayRPCs(client);
            activeClient = nullptr;
            gActiveImpl = nullptr;
            isRunning = false;
            return;
        }

        auto startedAt = std::chrono::steady_clock::now();
        auto lastTraffic = startedAt;
        bool joinSent = false;
        bool useVersion037Fallback = false;

        while (!shouldStop) {
            bool receivedAny = false;
            for (Packet* packet = client.Receive(); packet; packet = client.Receive()) {
                receivedAny = true;
                lastTraffic = std::chrono::steady_clock::now();
                const auto id = packetIdentifier(packet);

                if (id == ID_AUTH_KEY) {
                    RakNet::BitStream input(packet->data, packet->length, false);
                    input.IgnoreBits(8);
                    uint8_t authLength = 0;
                    char challenge[260] = {};
                    if (input.Read(authLength) && input.Read(challenge, authLength)) {
                        challenge[authLength] = '\0';
                        char key[260] = {};
                        gen_auth_key(key, challenge);
                        const auto keyLength = static_cast<uint8_t>(std::min<size_t>(255, std::strlen(key)));
                        RakNet::BitStream reply;
                        reply.Write(static_cast<uint8_t>(ID_AUTH_KEY));
                        reply.Write(keyLength);
                        reply.Write(key, keyLength);
                        client.Send(&reply, SYSTEM_PRIORITY, RELIABLE, 0);
                        publish(SampPhase::Authenticated, "SA-MP auth key verified.", &client);
                    }
                } else if (id == ID_CONNECTION_REQUEST_ACCEPTED) {
                    RakNet::BitStream accepted(packet->data, packet->length, true);
                    // SA-MP PLAYERID is uint16_t (2 bytes), NOT RakNet struct PlayerID (8 bytes)!
                    uint16_t myPlayerId = 0;
                    uint32_t challenge = 0;
                    accepted.IgnoreBits(8);
                    accepted.IgnoreBits(32);
                    accepted.IgnoreBits(16);
                    accepted.Read(myPlayerId);
                    accepted.Read(challenge);

                    const int32_t netVersion = useVersion037Fallback ? kSampNetVersion037 : kSampNetVersionDL;
                    const char* clientVer = useVersion037Fallback ? kClientVersion037 : kClientVersionDL;
                    challenge ^= static_cast<uint32_t>(netVersion);

                    emitChat(0xA9C4E4FF, std::string("Connected. Joining (") + clientVer + ")...");

                    const uint8_t mod = 1;
                    const auto nameLen = static_cast<uint8_t>(std::min<size_t>(24, nickname.size()));
                    const auto authLen = static_cast<uint8_t>(std::strlen(kAuthBS));
                    const auto versionLen = static_cast<uint8_t>(std::strlen(clientVer));
                    RakNet::BitStream join;
                    join.Write(netVersion);
                    join.Write(mod);
                    join.Write(nameLen);
                    join.Write(nickname.data(), nameLen);
                    join.Write(challenge);
                    join.Write(authLen);
                    join.Write(kAuthBS, authLen);
                    join.Write(versionLen);
                    join.Write(clientVer, versionLen);
                    if (netVersion == kSampNetVersionDL) {
                        join.Write(challenge);
                    }

                    const bool sent = client.RPC(&rpcClientJoin, &join, HIGH_PRIORITY, RELIABLE, 0, false, UNASSIGNED_NETWORK_ID, nullptr);
                    {
                        std::lock_guard<std::mutex> lock(mutex);
                        current.localPlayerId = myPlayerId;
                        current.joinSent = sent;
                        current.transportConnected = true;
                    }
                    joinSent = sent;
                    publish(sent ? SampPhase::JoinSent : SampPhase::ConnectionFailed,
                            sent ? (std::string("ClientJoin ") + clientVer + " sent; waiting for InitGame.") : "Failed to send RPC_ClientJoin.", &client);
                } else if (id == ID_PLAYER_SYNC) {
                    handlePlayerSync(packet);
                } else if (id == kPktVehicleSync) {
                    handleVehicleSync(packet);
                } else if (id == kPktCef || id == kPktZoneDome || id == kPktPedClothes) {
                    // Handle Packet 254 SUB_SET_CUSTOM_SKIN (7) directly for NEWTHINGS / custom skins
                    if (id == kPktPedClothes && packet->length >= 8 && packet->data[1] == 7) {
                        uint16_t rawPid = 0;
                        int32_t skinId = 0;
                        std::memcpy(&rawPid, packet->data + 2, 2);
                        std::memcpy(&skinId, packet->data + 4, 4);
                        if (skinId >= 0 && skinId < 20000) {
                            uint16_t localId = kInvalidPlayerId;
                            { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
                            if (rawPid == 0xFFFF || rawPid == localId) {
                                pendingLocalModel = skinId;
                            } else {
                                auto it = remotePeds.find(rawPid);
                                if (it != remotePeds.end()) {
                                    it->second.skin = skinId;
                                    it->second.pendingModelChange = true;
                                }
                            }
                        }
                    }
                    emitCustomPacket(id, packet->data, packet->length);
                } else if (id == ID_CONNECTION_ATTEMPT_FAILED) {
                    publish(SampPhase::ConnectionFailed, "Could not connect to SA-MP server. Check IP, port, Wi-Fi & firewall.", &client);
                    emitChat(0xFF5555FF, "The server didn't respond. Check IP/port and local Wi-Fi firewall.");
                    shouldStop = true;
                } else if (id == ID_NO_FREE_INCOMING_CONNECTIONS) {
                    publish(SampPhase::ServerFull, "Server is full.", &client);
                    emitChat(0xFFAA44FF, "The server is full.");
                    shouldStop = true;
                } else if (id == ID_CONNECTION_BANNED) {
                    publish(SampPhase::Banned, "You are banned from this server.", &client);
                    emitChat(0xFF5555FF, "You are banned from this server.");
                    shouldStop = true;
                } else if (id == ID_INVALID_PASSWORD) {
                    publish(SampPhase::InvalidPassword, "Incorrect server password.", &client);
                    emitChat(0xFF5555FF, "Incorrect server password.");
                    shouldStop = true;
                } else if (id == ID_CONNECTION_LOST || id == ID_DISCONNECTION_NOTIFICATION) {
                    bool initAlreadyReceived = false;
                    { std::lock_guard<std::mutex> lock(mutex); initAlreadyReceived = current.initGameReceived; }
                    if (joinSent && !initAlreadyReceived && !useVersion037Fallback) {
                        useVersion037Fallback = true;
                        joinSent = false;
                        startedAt = std::chrono::steady_clock::now();
                        emitChat(0xFFCC55FF, "Server rejected 0.3.DL-R1, retrying with 0.3.7-R4...");
                        client.Disconnect(0);
                        std::this_thread::sleep_for(std::chrono::milliseconds(250));
                        client.Connect(host.c_str(), port, 0, 0, 2);
                    } else {
                        publish(SampPhase::Disconnected, "Disconnected from server.", &client);
                        emitChat(0xFFAA44FF, "Server closed the connection.");
                        shouldStop = true;
                    }
                }

                client.DeallocatePacket(packet);
            }

            const auto now = std::chrono::steady_clock::now();
            pumpGameplay(client, now);
            if (!receivedAny) std::this_thread::sleep_for(std::chrono::milliseconds(10));

            if (!joinSent && now - startedAt > std::chrono::seconds(15)) {
                publish(SampPhase::ConnectionFailed, "Handshake timeout (15s). Check server IP/UDP/firewall.", &client);
                emitChat(0xFF5555FF, "Connection timed out after 15 seconds.");
                shouldStop = true;
            }
            bool initReceived = false;
            { std::lock_guard<std::mutex> lock(mutex); initReceived = current.initGameReceived; }
            if (joinSent && !initReceived && now - lastTraffic > std::chrono::seconds(20)) {
                publish(SampPhase::ConnectionFailed, "ClientJoin sent, but server did not send InitGame within 20s.", &client);
                emitChat(0xFF5555FF, "Server did not send InitGame within 20 seconds.");
                shouldStop = true;
            }
        }

        clearRemotePlayers();
        playerDirectory.clear();
        {
            std::lock_guard<std::mutex> lock(outgoingMutex);
            outgoingQueue.clear();
        }
#if defined(__APPLE__)
        RLStopOmpCef();
#endif
        client.Disconnect(100);
        unregisterGameplayRPCs(client);
        activeClient = nullptr;
        gActiveImpl = nullptr;
        isRunning = false;
    }
};

SampIOSSession::SampIOSSession() : impl_(std::make_unique<Impl>()) {}
SampIOSSession::~SampIOSSession() { stop(); }

void SampIOSSession::setChatCallback(ChatCallback callback) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->chatCallback = std::move(callback);
}

void SampIOSSession::setDialogCallback(DialogCallback callback) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->dialogCallback = std::move(callback);
}

void SampIOSSession::setCustomPacketCallback(CustomPacketCallback callback) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->customPacketCallback = std::move(callback);
}

bool SampIOSSession::start(const std::string& host, unsigned short port, const std::string& nickname,
                           const std::string& password, StatusCallback callback) {
    if (impl_->isRunning) return false;
    if (impl_->worker.joinable()) impl_->worker.join();
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->current = {};
        impl_->callback = std::move(callback);
    }
    {
        std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
        impl_->outgoingQueue.clear();
    }
    impl_->remotePeds.clear();
    impl_->playerDirectory.clear();
    impl_->hasLocalSpawnInfo = false;
    impl_->localSpawnPending = false;
    impl_->localCurrentWeapon = 0;
    impl_->pendingLocalModel = -1;
    impl_->worker = std::thread([this, host, port, nickname, password] {
        impl_->run(host, port, nickname.empty() ? "RealLifePlayer" : nickname, password);
    });
    return true;
}

bool SampIOSSession::sendChatOrCommand(const std::string& text) {
    if (!impl_->isRunning || text.empty()) return false;
    Impl::OutgoingAction action{};
    action.kind = text[0] == '/' ? Impl::OutgoingAction::Kind::Command : Impl::OutgoingAction::Kind::Chat;
    action.text = text;
    std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
    impl_->outgoingQueue.push_back(std::move(action));
    return true;
}

bool SampIOSSession::requestSpawn() {
    if (!impl_->isRunning) return false;
    Impl::OutgoingAction action{};
    action.kind = Impl::OutgoingAction::Kind::RequestSpawn;
    std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
    impl_->outgoingQueue.push_back(std::move(action));
    return true;
}

bool SampIOSSession::sendRawPacket(const uint8_t* data, size_t length) {
    if (!impl_->isRunning || !data || length == 0) return false;
    Impl::OutgoingAction action{};
    action.kind = Impl::OutgoingAction::Kind::RawPacket;
    action.rawBytes.assign(data, data + length);
    std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
    impl_->outgoingQueue.push_back(std::move(action));
    return true;
}

bool SampIOSSession::sendCefEvent(const std::string& jsonOrPayload) {
    if (!impl_->isRunning || jsonOrPayload.empty()) return false;
    std::vector<uint8_t> buf;
    buf.reserve(5 + jsonOrPayload.size());
    buf.push_back(kPktCef);
    const uint32_t len = static_cast<uint32_t>(jsonOrPayload.size());
    buf.push_back(static_cast<uint8_t>(len & 0xFF));
    buf.push_back(static_cast<uint8_t>((len >> 8) & 0xFF));
    buf.push_back(static_cast<uint8_t>((len >> 16) & 0xFF));
    buf.push_back(static_cast<uint8_t>((len >> 24) & 0xFF));
    buf.insert(buf.end(), jsonOrPayload.begin(), jsonOrPayload.end());
    return sendRawPacket(buf.data(), buf.size());
}

bool SampIOSSession::sendDialogResponse(int16_t dialogId,
                                        uint8_t buttonId,
                                        int16_t listItem,
                                        const std::string& inputText) {
    if (!impl_->isRunning) return false;
    Impl::OutgoingAction action{};
    action.kind = Impl::OutgoingAction::Kind::DialogResponse;
    action.dialogId = dialogId;
    action.buttonId = buttonId;
    action.listItem = listItem;
    action.text = inputText;
    std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
    impl_->outgoingQueue.push_back(std::move(action));
    return true;
}

void SampIOSSession::stop() {
    impl_->shouldStop = true;
    if (!impl_->worker.joinable() || impl_->worker.get_id() == std::this_thread::get_id()) return;
#if defined(__APPLE__)
    // Gameplay work is marshalled synchronously onto the iOS main queue. If stop()
    // is invoked by UIKit on the main thread, keep the run loop moving while the
    // network worker exits so a pending engine call cannot deadlock the join.
    if (pthread_main_np() != 0) {
        while (impl_->isRunning) {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
        }
    }
#endif
    impl_->worker.join();
}

bool SampIOSSession::running() const { return impl_->isRunning; }
SampStatus SampIOSSession::status() const {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    return impl_->current;
}

} // namespace zonaapple
