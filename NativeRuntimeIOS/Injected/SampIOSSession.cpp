#include "SampIOSSession.h"

#include <atomic>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <deque>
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
#include "SampVoiceIOS.h"
#include "RealLifeEffectsIOS.h"
#include "PedClothesIOS.h"
#include "WeaponSkinIOS.h"
#include "SampAnimTableIOS.h"
extern "C" void RLStartOmpCef(const char* host, uint16_t gamePort, int32_t playerId);
extern "C" void RLStopOmpCef(void);
extern "C" void RLShowGameText(const char* text, int durationMs);
extern "C" void RLNotifyServerCameraActive(void);
extern "C" void RLPlayAudioStream(const char* url, float x, float y, float z, float radius, bool usePos);
extern "C" void RLStopAudioStream(void);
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
constexpr int kRpcCreate3DTextLabel = 36;
constexpr int kRpcDisableCheckpoint = 37;
constexpr int kRpcSetRaceCheckpoint = 38;
constexpr int kRpcDisableRaceCheckpoint = 39;
constexpr int kRpcSetPlayerMapIcon = 56;
constexpr int kRpcDelete3DTextLabel = 58;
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
constexpr int kRpcSetInteriorId = 118;
constexpr int kRpcSetPlayerCameraPos = 157;
constexpr int kRpcSetPlayerCameraLookAt = 158;
constexpr int kRpcSetVehiclePos = 159;
constexpr int kRpcSetVehicleZAngle = 160;
constexpr int kRpcSetCameraBehindPlayer = 162;
// Android-parity driving, scoreboard, death, vehicle params & TextDraw RPCs
constexpr int kRpcSetVehicleParamsEx = 24;
constexpr int kRpcEnterVehicle = 26;
constexpr int kRpcDeath = 53;
constexpr int kRpcClickTextDraw = 83;
constexpr int kRpcTextDrawSetString = 105;
constexpr int kRpcShowTextDraw = 134;
constexpr int kRpcHideTextDraw = 135;
constexpr int kRpcExitVehicle = 154;
constexpr int kRpcUpdateScoresPingsIPs = 155;
constexpr int kRpcGameModeRestart = 40;
constexpr int kRpcForceClassSelection = 74;
constexpr int kRpcSetPlayerSpecialAction = 88;
constexpr int kRpcSpectatePlayer = 126;
constexpr int kRpcSpectateVehicle = 127;
constexpr int kRpcConnectionRejected = 130;
constexpr int kRpcPickedUpPickup = 131;
constexpr int kRpcSetPlayerAmmo = 145;
// Full parity RPCs: audio streams, moving/rotating objects, chat bubbles, kill feed, actors
constexpr int kRpcPlayAudioStream = 41;
constexpr int kRpcStopAudioStream = 42;
constexpr int kRpcSetObjectRot = 46;
constexpr int kRpcDeathMessage = 55;
constexpr int kRpcSetPlayerChatBubble = 59;
constexpr int kRpcMoveObject = 99;
constexpr int kRpcStopObject = 122;
constexpr int kRpcShowActor = 171;
constexpr int kRpcHideActor = 172;
constexpr int kRpcApplyActorAnimation = 173;
constexpr int kRpcClearActorAnimations = 174;
constexpr int kRpcSetActorFacingAngle = 175;
constexpr int kRpcSetActorPos = 176;
constexpr int kRpcSetActorHealth = 178;
constexpr int kRpcSetPlayerAttachedObject = 113;
constexpr int kRpcCreateExplosion = 79;
constexpr int kRpcSetFightingStyle = 89;
constexpr int kRpcSetPlayerWantedLevel = 133;
constexpr int kRpcDamageVehicle = 106;
constexpr int kRpcGiveTakeDamage = 115;
// Step 1 Android-parity player, combat & world RPCs
constexpr int kRpcSetPlayerName = 11;
constexpr int kRpcSetPlayerSkillLevel = 34;
constexpr int kRpcSetPlayerTeam = 69;
constexpr int kRpcSetPlayerColor = 72;
constexpr int kRpcShowNameTag = 80;
constexpr int kRpcSetPlayerVelocity = 90;
constexpr int kRpcSetVehicleVelocity = 91;
constexpr int kRpcToggleWidescreen = 111;
// Step 2 Android-parity vehicle RPCs
constexpr int kRpcRemoveVehicleComponent = 57;
constexpr int kRpcLinkVehicleToInterior = 65;
constexpr int kRpcScmEvent = 96;
constexpr int kRpcSetVehicleTireStatus = 98;
constexpr int kRpcVehicleDestroyed = 136;
constexpr int kRpcAttachTrailerToVehicle = 148;
constexpr int kRpcDetachTrailerFromVehicle = 149;
constexpr int kRpcSetVehicleParams = 161;
// Step 3 Android-parity world mapping & attach RPCs
constexpr int kRpcRemoveBuilding = 43;
constexpr int kRpcAttachObjectToPlayer = 75;
constexpr int kRpcAttachCameraToObject = 81;
// Step 4 Android-parity GangZone RPCs
constexpr int kRpcStopFlashGangZone = 85;
constexpr int kRpcAddGangZone = 108;
constexpr int kRpcRemoveGangZone = 120;
constexpr int kRpcFlashGangZone = 121;
// Step 5 Full 0.3.7 sync parity RPCs (number plate, collisions, object materials, world bounds, drunk, gravity)
constexpr int kRpcSetWorldBounds = 17;
constexpr int kRpcSetPlayerDrunkLevel = 35;
constexpr int kRpcSetObjectMaterial = 84;
constexpr int kRpcNumberPlate = 123;
constexpr int kRpcSetGravity = 146;
constexpr int kRpcDisableRemoteVehicleCollisions = 167;
constexpr uint8_t kPktVehicleSync = 200;
constexpr uint8_t kPktAimSync = 203;
constexpr uint8_t kPktWeaponsUpdate = 204;
constexpr uint8_t kPktStatsUpdate = 205;
constexpr uint8_t kPktBulletSync = 206;
constexpr uint8_t kPktMarkerSync = 208;
constexpr uint8_t kPktUnoccupiedSync = 209;
constexpr uint8_t kPktTrailerSync = 210;
constexpr uint8_t kPktPassengerSync = 211;
constexpr uint8_t kPktSpectatorSync = 212;
constexpr uint8_t kPktCef = 220;
constexpr uint8_t kPktSampVoice = 222;
constexpr uint8_t kPktSongkranFx = 249;
constexpr uint8_t kPktWeaponSkin = 250;
constexpr uint8_t kPktKillFx = 252;
constexpr uint8_t kPktZoneDome = 253;
constexpr uint8_t kPktPedClothes = 254;
constexpr int32_t kSampNetVersion037 = 4057;
constexpr const char* kAuthBS = "E02262CF28BC542486C558D4BE9EFB716592AFAF8B";
constexpr const char* kClientVersion037 = "0.3.7";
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
    uint32_t animation = 0;
};

struct InCarSyncRaw {
    uint16_t vehicleId = 0;
    uint16_t lrAnalog = 0;
    uint16_t udAnalog = 0;
    uint16_t keys = 0;
    float quatW = 1.0f;
    float quatX = 0.0f;
    float quatY = 0.0f;
    float quatZ = 0.0f;
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
    float moveX = 0.0f;
    float moveY = 0.0f;
    float moveZ = 0.0f;
    float carHealth = 1000.0f;
    uint8_t playerHealth = 100;
    uint8_t playerArmour = 0;
    uint8_t currentWeapon = 0;
    uint8_t sirenOn = 0;
    uint8_t landingGearState = 0;
    uint16_t trailerId = 0;
    uint32_t hydraOrTrain = 0;
};

struct PassengerSyncRaw {
    uint16_t vehicleId = 0;
    uint8_t seatFlags = 1;
    uint8_t currentWeaponAndEx = 0;
    uint8_t playerHealth = 100;
    uint8_t playerArmour = 0;
    uint16_t lrAnalog = 0;
    uint16_t udAnalog = 0;
    uint16_t keys = 0;
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
};

struct AimSyncRaw {
    uint8_t cameraMode = 0;
    float aimX = 0.0f;
    float aimY = 0.0f;
    float aimZ = 0.0f;
    float aimPosX = 0.0f;
    float aimPosY = 0.0f;
    float aimPosZ = 0.0f;
    float aimZAngle = 0.0f;
    uint8_t cameraExtZoomAndWeaponState = 0;
    uint8_t aspectRatio = 0;
};

struct BulletSyncRaw {
    uint8_t hitType = 0;
    uint16_t hitId = 0;
    float originX = 0.0f;
    float originY = 0.0f;
    float originZ = 0.0f;
    float hitX = 0.0f;
    float hitY = 0.0f;
    float hitZ = 0.0f;
    float offsetX = 0.0f;
    float offsetY = 0.0f;
    float offsetZ = 0.0f;
    uint8_t weaponId = 0;
};

struct TrailerSyncRaw {
    uint16_t trailerId = 0;
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
    float qw = 1.0f;
    float qx = 0.0f;
    float qy = 0.0f;
    float qz = 0.0f;
    float moveX = 0.0f;
    float moveY = 0.0f;
    float moveZ = 0.0f;
    float turnX = 0.0f;
    float turnY = 0.0f;
    float turnZ = 0.0f;
};

struct TextDrawTransmitRaw {
    uint8_t flags = 0;
    float letterWidth = 0.4f;
    float letterHeight = 1.0f;
    uint32_t letterColor = 0xFFFFFFFF;
    float lineWidth = 0.0f;
    float lineHeight = 0.0f;
    uint32_t boxColor = 0;
    uint8_t shadow = 0;
    uint8_t outline = 0;
    uint32_t backgroundColor = 0;
    uint8_t style = 1;
    uint8_t selectable = 0;
    float x = 0.0f;
    float y = 0.0f;
    uint16_t modelId = 0;
    float rotX = 0.0f;
    float rotY = 0.0f;
    float rotZ = 0.0f;
    float zoom = 1.0f;
    uint16_t color1 = 0;
    uint16_t color2 = 0;
};
struct SpectatorSyncRaw {
    uint16_t lrAnalog = 0;
    uint16_t udAnalog = 0;
    uint16_t keys = 0;
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
};
#pragma pack(pop)

static_assert(sizeof(SpawnInfoNet) == 46, "SA-MP spawn info layout changed");
static_assert(sizeof(OnFootSyncRaw) == 68, "SA-MP on-foot layout changed");
static_assert(sizeof(InCarSyncRaw) == 63, "SA-MP in-car layout changed");
static_assert(sizeof(PassengerSyncRaw) == 24, "SA-MP passenger layout changed");
static_assert(sizeof(AimSyncRaw) == 31, "SA-MP aim layout changed");
static_assert(sizeof(BulletSyncRaw) == 40, "SA-MP bullet layout changed");
static_assert(sizeof(TrailerSyncRaw) == 54, "SA-MP trailer layout changed");
static_assert(sizeof(SpectatorSyncRaw) == 18, "SA-MP spectator layout changed");
static_assert(sizeof(TextDrawTransmitRaw) == 63, "SA-MP textdraw transmit layout changed");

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
    // Exact inverse of SA-MP CQuaternion::GetMatrix(RwMatrix*):
    // up.x = 2*(x*y + z*w), up.y = -x^2 + y^2 - z^2 + w^2, heading = atan2(-up.x, up.y)
    const float upX = 2.0f * (x * y + z * w);
    const float upY = -x * x + y * y - z * z + w * w;
    return std::atan2(-upX, upY);
}

#if defined(__APPLE__)
struct PendingGameTask {
    std::function<void()> fn;
    bool done = false;
    bool cancelled = false;
};

static std::mutex gGameTaskMutex;
static std::condition_variable gGameTaskCv;
static std::deque<PendingGameTask*> gGameTaskQueue;
static std::atomic<bool> gGameRenderThreadSeen{false};
static std::atomic<int64_t> gGameRenderLastTickMs{0};
static pthread_t gGameRenderThreadId{};

static int64_t gameTaskSteadyNowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

static void drainGameThreadTasksOnRenderThread() {
    gGameRenderThreadId = pthread_self();
    const int64_t startMs = gameTaskSteadyNowMs();
    gGameRenderLastTickMs.store(startMs, std::memory_order_release);
    gGameRenderThreadSeen.store(true, std::memory_order_release);

    // Per-frame time budget (4.5ms): always execute at least 1 task for guaranteed forward
    // progress, then defer remaining queued tasks (e.g. burst of 30 streamed-in objects/peds)
    // to the next frame so frame pacing stays locked at 60 FPS with zero stutter spikes.
    const auto startTp = std::chrono::steady_clock::now();
    int executed = 0;

    for (;;) {
        if (executed > 0) {
            const auto elapsedUs = std::chrono::duration_cast<std::chrono::microseconds>(
                std::chrono::steady_clock::now() - startTp).count();
            if (elapsedUs >= 4500) break;
        }
        PendingGameTask* task = nullptr;
        {
            std::lock_guard<std::mutex> lock(gGameTaskMutex);
            while (!gGameTaskQueue.empty()) {
                PendingGameTask* front = gGameTaskQueue.front();
                gGameTaskQueue.pop_front();
                if (!front->cancelled) {
                    task = front;
                    break;
                }
            }
        }
        if (!task) break;
        task->fn();
        ++executed;
        {
            std::lock_guard<std::mutex> lock(gGameTaskMutex);
            task->done = true;
        }
        gGameTaskCv.notify_all();
    }
}

template <typename F>
static void runOnMainSync(F&& f) {
    // 1. If already executing on GTA's render/game thread, run directly (avoid re-entrant deadlock).
    if (gGameRenderThreadSeen.load(std::memory_order_acquire) &&
        pthread_equal(pthread_self(), gGameRenderThreadId) != 0) {
        f();
        return;
    }

    // 2. When GTA's 3D world is running (gameState == 10), ALWAYS serialize GTA entity/world/
    //    streaming mutations onto GTA's render thread (even on the very first frame before
    //    seenRender becomes true). Falling back to UIKit's main queue while gameState == 10
    //    races with CStreaming::Update -> CStreaming::GetNextFileOnCd and corrupts
    //    ms_pStartRequestedList -> SIGSEGV fault=0x0 at gtasa+0x3096d4.
    const bool seenRender = gGameRenderThreadSeen.load(std::memory_order_acquire);
    const int64_t nowMs = gameTaskSteadyNowMs();
    const int64_t lastTick = gGameRenderLastTickMs.load(std::memory_order_acquire);
    const bool renderThreadAlive = seenRender && (nowMs - lastTick) < 1500;
    const uint32_t gameState = GTAIOSMappedEngine::shared().gameState();
    const bool inGame = (gameState == 10u);

    if (renderThreadAlive || inGame) {
        PendingGameTask task;
        task.fn = std::forward<F>(f);
        {
            std::lock_guard<std::mutex> lock(gGameTaskMutex);
            gGameTaskQueue.push_back(&task);
        }
        std::unique_lock<std::mutex> lock(gGameTaskMutex);
        const int waitMs = (renderThreadAlive || !seenRender) ? 500 : 50;
        const bool completed = gGameTaskCv.wait_for(
            lock, std::chrono::milliseconds(waitMs), [&]() { return task.done; });
        if (!completed) {
            task.cancelled = true;
            auto it = std::find(gGameTaskQueue.begin(), gGameTaskQueue.end(), &task);
            if (it != gGameTaskQueue.end()) {
                gGameTaskQueue.erase(it);
            } else {
                // Already popped and running on the render thread: wait for completion before unwind.
                gGameTaskCv.wait(lock, [&]() { return task.done; });
            }
        }
        return;
    }

    // 3. Before the 3D world starts rendering (gameState < 10), fall back to UIKit main queue.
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
        float vx = 0.0f;
        float vy = 0.0f;
        float vz = 0.0f;
        float renderX = 0.0f;
        float renderY = 0.0f;
        float renderZ = 0.0f;
        float renderHeading = 0.0f;
        bool hasRenderPos = false;
        float rxDeg = 0.0f;
        float ryDeg = 0.0f;
        float rzDeg = 0.0f;
        float headingRadians = 0.0f;
        float health = 100.0f;
        float armour = 0.0f;
        uint8_t weapon = 0;
        uint8_t equippedWeapon = 0;
        uint8_t aimCameraMode = 0;
        float aimX = 0.0f, aimY = 0.0f, aimZ = 0.0f;
        float aimPosX = 0.0f, aimPosY = 0.0f, aimPosZ = 0.0f;
        float aimZAngle = 0.0f;
        uint8_t aimZoom = 0;
        uint8_t aimWeaponState = 0;
        uint8_t aimAspectRatio = 0;
        uint16_t lastBulletHitId = 0;
        uint8_t lastBulletHitType = 0;
        uint8_t lastBulletWeapon = 0;
        float lastBulletOriginX = 0.0f, lastBulletOriginY = 0.0f, lastBulletOriginZ = 0.0f;
        float lastBulletPosX = 0.0f, lastBulletPosY = 0.0f, lastBulletPosZ = 0.0f;
        float lastBulletOffsetX = 0.0f, lastBulletOffsetY = 0.0f, lastBulletOffsetZ = 0.0f;
        int64_t lastBulletMs = 0;
        uint8_t animMode = 0; // 0=idle, 1=walk, 2=run, 3=sprint, 4=crouch, 5=jump, 6=melee, 7=rpc_custom, 8=aim, 9=sync_anim
        uint16_t syncedAnimId = 0;
        float smoothedSpeed = 0.0f;
        int64_t lastSyncMs = 0;
        int64_t lastAnimChangeMs = 0;
        int64_t customAnimUntilMs = 0;
        void* ped = nullptr;
        bool pendingSpawn = true;
        bool pendingModelChange = false;
        int spawnAttempts = 0;
        uint16_t inVehicleId = 0;
        uint8_t seatId = 0;
        bool seatedInVehicle = false;
        uint16_t surfingVehicleId = 0;
        float surfX = 0.0f;
        float surfY = 0.0f;
        float surfZ = 0.0f;
        uint8_t specialAction = 0;
        // Weapon/Stats sync fields (SA-MP 0.3.7 parity)
        uint8_t weaponSlots[13]{};
        uint16_t weaponAmmo[13]{};
        int32_t money = 0;
        int32_t drunkLevel = 0;
        // Spectator sync fields
        GTAVec3 spectatorCameraPos{0.0f, 0.0f, 0.0f};
        bool isSpectating = false;
        std::string chatBubble;
        uint32_t chatBubbleColor = 0xFFFFFFFF;
        float chatBubbleDistance = 30.0f;
        int64_t chatBubbleExpiryMs = 0;
        bool showNameTag = true;
    };

    struct RemoteVehicleState {
        uint16_t vehicleId = 0;
        int modelId = 411;
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
        float rxDeg = 0.0f;
        float ryDeg = 0.0f;
        float rzDeg = 0.0f;
        float headingRadians = 0.0f;
        float qw = 1.0f, qx = 0.0f, qy = 0.0f, qz = 0.0f;
        float vx = 0.0f, vy = 0.0f, vz = 0.0f;
        float renderX = 0.0f, renderY = 0.0f, renderZ = 0.0f;
        float renderQw = 1.0f, renderQx = 0.0f, renderQy = 0.0f, renderQz = 0.0f;
        bool hasRenderTransform = false;
        int64_t lastSyncMs = 0;
        uint16_t trailerId = 0;
        float trailerX = 0.0f, trailerY = 0.0f, trailerZ = 0.0f;
        float trailerQw = 1.0f, trailerQx = 0.0f, trailerQy = 0.0f, trailerQz = 0.0f;
        float trailerMoveX = 0.0f, trailerMoveY = 0.0f, trailerMoveZ = 0.0f;
        float trailerTurnX = 0.0f, trailerTurnY = 0.0f, trailerTurnZ = 0.0f;
        bool hasTrailerSync = false;
        bool hasQuatSync = false;
        int color1 = 0;
        int color2 = 0;
        float health = 1000.0f;
        uint32_t panelStatus = 0;
        uint32_t doorStatus = 0;
        uint8_t lightStatus = 0;
        uint8_t tireStatus = 0;
        bool hasDamageStatus = false;
        int paramEngine = -1;
        int paramLights = -1;
        int paramAlarm = -1;
        int paramDoors = -1;
        int paramBonnet = -1;
        int paramBoot = -1;
        int paramObjective = -1;
        int paramSiren = -1;
        bool hasParamsEx = false;
        float lastUnoccX = 0.0f, lastUnoccY = 0.0f, lastUnoccZ = 0.0f;
        bool hasLastUnoccPos = false;
        void* vehicle = nullptr;
        bool pendingSpawn = true;
        int spawnAttempts = 0;
        bool deathNotified = false;
        std::string numberPlate;
        bool sirenOn = false;
    };

    struct WorldObjectState {
        uint16_t objectId = 0;
        int modelId = 0;
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
        float rxDeg = 0.0f;
        float ryDeg = 0.0f;
        float rzDeg = 0.0f;
        float headingRadians = 0.0f;
        bool moving = false;
        float targetX = 0.0f;
        float targetY = 0.0f;
        float targetZ = 0.0f;
        bool hasTargetRot = false;
        float targetRxDeg = 0.0f;
        float targetRyDeg = 0.0f;
        float targetRzDeg = 0.0f;
        float moveSpeed = 0.0f;
        uint16_t attachVehicleId = kInvalidPlayerId;
        uint16_t attachObjectId = kInvalidPlayerId;
        float attachOx = 0.0f, attachOy = 0.0f, attachOz = 0.0f;
        float attachRx = 0.0f, attachRy = 0.0f, attachRz = 0.0f;
        bool attached = false;
        void* object = nullptr;
        bool pendingSpawn = true;
        int spawnAttempts = 0;
    };

    struct ScriptPickupEntry {
        int32_t handle = 0;
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
        int64_t lastPickedMs = 0;
    };

    struct ServerActorState {
        uint16_t actorId = 0;
        int skin = 0;
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
        float rxDeg = 0.0f;
        float ryDeg = 0.0f;
        float rzDeg = 0.0f;
        float headingRadians = 0.0f;
        void* ped = nullptr;
        bool pendingSpawn = true;
        int spawnAttempts = 0;
        bool hasPendingAnim = false;
        std::string animLib;
        std::string animName;
        float animDelta = 4.1f;
        bool animLoop = false;
        bool animLockX = false;
        bool animLockY = false;
        bool animFreeze = false;
        int animTime = 0;
    };

    struct AttachedObjectSlot {
        int32_t modelId = 0;
        int32_t boneId = 1;
        float ox = 0.0f, oy = 0.0f, oz = 0.0f;
        float rx = 0.0f, ry = 0.0f, rz = 0.0f;
        float sx = 1.0f, sy = 1.0f, sz = 1.0f;
        uint32_t col1 = 0;
        uint32_t col2 = 0;
        void* object = nullptr;
        bool pendingSpawn = true;
        int spawnAttempts = 0;
    };

    struct PlayerDirectoryEntry {
        std::string name;
        uint32_t color = 0xFFFFFFFF;
        int32_t score = 0;
        int32_t ping = 0;
    };

    struct OutgoingAction {
        enum class Kind {
            Chat,
            Command,
            DialogResponse,
            RequestSpawn,
            RawPacket,
            ScoreboardRequest,
            EnterOrExitVehicle,
            ClickTextDraw
        };
        Kind kind = Kind::Chat;
        std::string text;
        std::vector<uint8_t> rawBytes;
        int16_t dialogId = -1;
        uint8_t buttonId = 0;
        int16_t listItem = -1;
        uint16_t u16Param = 0;
        bool boolParam = false;
    };

    std::atomic<bool> shouldStop{false};
    std::atomic<bool> isRunning{false};
    std::thread worker;
    mutable std::mutex mutex;
    std::mutex outgoingMutex;
    std::vector<OutgoingAction> outgoingQueue;
    SampStatus current;
    SampLocalTelemetry liveTelemetry;
    StatusCallback callback;
    ChatCallback chatCallback;
    DialogCallback dialogCallback;
    CustomPacketCallback customPacketCallback;
    TextDrawCallback textDrawCallback;
    RakClient* activeClient = nullptr;
    std::string activeHost;
    unsigned short activePort = 7777;
    bool cefStarted = false;
    std::string localNickname;
    std::string serverHostName;
    int32_t localMoney = 0;
    uint8_t localHealth = 100;
    uint8_t localArmour = 0;
    uint8_t localSpecialAction = 0;
    bool localSpectating = false;
    bool localDeathSent = false;
    int64_t localDeathAtMs = 0;
    bool rejectedBadVersion = false;
    uint16_t currentLocalVehicleId = 0;
    bool hasPrevLocalPos = false;
    float prevLocalX = 0.0f, prevLocalY = 0.0f, prevLocalZ = 0.0f;
    std::chrono::steady_clock::time_point prevLocalPosTime{};
    std::atomic<uint16_t> virtualKeysMask{0};
    std::atomic<uint8_t> virtualExKey{0};
    std::atomic<int64_t> virtualKeysExpiryMs{0};
    std::atomic<bool> forceImmediateLocalSync{false};
    std::unordered_map<uint16_t, SampTextDraw> textDraws;
    bool textDrawSelectMode = false;
    int32_t activeCheckpointHandle = 0;
    int32_t activeRaceCheckpointHandle = 0;
    std::unordered_map<int32_t, ScriptPickupEntry> scriptPickups; // sampPickupId -> entry
    std::unordered_map<uint16_t, ServerActorState> serverActors;  // actorId -> state
    std::unordered_map<uint32_t, AttachedObjectSlot> attachedObjects; // (playerId<<8 | slot) -> obj
    std::unordered_map<uint16_t, Samp3DTextLabel> text3DLabelsMap; // protected by mutex
    KillFeedCallback killFeedCallback;
    std::chrono::steady_clock::time_point lastAimSync{};
    std::chrono::steady_clock::time_point lastMoveTick{};
    std::unordered_map<uint16_t, int32_t> globalPlayerMarkers;
    std::mutex globalPlayerMarkersMutex;
    std::unordered_map<uint8_t, int32_t> scriptMapIcons; // iconSlot -> gtaHandle
    std::mutex scriptMapIconsMutex;

    // Deferred world/camera state in case server RPCs arrive while GTA is still loading (gGameState < 10).
    bool hasPendingCamPos = false;
    float pendingCamPosX = 0.0f, pendingCamPosY = 0.0f, pendingCamPosZ = 0.0f;
    bool hasPendingCamLookAt = false;
    float pendingCamLookX = 0.0f, pendingCamLookY = 0.0f, pendingCamLookZ = 0.0f;
    int pendingCamCut = 2;
    bool pendingCamBehind = false;
    bool hasPendingTime = false;
    int pendingHour = 12, pendingMinute = 0;
    bool hasPendingWeather = false;
    int pendingWeather = 1;
    // Authoritative multiplayer world time & weather from InitGame / RPC_WorldTime / RPC_SetPlayerTime / RPC_Weather.
    bool hasServerWorldTime = false;
    int serverWorldHour = 12, serverWorldMinute = 0;
    bool hasServerWorldWeather = false;
    int serverWorldWeather = 1;
    std::chrono::steady_clock::time_point lastWorldEnvSync{};
    bool hasPendingControllable = false;
    bool pendingControllable = true;
    // Active local player custom animation (from RPC_ApplyAnimation) to broadcast in ID_PLAYER_SYNC.
    uint16_t localCustomAnimId = 0;
    uint16_t localCustomAnimFlags = 0x0004u;
    int64_t localCustomAnimUntilMs = 0;
    bool localCustomAnimFreeze = false;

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
    int rpcCreate3DTextLabel = kRpcCreate3DTextLabel;
    int rpcDelete3DTextLabel = kRpcDelete3DTextLabel;
    int rpcPickedUpPickup = kRpcPickedUpPickup;
    int rpcPlayAudioStream = kRpcPlayAudioStream;
    int rpcStopAudioStream = kRpcStopAudioStream;
    int rpcSetObjectRot = kRpcSetObjectRot;
    int rpcDeathMessage = kRpcDeathMessage;
    int rpcSetPlayerChatBubble = kRpcSetPlayerChatBubble;
    int rpcMoveObject = kRpcMoveObject;
    int rpcStopObject = kRpcStopObject;
    int rpcShowActor = kRpcShowActor;
    int rpcHideActor = kRpcHideActor;
    int rpcApplyActorAnimation = kRpcApplyActorAnimation;
    int rpcClearActorAnimations = kRpcClearActorAnimations;
    int rpcSetActorFacingAngle = kRpcSetActorFacingAngle;
    int rpcSetActorPos = kRpcSetActorPos;
    int rpcSetActorHealth = kRpcSetActorHealth;
    int rpcSetPlayerAttachedObject = kRpcSetPlayerAttachedObject;
    int rpcCreateExplosion = kRpcCreateExplosion;
    int rpcSetFightingStyle = kRpcSetFightingStyle;
    int rpcSetPlayerWantedLevel = kRpcSetPlayerWantedLevel;
    int rpcSetCheckpoint = kRpcSetCheckpoint;
    int rpcTogglePlayerSpectating = kRpcTogglePlayerSpectating;
    int rpcRemovePlayerMapIcon = kRpcRemovePlayerMapIcon;
    int rpcSetVehicleHealth = kRpcSetVehicleHealth;
    int rpcSetWeather = kRpcSetWeather;
    int rpcSetPlayerInterior = kRpcSetPlayerInterior;
    int rpcSetInteriorId = kRpcSetInteriorId;
    int rpcSetPlayerCameraPos = kRpcSetPlayerCameraPos;
    int rpcSetPlayerCameraLookAt = kRpcSetPlayerCameraLookAt;
    int rpcSetVehiclePos = kRpcSetVehiclePos;
    int rpcSetVehicleZAngle = kRpcSetVehicleZAngle;
    int rpcSetCameraBehindPlayer = kRpcSetCameraBehindPlayer;
    int rpcSetVehicleParamsEx = kRpcSetVehicleParamsEx;
    int rpcEnterVehicle = kRpcEnterVehicle;
    int rpcDeath = kRpcDeath;
    int rpcClickTextDraw = kRpcClickTextDraw;
    int rpcTextDrawSetString = kRpcTextDrawSetString;
    int rpcShowTextDraw = kRpcShowTextDraw;
    int rpcHideTextDraw = kRpcHideTextDraw;
    int rpcExitVehicle = kRpcExitVehicle;
    int rpcUpdateScoresPingsIPs = kRpcUpdateScoresPingsIPs;
    int rpcGameModeRestart = kRpcGameModeRestart;
    int rpcForceClassSelection = kRpcForceClassSelection;
    int rpcSetPlayerSpecialAction = kRpcSetPlayerSpecialAction;
    int rpcSpectatePlayer = kRpcSpectatePlayer;
    int rpcSpectateVehicle = kRpcSpectateVehicle;
    int rpcConnectionRejected = kRpcConnectionRejected;
    int rpcSetPlayerAmmo = kRpcSetPlayerAmmo;
    int rpcDamageVehicle = kRpcDamageVehicle;
    int rpcGiveTakeDamage = kRpcGiveTakeDamage;
    int rpcSetPlayerName = kRpcSetPlayerName;
    int rpcSetPlayerSkillLevel = kRpcSetPlayerSkillLevel;
    int rpcSetPlayerTeam = kRpcSetPlayerTeam;
    int rpcSetPlayerColor = kRpcSetPlayerColor;
    int rpcShowNameTag = kRpcShowNameTag;
    int rpcSetPlayerVelocity = kRpcSetPlayerVelocity;
    int rpcSetVehicleVelocity = kRpcSetVehicleVelocity;
    int rpcToggleWidescreen = kRpcToggleWidescreen;
    int rpcRemoveVehicleComponent = kRpcRemoveVehicleComponent;
    int rpcLinkVehicleToInterior = kRpcLinkVehicleToInterior;
    int rpcScmEvent = kRpcScmEvent;
    int rpcSetVehicleTireStatus = kRpcSetVehicleTireStatus;
    int rpcVehicleDestroyed = kRpcVehicleDestroyed;
    int rpcAttachTrailerToVehicle = kRpcAttachTrailerToVehicle;
    int rpcDetachTrailerFromVehicle = kRpcDetachTrailerFromVehicle;
    int rpcSetVehicleParams = kRpcSetVehicleParams;
    int rpcRemoveBuilding = kRpcRemoveBuilding;
    int rpcAttachObjectToPlayer = kRpcAttachObjectToPlayer;
    int rpcAttachCameraToObject = kRpcAttachCameraToObject;
    int rpcStopFlashGangZone = kRpcStopFlashGangZone;
    int rpcAddGangZone = kRpcAddGangZone;
    int rpcRemoveGangZone = kRpcRemoveGangZone;
    int rpcFlashGangZone = kRpcFlashGangZone;
    int rpcSetWorldBounds = kRpcSetWorldBounds;
    int rpcSetPlayerDrunkLevel = kRpcSetPlayerDrunkLevel;
    int rpcSetObjectMaterial = kRpcSetObjectMaterial;
    int rpcNumberPlate = kRpcNumberPlate;
    int rpcSetGravity = kRpcSetGravity;
    int rpcDisableRemoteVehicleCollisions = kRpcDisableRemoteVehicleCollisions;
    bool remoteVehicleCollisionsDisabled = false;
    bool hasWorldBounds = false;
    float worldBoundMaxX = 20000.0f, worldBoundMinX = -20000.0f;
    float worldBoundMaxY = 20000.0f, worldBoundMinY = -20000.0f;
    int32_t localDrunkLevel = 0;
    float worldGravity = 0.008f;
    std::unordered_map<uint16_t, SampGangZone> gangZonesMap; // protected by mutex

    struct RemovedBuildingRule {
        int32_t modelId = -1;
        float x = 0.0f, y = 0.0f, z = 0.0f, radius = 0.0f;
        bool applied = false;
    };
    std::vector<RemovedBuildingRule> removedBuildings;
    uint16_t attachedCameraObjectId = kInvalidPlayerId;

    std::unordered_map<uint16_t, RemotePedState> remotePeds;
    std::unordered_map<uint16_t, RemoteVehicleState> remoteVehicles;
    std::unordered_map<uint16_t, WorldObjectState> worldObjects;
    std::unordered_map<uint16_t, PlayerDirectoryEntry> playerDirectory;
    SpawnInfoNet localSpawnInfo{};
    bool hasLocalSpawnInfo = false;
    bool localSpawnPending = false;
    uint8_t localCurrentWeapon = 0;
    int prevLocalWeapon = 0;
    int prevLocalWeaponAmmo = -1;
    uint16_t prevSyncedVehicleId = 0;
    int64_t lastMeleeDamageMs = 0;
    int64_t lastNativeGiveDamageMs = 0;
    int64_t lastNativeTakeDamageMs = 0;
    struct PendingDamageEvent {
        void* victimPed = nullptr;
        void* damagerPed = nullptr;
        float damageFactor = 0.0f;
        int32_t weaponType = 0;
        int32_t bodyPart = 3;
        bool victimIsLocal = false;
    };
    struct RenderPedPose {
        float targetX = 0.0f, targetY = 0.0f, targetZ = 0.0f;
        float vx = 0.0f, vy = 0.0f, vz = 0.0f;
        float targetHeading = 0.0f;
        float renderX = 0.0f, renderY = 0.0f, renderZ = 0.0f;
        float renderHeading = 0.0f;
        bool hasRenderPos = false;
        uint8_t animMode = 0;
        int64_t lastSyncMs = 0;
        void* surfVehicle = nullptr;
        float surfX = 0.0f, surfY = 0.0f, surfZ = 0.0f;
    };
    struct RenderVehiclePose {
        float targetX = 0.0f, targetY = 0.0f, targetZ = 0.0f;
        float targetQw = 1.0f, targetQx = 0.0f, targetQy = 0.0f, targetQz = 0.0f;
        float vx = 0.0f, vy = 0.0f, vz = 0.0f;
        float renderX = 0.0f, renderY = 0.0f, renderZ = 0.0f;
        float renderQw = 1.0f, renderQx = 0.0f, renderQy = 0.0f, renderQz = 0.0f;
        bool hasRenderTransform = false;
        int64_t lastSyncMs = 0;
        void* driverPed = nullptr;
        std::vector<void*> passengerPeds;
    };
    struct RenderAttachedObject {
        void* object = nullptr;
        void* ped = nullptr;
        bool isLocal = false;
        int32_t boneId = 1;
        float ox = 0.0f, oy = 0.0f, oz = 0.0f;
        float rx = 0.0f, ry = 0.0f, rz = 0.0f;
        float sx = 1.0f, sy = 1.0f, sz = 1.0f;
    };
    std::mutex renderPedPosesMutex;
    std::unordered_map<void*, RenderPedPose> renderPedPoses;
    std::unordered_map<void*, RenderVehiclePose> renderVehiclePoses;
    std::unordered_map<uint32_t, RenderAttachedObject> renderAttachedObjects;
    std::chrono::steady_clock::time_point lastPreRenderTick{};

    void removeRenderPed(void* ped) {
        if (!ped) return;
        std::lock_guard<std::mutex> lock(renderPedPosesMutex);
        renderPedPoses.erase(ped);
        for (auto it = renderAttachedObjects.begin(); it != renderAttachedObjects.end(); ) {
            if (!it->second.isLocal && it->second.ped == ped) {
                it = renderAttachedObjects.erase(it);
            } else {
                ++it;
            }
        }
        for (auto& kv : renderVehiclePoses) {
            if (kv.second.driverPed == ped) kv.second.driverPed = nullptr;
            auto& pax = kv.second.passengerPeds;
            pax.erase(std::remove(pax.begin(), pax.end(), ped), pax.end());
        }
    }

    void detachRenderPedFromVehicles(void* ped) {
        if (!ped) return;
        std::lock_guard<std::mutex> lock(renderPedPosesMutex);
        for (auto& kv : renderVehiclePoses) {
            if (kv.second.driverPed == ped) kv.second.driverPed = nullptr;
            auto& pax = kv.second.passengerPeds;
            pax.erase(std::remove(pax.begin(), pax.end(), ped), pax.end());
        }
    }

    void removeRenderVehicle(void* veh) {
        if (!veh) return;
        std::lock_guard<std::mutex> lock(renderPedPosesMutex);
        renderVehiclePoses.erase(veh);
        for (auto& kv : renderPedPoses) {
            if (kv.second.surfVehicle == veh) kv.second.surfVehicle = nullptr;
        }
    }
    std::mutex damageEventMutex;
    std::vector<PendingDamageEvent> pendingDamageEvents;
    std::chrono::steady_clock::time_point lastUnoccSync{};
    std::chrono::steady_clock::time_point lastTrailerSync{};
    int pendingLocalModel = -1;
    int pendingLocalModelAttempts = 0;
    int spawnsAvailable = 0;
    std::chrono::steady_clock::time_point lastLocalSync{};
    std::chrono::steady_clock::time_point lastRemotePedInterp{};
    std::chrono::steady_clock::time_point lastRemoteVehInterp{};
    std::chrono::steady_clock::time_point lastWeaponsStatsSync{};
    uint8_t lastSyncedWeapons[13]{};
    uint16_t lastSyncedAmmo[13]{};
    bool hasLastWeaponsSync = false;
    int32_t lastSyncedMoney = 0;
    int32_t lastSyncedDrunkLevel = 0;
    bool hasLastStatsSync = false;
    uint8_t lastSyncedInterior = 0;
    bool hasLastSyncedInterior = false;
    std::chrono::steady_clock::time_point lastDrunkDecayTime{};

    // Last sent sync data for change detection + 500ms heartbeat (matches Android CLocalPlayer)
    OnFootSyncRaw lastSentOnFootSync{};
    InCarSyncRaw lastSentInCarSync{};
    PassengerSyncRaw lastSentPassengerSync{};
    AimSyncRaw lastSentAimSync{};
    bool hasLastSentOnFootSync = false;
    bool hasLastSentInCarSync = false;
    bool hasLastSentPassengerSync = false;
    bool hasLastSentAimSync = false;
    std::chrono::steady_clock::time_point lastSentOnFootTime{};
    std::chrono::steady_clock::time_point lastSentInCarTime{};
    std::chrono::steady_clock::time_point lastSentPassengerTime{};
    std::chrono::steady_clock::time_point lastSentAimTime{};
    std::chrono::steady_clock::time_point lastSpecSyncTime{};
    uint8_t prevLocalHealthForDamage = 100;
    uint8_t prevLocalArmourForDamage = 0;
    bool hasPrevLocalVitals = false;
    uint16_t lastAttackerPlayerId = kInvalidPlayerId;
    uint8_t lastAttackerWeapon = 54;
    int64_t lastAttackerMs = 0;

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

    void emitTextDraws() {
        TextDrawCallback cb;
        std::vector<SampTextDraw> snapshot;
        bool selectMode = false;
        {
            std::lock_guard<std::mutex> lock(mutex);
            cb = textDrawCallback;
            selectMode = textDrawSelectMode;
            snapshot.reserve(textDraws.size());
            for (const auto& pair : textDraws) {
                if (pair.second.visible) snapshot.push_back(pair.second);
            }
        }
        if (cb) cb(snapshot, selectMode);
    }

    void publish(SampPhase phase, std::string message, RakClient* client = nullptr) {
        SampStatus snapshot;
        StatusCallback cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            current.phase = phase;
            current.message = std::move(message);
            if (client) {
                const bool connectedNow = client->IsConnected();
                current.transportConnected = connectedNow;
                // Querying ping on a torn-down remote system crashes (SIGSEGV) after disconnect.
                const bool terminal = phase == SampPhase::Disconnected ||
                                      phase == SampPhase::ConnectionFailed ||
                                      phase == SampPhase::ServerFull ||
                                      phase == SampPhase::Banned ||
                                      phase == SampPhase::InvalidPassword;
                current.ping = (connectedNow && !terminal) ? client->GetLastPing() : -1;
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
    static void onWorldPlayerDeath(RPCParameters* p) { if (auto* impl = active()) impl->handleWorldPlayerDeath(p); }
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
    static void onCreate3DTextLabel(RPCParameters* p) { if (auto* impl = active()) impl->handleCreate3DTextLabel(p); }
    static void onDelete3DTextLabel(RPCParameters* p) { if (auto* impl = active()) impl->handleDelete3DTextLabel(p); }
    static void onPlayAudioStream(RPCParameters* p) { if (auto* impl = active()) impl->handlePlayAudioStream(p); }
    static void onStopAudioStream(RPCParameters* p) { if (auto* impl = active()) impl->handleStopAudioStream(p); }
    static void onSetObjectRot(RPCParameters* p) { if (auto* impl = active()) impl->handleSetObjectRot(p); }
    static void onDeathMessage(RPCParameters* p) { if (auto* impl = active()) impl->handleDeathMessage(p); }
    static void onSetPlayerChatBubble(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerChatBubble(p); }
    static void onMoveObject(RPCParameters* p) { if (auto* impl = active()) impl->handleMoveObject(p); }
    static void onStopObject(RPCParameters* p) { if (auto* impl = active()) impl->handleStopObject(p); }
    static void onShowActor(RPCParameters* p) { if (auto* impl = active()) impl->handleShowActor(p); }
    static void onHideActor(RPCParameters* p) { if (auto* impl = active()) impl->handleHideActor(p); }
    static void onApplyActorAnimation(RPCParameters* p) { if (auto* impl = active()) impl->handleApplyActorAnimation(p); }
    static void onClearActorAnimations(RPCParameters* p) { if (auto* impl = active()) impl->handleClearActorAnimations(p); }
    static void onSetActorFacingAngle(RPCParameters* p) { if (auto* impl = active()) impl->handleSetActorFacingAngle(p); }
    static void onSetActorPos(RPCParameters* p) { if (auto* impl = active()) impl->handleSetActorPos(p); }
    static void onSetActorHealth(RPCParameters* p) { if (auto* impl = active()) impl->handleSetActorHealth(p); }
    static void onSetPlayerAttachedObject(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerAttachedObject(p); }
    static void onCreateExplosion(RPCParameters* p) { if (auto* impl = active()) impl->handleCreateExplosion(p); }
    static void onSetFightingStyle(RPCParameters* p) { if (auto* impl = active()) impl->handleSetFightingStyle(p); }
    static void onSetPlayerWantedLevel(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerWantedLevel(p); }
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
    static void onSetVehicleParamsEx(RPCParameters* p) { if (auto* impl = active()) impl->handleSetVehicleParamsEx(p); }
    static void onUpdateScoresPingsIPs(RPCParameters* p) { if (auto* impl = active()) impl->handleUpdateScoresPingsIPs(p); }
    static void onShowTextDraw(RPCParameters* p) { if (auto* impl = active()) impl->handleShowTextDraw(p); }
    static void onHideTextDraw(RPCParameters* p) { if (auto* impl = active()) impl->handleHideTextDraw(p); }
    static void onTextDrawSetString(RPCParameters* p) { if (auto* impl = active()) impl->handleTextDrawSetString(p); }
    static void onSelectTextDraw(RPCParameters* p) { if (auto* impl = active()) impl->handleSelectTextDraw(p); }
    static void onGameModeRestart(RPCParameters* p) { if (auto* impl = active()) impl->handleGameModeRestart(p); }
    static void onForceClassSelection(RPCParameters* p) { if (auto* impl = active()) impl->handleForceClassSelection(p); }
    static void onSetPlayerSpecialAction(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerSpecialAction(p); }
    static void onSpectatePlayer(RPCParameters* p) { if (auto* impl = active()) impl->handleSpectatePlayer(p); }
    static void onSpectateVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handleSpectateVehicle(p); }
    static void onConnectionRejected(RPCParameters* p) { if (auto* impl = active()) impl->handleConnectionRejected(p); }
    static void onSetPlayerAmmo(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerAmmo(p); }
    static void onDamageVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handleDamageVehicle(p); }
    static void onEnterVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handleEnterVehicle(p); }
    static void onExitVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handleExitVehicle(p); }
    static void onSetPlayerName(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerName(p); }
    static void onSetPlayerSkillLevel(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerSkillLevel(p); }
    static void onSetPlayerTeam(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerTeam(p); }
    static void onSetPlayerColor(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerColor(p); }
    static void onShowNameTag(RPCParameters* p) { if (auto* impl = active()) impl->handleShowNameTag(p); }
    static void onSetPlayerVelocity(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerVelocity(p); }
    static void onSetVehicleVelocity(RPCParameters* p) { if (auto* impl = active()) impl->handleSetVehicleVelocity(p); }
    static void onToggleWidescreen(RPCParameters* p) { if (auto* impl = active()) impl->handleToggleWidescreen(p); }
    static void onRemoveVehicleComponent(RPCParameters* p) { if (auto* impl = active()) impl->handleRemoveVehicleComponent(p); }
    static void onLinkVehicleToInterior(RPCParameters* p) { if (auto* impl = active()) impl->handleLinkVehicleToInterior(p); }
    static void onScmEvent(RPCParameters* p) { if (auto* impl = active()) impl->handleScmEvent(p); }
    static void onSetVehicleTireStatus(RPCParameters* p) { if (auto* impl = active()) impl->handleSetVehicleTireStatus(p); }
    static void onAttachTrailerToVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handleAttachTrailerToVehicle(p); }
    static void onDetachTrailerFromVehicle(RPCParameters* p) { if (auto* impl = active()) impl->handleDetachTrailerFromVehicle(p); }
    static void onSetVehicleParams(RPCParameters* p) { if (auto* impl = active()) impl->handleSetVehicleParams(p); }
    static void onRemoveBuilding(RPCParameters* p) { if (auto* impl = active()) impl->handleRemoveBuilding(p); }
    static void onAttachObjectToPlayer(RPCParameters* p) { if (auto* impl = active()) impl->handleAttachObjectToPlayer(p); }
    static void onAttachCameraToObject(RPCParameters* p) { if (auto* impl = active()) impl->handleAttachCameraToObject(p); }
    static void onAddGangZone(RPCParameters* p) { if (auto* impl = active()) impl->handleAddGangZone(p); }
    static void onRemoveGangZone(RPCParameters* p) { if (auto* impl = active()) impl->handleRemoveGangZone(p); }
    static void onFlashGangZone(RPCParameters* p) { if (auto* impl = active()) impl->handleFlashGangZone(p); }
    static void onStopFlashGangZone(RPCParameters* p) { if (auto* impl = active()) impl->handleStopFlashGangZone(p); }
    static void onSetWorldBounds(RPCParameters* p) { if (auto* impl = active()) impl->handleSetWorldBounds(p); }
    static void onSetPlayerDrunkLevel(RPCParameters* p) { if (auto* impl = active()) impl->handleSetPlayerDrunkLevel(p); }
    static void onSetObjectMaterial(RPCParameters* p) { if (auto* impl = active()) impl->handleSetObjectMaterial(p); }
    static void onNumberPlate(RPCParameters* p) { if (auto* impl = active()) impl->handleNumberPlate(p); }
    static void onSetGravity(RPCParameters* p) { if (auto* impl = active()) impl->handleSetGravity(p); }
    static void onDisableRemoteVehicleCollisions(RPCParameters* p) { if (auto* impl = active()) impl->handleDisableRemoteVehicleCollisions(p); }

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
        client.RegisterAsRemoteProcedureCall(&rpcCreate3DTextLabel, &Impl::onCreate3DTextLabel);
        client.RegisterAsRemoteProcedureCall(&rpcDelete3DTextLabel, &Impl::onDelete3DTextLabel);
        client.RegisterAsRemoteProcedureCall(&rpcPlayAudioStream, &Impl::onPlayAudioStream);
        client.RegisterAsRemoteProcedureCall(&rpcStopAudioStream, &Impl::onStopAudioStream);
        client.RegisterAsRemoteProcedureCall(&rpcSetObjectRot, &Impl::onSetObjectRot);
        client.RegisterAsRemoteProcedureCall(&rpcDeathMessage, &Impl::onDeathMessage);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerChatBubble, &Impl::onSetPlayerChatBubble);
        client.RegisterAsRemoteProcedureCall(&rpcMoveObject, &Impl::onMoveObject);
        client.RegisterAsRemoteProcedureCall(&rpcStopObject, &Impl::onStopObject);
        client.RegisterAsRemoteProcedureCall(&rpcShowActor, &Impl::onShowActor);
        client.RegisterAsRemoteProcedureCall(&rpcHideActor, &Impl::onHideActor);
        client.RegisterAsRemoteProcedureCall(&rpcApplyActorAnimation, &Impl::onApplyActorAnimation);
        client.RegisterAsRemoteProcedureCall(&rpcClearActorAnimations, &Impl::onClearActorAnimations);
        client.RegisterAsRemoteProcedureCall(&rpcSetActorFacingAngle, &Impl::onSetActorFacingAngle);
        client.RegisterAsRemoteProcedureCall(&rpcSetActorPos, &Impl::onSetActorPos);
        client.RegisterAsRemoteProcedureCall(&rpcSetActorHealth, &Impl::onSetActorHealth);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerAttachedObject, &Impl::onSetPlayerAttachedObject);
        client.RegisterAsRemoteProcedureCall(&rpcCreateExplosion, &Impl::onCreateExplosion);
        client.RegisterAsRemoteProcedureCall(&rpcSetFightingStyle, &Impl::onSetFightingStyle);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerWantedLevel, &Impl::onSetPlayerWantedLevel);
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
        client.RegisterAsRemoteProcedureCall(&rpcSetVehicleParamsEx, &Impl::onSetVehicleParamsEx);
        client.RegisterAsRemoteProcedureCall(&rpcUpdateScoresPingsIPs, &Impl::onUpdateScoresPingsIPs);
        client.RegisterAsRemoteProcedureCall(&rpcShowTextDraw, &Impl::onShowTextDraw);
        client.RegisterAsRemoteProcedureCall(&rpcHideTextDraw, &Impl::onHideTextDraw);
        client.RegisterAsRemoteProcedureCall(&rpcTextDrawSetString, &Impl::onTextDrawSetString);
        client.RegisterAsRemoteProcedureCall(&rpcClickTextDraw, &Impl::onSelectTextDraw);
        client.RegisterAsRemoteProcedureCall(&rpcGameModeRestart, &Impl::onGameModeRestart);
        client.RegisterAsRemoteProcedureCall(&rpcForceClassSelection, &Impl::onForceClassSelection);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerSpecialAction, &Impl::onSetPlayerSpecialAction);
        client.RegisterAsRemoteProcedureCall(&rpcSpectatePlayer, &Impl::onSpectatePlayer);
        client.RegisterAsRemoteProcedureCall(&rpcSpectateVehicle, &Impl::onSpectateVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcConnectionRejected, &Impl::onConnectionRejected);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerAmmo, &Impl::onSetPlayerAmmo);
        client.RegisterAsRemoteProcedureCall(&rpcDamageVehicle, &Impl::onDamageVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcEnterVehicle, &Impl::onEnterVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcExitVehicle, &Impl::onExitVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerName, &Impl::onSetPlayerName);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerSkillLevel, &Impl::onSetPlayerSkillLevel);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerTeam, &Impl::onSetPlayerTeam);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerColor, &Impl::onSetPlayerColor);
        client.RegisterAsRemoteProcedureCall(&rpcShowNameTag, &Impl::onShowNameTag);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerVelocity, &Impl::onSetPlayerVelocity);
        client.RegisterAsRemoteProcedureCall(&rpcSetVehicleVelocity, &Impl::onSetVehicleVelocity);
        client.RegisterAsRemoteProcedureCall(&rpcToggleWidescreen, &Impl::onToggleWidescreen);
        client.RegisterAsRemoteProcedureCall(&rpcRemoveVehicleComponent, &Impl::onRemoveVehicleComponent);
        client.RegisterAsRemoteProcedureCall(&rpcLinkVehicleToInterior, &Impl::onLinkVehicleToInterior);
        client.RegisterAsRemoteProcedureCall(&rpcScmEvent, &Impl::onScmEvent);
        client.RegisterAsRemoteProcedureCall(&rpcSetVehicleTireStatus, &Impl::onSetVehicleTireStatus);
        client.RegisterAsRemoteProcedureCall(&rpcAttachTrailerToVehicle, &Impl::onAttachTrailerToVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcDetachTrailerFromVehicle, &Impl::onDetachTrailerFromVehicle);
        client.RegisterAsRemoteProcedureCall(&rpcSetVehicleParams, &Impl::onSetVehicleParams);
        client.RegisterAsRemoteProcedureCall(&rpcRemoveBuilding, &Impl::onRemoveBuilding);
        client.RegisterAsRemoteProcedureCall(&rpcAttachObjectToPlayer, &Impl::onAttachObjectToPlayer);
        client.RegisterAsRemoteProcedureCall(&rpcAttachCameraToObject, &Impl::onAttachCameraToObject);
        client.RegisterAsRemoteProcedureCall(&rpcAddGangZone, &Impl::onAddGangZone);
        client.RegisterAsRemoteProcedureCall(&rpcRemoveGangZone, &Impl::onRemoveGangZone);
        client.RegisterAsRemoteProcedureCall(&rpcFlashGangZone, &Impl::onFlashGangZone);
        client.RegisterAsRemoteProcedureCall(&rpcStopFlashGangZone, &Impl::onStopFlashGangZone);
        client.RegisterAsRemoteProcedureCall(&rpcSetWorldBounds, &Impl::onSetWorldBounds);
        client.RegisterAsRemoteProcedureCall(&rpcSetPlayerDrunkLevel, &Impl::onSetPlayerDrunkLevel);
        client.RegisterAsRemoteProcedureCall(&rpcSetObjectMaterial, &Impl::onSetObjectMaterial);
        client.RegisterAsRemoteProcedureCall(&rpcNumberPlate, &Impl::onNumberPlate);
        client.RegisterAsRemoteProcedureCall(&rpcSetGravity, &Impl::onSetGravity);
        client.RegisterAsRemoteProcedureCall(&rpcDisableRemoteVehicleCollisions, &Impl::onDisableRemoteVehicleCollisions);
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
        client.UnregisterAsRemoteProcedureCall(&rpcCreate3DTextLabel);
        client.UnregisterAsRemoteProcedureCall(&rpcDelete3DTextLabel);
        client.UnregisterAsRemoteProcedureCall(&rpcPlayAudioStream);
        client.UnregisterAsRemoteProcedureCall(&rpcStopAudioStream);
        client.UnregisterAsRemoteProcedureCall(&rpcSetObjectRot);
        client.UnregisterAsRemoteProcedureCall(&rpcDeathMessage);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerChatBubble);
        client.UnregisterAsRemoteProcedureCall(&rpcMoveObject);
        client.UnregisterAsRemoteProcedureCall(&rpcStopObject);
        client.UnregisterAsRemoteProcedureCall(&rpcShowActor);
        client.UnregisterAsRemoteProcedureCall(&rpcHideActor);
        client.UnregisterAsRemoteProcedureCall(&rpcApplyActorAnimation);
        client.UnregisterAsRemoteProcedureCall(&rpcClearActorAnimations);
        client.UnregisterAsRemoteProcedureCall(&rpcSetActorFacingAngle);
        client.UnregisterAsRemoteProcedureCall(&rpcSetActorPos);
        client.UnregisterAsRemoteProcedureCall(&rpcSetActorHealth);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerAttachedObject);
        client.UnregisterAsRemoteProcedureCall(&rpcCreateExplosion);
        client.UnregisterAsRemoteProcedureCall(&rpcSetFightingStyle);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerWantedLevel);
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
        client.UnregisterAsRemoteProcedureCall(&rpcSetVehicleParamsEx);
        client.UnregisterAsRemoteProcedureCall(&rpcUpdateScoresPingsIPs);
        client.UnregisterAsRemoteProcedureCall(&rpcShowTextDraw);
        client.UnregisterAsRemoteProcedureCall(&rpcHideTextDraw);
        client.UnregisterAsRemoteProcedureCall(&rpcTextDrawSetString);
        client.UnregisterAsRemoteProcedureCall(&rpcClickTextDraw);
        client.UnregisterAsRemoteProcedureCall(&rpcGameModeRestart);
        client.UnregisterAsRemoteProcedureCall(&rpcForceClassSelection);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerSpecialAction);
        client.UnregisterAsRemoteProcedureCall(&rpcSpectatePlayer);
        client.UnregisterAsRemoteProcedureCall(&rpcSpectateVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcConnectionRejected);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerAmmo);
        client.UnregisterAsRemoteProcedureCall(&rpcDamageVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcEnterVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcExitVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerName);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerSkillLevel);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerTeam);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerColor);
        client.UnregisterAsRemoteProcedureCall(&rpcShowNameTag);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerVelocity);
        client.UnregisterAsRemoteProcedureCall(&rpcSetVehicleVelocity);
        client.UnregisterAsRemoteProcedureCall(&rpcToggleWidescreen);
        client.UnregisterAsRemoteProcedureCall(&rpcRemoveVehicleComponent);
        client.UnregisterAsRemoteProcedureCall(&rpcLinkVehicleToInterior);
        client.UnregisterAsRemoteProcedureCall(&rpcScmEvent);
        client.UnregisterAsRemoteProcedureCall(&rpcSetVehicleTireStatus);
        client.UnregisterAsRemoteProcedureCall(&rpcAttachTrailerToVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcDetachTrailerFromVehicle);
        client.UnregisterAsRemoteProcedureCall(&rpcSetVehicleParams);
        client.UnregisterAsRemoteProcedureCall(&rpcRemoveBuilding);
        client.UnregisterAsRemoteProcedureCall(&rpcAttachObjectToPlayer);
        client.UnregisterAsRemoteProcedureCall(&rpcAttachCameraToObject);
        client.UnregisterAsRemoteProcedureCall(&rpcAddGangZone);
        client.UnregisterAsRemoteProcedureCall(&rpcRemoveGangZone);
        client.UnregisterAsRemoteProcedureCall(&rpcFlashGangZone);
        client.UnregisterAsRemoteProcedureCall(&rpcStopFlashGangZone);
        client.UnregisterAsRemoteProcedureCall(&rpcSetWorldBounds);
        client.UnregisterAsRemoteProcedureCall(&rpcSetPlayerDrunkLevel);
        client.UnregisterAsRemoteProcedureCall(&rpcSetObjectMaterial);
        client.UnregisterAsRemoteProcedureCall(&rpcNumberPlate);
        client.UnregisterAsRemoteProcedureCall(&rpcSetGravity);
        client.UnregisterAsRemoteProcedureCall(&rpcDisableRemoteVehicleCollisions);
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
            } else if (action.kind == OutgoingAction::Kind::ScoreboardRequest) {
                RakNet::BitStream empty;
                client.RPC(&rpcUpdateScoresPingsIPs, &empty, SYSTEM_PRIORITY, RELIABLE, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            } else if (action.kind == OutgoingAction::Kind::ClickTextDraw) {
                RakNet::BitStream bs;
                bs.Write(action.u16Param);
                client.RPC(&rpcClickTextDraw, &bs, HIGH_PRIORITY, RELIABLE_ORDERED, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
                if (action.u16Param == 0xFFFF) {
                    {
                        std::lock_guard<std::mutex> lock(mutex);
                        textDrawSelectMode = false;
                    }
                    emitTextDraws();
                }
            } else if (action.kind == OutgoingAction::Kind::EnterOrExitVehicle) {
                performEnterOrExitNearestVehicle(client, action.boolParam);
            }
        }
    }

    uint16_t findSampVehicleIdByPtr(void* vehPtr) const {
        if (!vehPtr) return 0;
        for (const auto& pair : remoteVehicles) {
            if (pair.second.vehicle == vehPtr) return pair.first;
        }
        return 0;
    }

    void performEnterOrExitNearestVehicle(RakClient& client, bool asPassenger) {
#if defined(__APPLE__)
        int32_t currentVehHandle = 0;
        void* currentVehPtr = nullptr;
        GTAVec3 playerPos{};
        bool hasPlayerPos = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning()) return;
            currentVehHandle = engine.getLocalPlayerVehicleHandle();
            if (currentVehHandle) currentVehPtr = engine.getVehicleByHandle(currentVehHandle);
            if (void* ped = engine.findPlayerPed(-1)) {
                hasPlayerPos = engine.getEntityPosition(ped, playerPos);
            }
        });

        if (currentVehHandle) {
            uint16_t sampVehId = findSampVehicleIdByPtr(currentVehPtr);
            if (sampVehId == 0) sampVehId = currentLocalVehicleId;
            if (sampVehId > 0) {
                RakNet::BitStream bs;
                bs.Write(sampVehId);
                client.RPC(&rpcExitVehicle, &bs, HIGH_PRIORITY, RELIABLE_SEQUENCED, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            }
            runOnMainSync([currentVehHandle] {
                GTAIOSMappedEngine::shared().taskLeaveVehicle(currentVehHandle);
            });
            return;
        }

        if (!hasPlayerPos) return;
        uint16_t bestVehId = 0;
        void* bestVehPtr = nullptr;
        float bestDistSq = 100.0f; // 10 meters max
        for (const auto& pair : remoteVehicles) {
            if (!pair.second.vehicle) continue;
            float dx = pair.second.x - playerPos.x;
            float dy = pair.second.y - playerPos.y;
            float dz = pair.second.z - playerPos.z;
            float d2 = dx * dx + dy * dy + dz * dz;
            if (d2 < bestDistSq) {
                bestDistSq = d2;
                bestVehId = pair.first;
                bestVehPtr = pair.second.vehicle;
            }
        }
        if (!bestVehId || !bestVehPtr) return;

        RakNet::BitStream bs;
        bs.Write(bestVehId);
        bs.Write(static_cast<uint8_t>(asPassenger ? 1 : 0));
        client.RPC(&rpcEnterVehicle, &bs, HIGH_PRIORITY, RELIABLE_SEQUENCED, 0,
                   false, UNASSIGNED_NETWORK_ID, nullptr);

        runOnMainSync([bestVehPtr, asPassenger] {
            auto& engine = GTAIOSMappedEngine::shared();
            int32_t handle = engine.getVehicleHandle(bestVehPtr);
            if (!handle) return;
            if (asPassenger) engine.taskEnterVehicleAsPassenger(handle, 0);
            else engine.taskEnterVehicleAsDriver(handle);
        });
#else
        (void)client; (void)asPassenger;
#endif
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
        {
            std::lock_guard<std::mutex> lock(mutex);
            playerDirectory[playerId] = PlayerDirectoryEntry{nameBuf, color, 0, 0};
        }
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
                bs.Read(weather)) {
                initHour = hour;
                initWeather = weather;
                hasWorldMeta = true;
                if (bs.Read(gravity) &&
                    bs.ReadCompressed(lanMode) &&
                    bs.Read(deathDrop) &&
                    bs.ReadCompressed(instagib) &&
                    bs.Read(onFootRate) &&
                    bs.Read(inCarRate) &&
                    bs.Read(firingRate) &&
                    bs.Read(sendMult) &&
                    bs.Read(lagComp) &&
                    bs.Read(hostLen) && hostLen > 0) {
                    char hostBuf[257] = {};
                    if (bs.Read(hostBuf, hostLen)) {
                        hostBuf[hostLen] = '\0';
                        serverHostName = hostBuf;
                    }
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
            this->serverHostName = serverHostName;
            liveTelemetry.connected = true;
            liveTelemetry.serverName = serverHostName;
        }
#if defined(__APPLE__)
        if (hasWorldMeta) {
            hasServerWorldTime = true;
            serverWorldHour = static_cast<int>(initHour);
            serverWorldMinute = 0;
            hasServerWorldWeather = true;
            serverWorldWeather = static_cast<int>(initWeather);
            bool appliedTime = false;
            bool appliedWeather = false;
            runOnMainSync([initHour, initWeather, &appliedTime, &appliedWeather] {
                auto& engine = GTAIOSMappedEngine::shared();
                appliedTime = engine.setWorldTime(static_cast<int>(initHour), 0);
                appliedWeather = engine.setWorldWeather(static_cast<int>(initWeather));
                engine.cameraFade(0, 1);
            });
            if (!appliedTime) {
                hasPendingTime = true;
                pendingHour = static_cast<int>(initHour);
                pendingMinute = 0;
            }
            if (!appliedWeather) {
                hasPendingWeather = true;
                pendingWeather = static_cast<int>(initWeather);
            }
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
        // Match Android SA-MP (CLocalPlayer::RequestClass): always request class 0 after InitGame
        // even when spawns == 0, because RP gamemodes (e.g. scrp.pwn) have 0 AddPlayerClass calls
        // and trigger login / AccountCheck / TogglePlayerSpectating inside OnPlayerRequestClass!
        if (parsed) sendRequestClass(0);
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
#if defined(__APPLE__)
        bool spawned = false;
        { std::lock_guard<std::mutex> lock(mutex); spawned = current.localSpawned; }
        if (spawned) {
            runOnMainSync([info] {
                GTAIOSMappedEngine::shared().restartIfWastedAt(info.x, info.y, info.z, info.rotationDegrees);
            });
        }
#endif
        if (!localSpectating) {
            sendRequestSpawn();
        }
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
        bool ok = bs.Read(state.playerId) && bs.Read(state.team) && bs.Read(state.skin);
        if (ok && bs.GetNumberOfUnreadBits() >= (47 * 8)) {
            uint32_t customSkinId = 0;
            bs.Read(customSkinId);
        }
        ok = ok && bs.Read(state.x) && bs.Read(state.y) && bs.Read(state.z) && bs.Read(rotationDegrees) &&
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
                removeRenderPed(ped);
                runOnMainSync([ped] {
                    auto& engine = GTAIOSMappedEngine::shared();
                    engine.clearPedAnimations(ped);
                    engine.destroyRemoteCivilianPed(ped);
                });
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
        {
            std::lock_guard<std::mutex> lock(mutex);
            playerDirectory.erase(playerId);
        }
        removeRemotePlayer(playerId);
    }

    void handleSetPlayerSkin(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t playerId = -1, model = -1;
        // Support both 16-bit playerId (48/80-bit) and standard 32-bit playerId (64/96-bit).
        if (params->numberOfBitsOfData == 48 || params->numberOfBitsOfData == 80) {
            uint16_t pid16 = 0;
            if (!bs.Read(pid16)) return;
            playerId = static_cast<int32_t>(pid16);
        } else {
            uint32_t pid32 = 0;
            if (!bs.Read(pid32)) return;
            playerId = static_cast<int32_t>(pid32);
        }
        if (!bs.Read(model) || model < 0 || model >= 20000) return;
#if defined(__APPLE__)
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        if (playerId == static_cast<int32_t>(localId)) {
            pendingLocalModel = model;
            pendingLocalModelAttempts = 0;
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
        bool ok = false;
        if (bs.GetNumberOfUnreadBits() >= 50 * 8) {
            uint32_t customSkin = 0;
            ok = bs.Read(info.team) && bs.Read(info.skin) && bs.Read(info.unknown) && bs.Read(customSkin) &&
                 bs.Read(info.x) && bs.Read(info.y) && bs.Read(info.z) && bs.Read(info.rotationDegrees);
            for (int i = 0; ok && i < 3; ++i) ok = bs.Read(info.weapons[i]);
            for (int i = 0; ok && i < 3; ++i) ok = bs.Read(info.ammo[i]);
        } else {
            ok = bs.Read(reinterpret_cast<char*>(&info), static_cast<int>(sizeof(info)));
        }
        if (!ok || info.skin < 0 || info.skin >= 20000 || !std::isfinite(info.x) || !std::isfinite(info.y) ||
            !std::isfinite(info.z) || !std::isfinite(info.rotationDegrees)) return;
        localSpawnInfo = info;
        hasLocalSpawnInfo = true;
#if defined(__APPLE__)
        bool spawned = false;
        { std::lock_guard<std::mutex> lock(mutex); spawned = current.localSpawned; }
        if (spawned) {
            runOnMainSync([info] {
                GTAIOSMappedEngine::shared().restartIfWastedAt(info.x, info.y, info.z, info.rotationDegrees);
            });
        }
#endif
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
            if (void* ped = engine.findPlayerPed(-1)) engine.setPedHeadingRadians(ped, radians, true);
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
        const bool wasDead = localDeathSent;
        if (wasDead && hp > 0.0f) {
            localDeathSent = false;
            localDeathAtMs = 0;
            runOnMainSync([hp] { GTAIOSMappedEngine::shared().reviveLocalPlayer(hp); });
        } else {
            runOnMainSync([hp] { GTAIOSMappedEngine::shared().setPlayerHealth(hp); });
        }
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
        bool applied = false;
        runOnMainSync([&] {
            applied = GTAIOSMappedEngine::shared().setPlayerControllable(controllable != 0);
        });
        if (!applied) {
            hasPendingControllable = true;
            pendingControllable = (controllable != 0);
        }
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
        hasServerWorldTime = true;
        serverWorldHour = static_cast<int>(hour);
        serverWorldMinute = 0;
        bool applied = false;
        runOnMainSync([&] { applied = GTAIOSMappedEngine::shared().setWorldTime(static_cast<int>(hour), 0); });
        if (!applied) { hasPendingTime = true; pendingHour = hour; pendingMinute = 0; }
        else { hasPendingTime = false; }
#endif
    }

    void handleSetPlayerTime(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t hour = 12, minute = 0;
        if (!bs.Read(hour) || !bs.Read(minute)) return;
#if defined(__APPLE__)
        hasServerWorldTime = true;
        serverWorldHour = static_cast<int>(hour);
        serverWorldMinute = static_cast<int>(minute);
        bool applied = false;
        runOnMainSync([&] {
            applied = GTAIOSMappedEngine::shared().setWorldTime(static_cast<int>(hour), static_cast<int>(minute));
        });
        if (!applied) { hasPendingTime = true; pendingHour = hour; pendingMinute = minute; }
        else { hasPendingTime = false; }
#endif
    }

    void handleSetWeather(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t weather = 1;
        if (!bs.Read(weather)) return;
#if defined(__APPLE__)
        hasServerWorldWeather = true;
        serverWorldWeather = static_cast<int>(weather);
        bool applied = false;
        runOnMainSync([&] { applied = GTAIOSMappedEngine::shared().setWorldWeather(static_cast<int>(weather)); });
        if (!applied) { hasPendingWeather = true; pendingWeather = weather; }
        else { hasPendingWeather = false; }
#endif
    }

    void handleSetPlayerInterior(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t interior = 0;
        if (!bs.Read(interior)) return;
        lastSyncedInterior = interior;
        hasLastSyncedInterior = true;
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
        bool applied = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            applied = engine.setCameraPos(x, y, z);
            if (applied) {
                RLNotifyServerCameraActive();
                engine.cameraFade(0, 1);
            }
        });
        if (!applied) {
            hasPendingCamPos = true;
            pendingCamPosX = x; pendingCamPosY = y; pendingCamPosZ = z;
            pendingCamBehind = false;
        }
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
        bool applied = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            applied = engine.setCameraLookAt(x, y, z, static_cast<int>(cutStyle));
            if (applied) {
                RLNotifyServerCameraActive();
                engine.cameraFade(0, 1);
            }
        });
        if (!applied) {
            hasPendingCamLookAt = true;
            pendingCamLookX = x; pendingCamLookY = y; pendingCamLookZ = z;
            pendingCamCut = static_cast<int>(cutStyle);
            pendingCamBehind = false;
        }
#endif
    }

    void handleSetCameraBehindPlayer(RPCParameters* params) {
        (void)params;
        attachedCameraObjectId = kInvalidPlayerId;
#if defined(__APPLE__)
        bool applied = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            applied = engine.setCameraBehindPlayer();
            if (applied) {
                RLNotifyServerCameraActive();
                engine.cameraFade(0, 1);
            }
        });
        if (!applied) {
            pendingCamBehind = true;
            hasPendingCamPos = false;
            hasPendingCamLookAt = false;
        }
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
        const bool wasSpectating = localSpectating;
        const bool isSpec = (spectating != 0);
        localSpectating = isSpec;
#if defined(__APPLE__)
        runOnMainSync([isSpec] {
            auto& engine = GTAIOSMappedEngine::shared();
            engine.setPlayerControllable(!isSpec);
            engine.setDisplayHud(true);
            engine.setDisplayRadar(!isSpec);
            if (!isSpec) {
                engine.setCameraBehindPlayer();
                engine.cameraFade(0, 1);
            }
        });
#endif
        // Exact Android SA-MP CLocalPlayer::ToggleSpectating behavior:
        // transitioning from spectating=true -> false immediately spawns the player!
        if (wasSpectating && !isSpec) {
            if (hasLocalSpawnInfo) {
                localSpawnPending = true;
                pumpLocalSpawn();
            } else {
                sendRequestSpawn();
            }
        }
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
        // Standard SA-MP PreloadAnimations() sends 100+ ApplyAnimation(pid, lib, "null", ...)
        // calls during OnPlayerConnect. Never execute TASK_PLAY_ANIM for "null" (stalls main thread!).
        if (nameBuf[0] == '\0' ||
            (nameLen == 4 && (nameBuf[0] == 'n' || nameBuf[0] == 'N') &&
             (nameBuf[1] == 'u' || nameBuf[1] == 'U') &&
             (nameBuf[2] == 'l' || nameBuf[2] == 'L') &&
             (nameBuf[3] == 'l' || nameBuf[3] == 'L'))) {
            return;
        }
#if defined(__APPLE__)
        std::string lib(libBuf), name(nameBuf);
        if (playerId == localId) {
            const uint16_t animIdx = findSampAnimId(lib.c_str(), name.c_str());
            if (animIdx > 0) {
                const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now().time_since_epoch()).count();
                const uint8_t dByte = static_cast<uint8_t>(std::max(1.0f, std::min(255.0f, delta)));
                localCustomAnimId = animIdx;
                localCustomAnimFlags = static_cast<uint16_t>(dByte); // bit 15 = 0 -> explicit synced anim for PC & Android
                const int64_t holdMs = (timeMs > 0)
                    ? static_cast<int64_t>(timeMs)
                    : ((loop || freeze) ? 600000LL : 2500LL);
                localCustomAnimUntilMs = nowMs + holdMs;
                localCustomAnimFreeze = freeze;
            }
            runOnMainSync([lib, name, delta, loop, lockX, lockY, freeze, timeMs] {
                GTAIOSMappedEngine::shared().applyLocalAnimation(
                    lib.c_str(), name.c_str(), delta, loop, lockX, lockY, freeze, static_cast<int>(timeMs));
            });
        } else {
            auto it = remotePeds.find(playerId);
            if (it != remotePeds.end() && it->second.ped) {
                void* ped = it->second.ped;
                const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now().time_since_epoch()).count();
                it->second.animMode = 7;
                it->second.syncedAnimId = 0;
                const int64_t holdMs = (timeMs > 0)
                    ? static_cast<int64_t>(timeMs)
                    : ((loop || freeze) ? 600000LL : 2500LL);
                it->second.customAnimUntilMs = nowMs + holdMs;
                runOnMainSync([ped, lib, name, delta, loop, lockX, lockY, freeze, timeMs] {
                    GTAIOSMappedEngine::shared().applyPedAnimation(
                        ped, lib.c_str(), name.c_str(), delta, loop, lockX, lockY, freeze, static_cast<int>(timeMs));
                });
            }
        }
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
#if defined(__APPLE__)
        if (playerId == localId) {
            localCustomAnimId = 0;
            localCustomAnimUntilMs = 0;
            localCustomAnimFreeze = false;
            runOnMainSync([] { GTAIOSMappedEngine::shared().clearLocalAnimations(); });
        } else {
            auto it = remotePeds.find(playerId);
            if (it != remotePeds.end() && it->second.ped) {
                void* ped = it->second.ped;
                it->second.animMode = 0;
                it->second.syncedAnimId = 0;
                it->second.customAnimUntilMs = 0;
                runOnMainSync([ped] { GTAIOSMappedEngine::shared().clearPedAnimations(ped); });
            }
        }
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
        if (it != scriptPickups.end()) oldHandle = it->second.handle;
        int32_t newHandle = 0;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (oldHandle) engine.destroyScriptPickup(oldHandle);
            newHandle = engine.createScriptPickup(modelId, type, x, y, z);
        });
        ScriptPickupEntry entry{};
        entry.handle = newHandle;
        entry.x = x;
        entry.y = y;
        entry.z = z;
        scriptPickups[pickupId] = entry;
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
        int32_t h = it->second.handle;
        if (h) runOnMainSync([h] { GTAIOSMappedEngine::shared().destroyScriptPickup(h); });
#endif
        scriptPickups.erase(it);
    }

    void handlePlayAudioStream(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t urlLen = 0;
        if (!bs.Read(urlLen) || urlLen == 0) return;
        std::string url(urlLen, '\0');
        if (!bs.Read(url.data(), urlLen)) return;
        float x = 0, y = 0, z = 0, radius = 0;
        uint8_t usePos = 0;
        bs.Read(x); bs.Read(y); bs.Read(z); bs.Read(radius); bs.Read(usePos);
#if defined(__APPLE__)
        RLPlayAudioStream(url.c_str(), x, y, z, radius, usePos != 0);
#endif
    }

    void handleStopAudioStream(RPCParameters* params) {
        (void)params;
#if defined(__APPLE__)
        RLStopAudioStream();
#endif
    }

    void handleSetObjectRot(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objectId = 0;
        float rx = 0, ry = 0, rz = 0;
        if (!bs.Read(objectId) || !bs.Read(rx) || !bs.Read(ry) || !bs.Read(rz)) return;
        auto it = worldObjects.find(objectId);
        if (it == worldObjects.end()) return;
        it->second.rxDeg = rx;
        it->second.ryDeg = ry;
        it->second.rzDeg = rz;
        it->second.headingRadians = degreesToRadians(rz);
#if defined(__APPLE__)
        if (it->second.object) {
            void* obj = it->second.object;
            const GTAVec3 pos{it->second.x, it->second.y, it->second.z};
            runOnMainSync([obj, pos, rx, ry, rz] {
                GTAIOSMappedEngine::shared().setEntityTransformEuler(obj, pos, rx, ry, rz, true);
            });
        }
#endif
    }

    void handleMoveObject(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objectId = 0;
        float fromX = 0, fromY = 0, fromZ = 0, toX = 0, toY = 0, toZ = 0, speed = 0;
        if (!bs.Read(objectId) || !bs.Read(fromX) || !bs.Read(fromY) || !bs.Read(fromZ) ||
            !bs.Read(toX) || !bs.Read(toY) || !bs.Read(toZ) || !bs.Read(speed)) return;
        float toRx = -1000.0f, toRy = -1000.0f, toRz = -1000.0f;
        const bool readRot = bs.Read(toRx) && bs.Read(toRy) && bs.Read(toRz);
        auto it = worldObjects.find(objectId);
        if (it == worldObjects.end()) return;
        it->second.x = fromX;
        it->second.y = fromY;
        it->second.z = fromZ;
        it->second.targetX = toX;
        it->second.targetY = toY;
        it->second.targetZ = toZ;
        if (readRot && toRx > -999.0f && toRy > -999.0f && toRz > -999.0f &&
            std::isfinite(toRx) && std::isfinite(toRy) && std::isfinite(toRz)) {
            it->second.hasTargetRot = true;
            it->second.targetRxDeg = toRx;
            it->second.targetRyDeg = toRy;
            it->second.targetRzDeg = toRz;
        } else {
            it->second.hasTargetRot = false;
        }
        it->second.moveSpeed = std::max(0.05f, speed);
        it->second.moving = true;
    }

    void handleSetWorldBounds(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float maxX = 20000.0f, minX = -20000.0f, maxY = 20000.0f, minY = -20000.0f;
        if (!bs.Read(maxX) || !bs.Read(minX) || !bs.Read(maxY) || !bs.Read(minY)) return;
        if (!std::isfinite(maxX) || !std::isfinite(minX) || !std::isfinite(maxY) || !std::isfinite(minY)) return;
        if (minX > maxX) std::swap(minX, maxX);
        if (minY > maxY) std::swap(minY, maxY);
        worldBoundMaxX = maxX; worldBoundMinX = minX;
        worldBoundMaxY = maxY; worldBoundMinY = minY;
        hasWorldBounds = (maxX < 19999.0f || minX > -19999.0f || maxY < 19999.0f || minY > -19999.0f);
    }

    void handleSetPlayerDrunkLevel(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        int32_t level = 0;
        if (!bs.Read(level)) return;
        localDrunkLevel = level;
#if defined(__APPLE__)
        runOnMainSync([level] {
            GTAIOSMappedEngine::shared().setPlayerDrunkLevel(level);
        });
#endif
    }

    void handleSetObjectMaterial(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objId = 0;
        uint8_t matType = 0;
        uint8_t matIndex = 0;
        if (!bs.Read(objId) || !bs.Read(matType) || !bs.Read(matIndex)) return;
        if (matType == 1) {
            int16_t modelId = 0;
            uint8_t txdLen = 0, texLen = 0;
            uint32_t color = 0;
            if (!bs.Read(modelId) || !bs.Read(txdLen)) return;
            if (txdLen > 0) bs.IgnoreBits(static_cast<int>(txdLen) * 8);
            if (!bs.Read(texLen)) return;
            if (texLen > 0) bs.IgnoreBits(static_cast<int>(texLen) * 8);
            (void)bs.Read(color);
        } else if (matType == 2) {
            uint8_t matSize = 0, fontLen = 0, fontSize = 0, bold = 0, align = 0;
            uint32_t fontColor = 0, bgColor = 0;
            if (!bs.Read(matSize) || !bs.Read(fontLen)) return;
            if (fontLen > 0) bs.IgnoreBits(static_cast<int>(fontLen) * 8);
            if (!bs.Read(fontSize) || !bs.Read(bold) || !bs.Read(fontColor) || !bs.Read(bgColor) || !bs.Read(align)) return;
            char textBuf[2048] = {};
            if (stringCompressor) stringCompressor->DecodeString(textBuf, sizeof(textBuf) - 1, &bs);
        }
    }

    void handleNumberPlate(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        uint8_t len = 0;
        if (!bs.Read(vehId) || !bs.Read(len)) return;
        if (len > 32) len = 32;
        char buf[33] = {};
        if (len > 0 && !bs.Read(buf, len)) return;
        buf[len] = '\0';
        auto it = remoteVehicles.find(vehId);
        if (it != remoteVehicles.end()) {
            it->second.numberPlate = buf;
        }
    }

    void handleSetGravity(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float g = 0.008f;
        if (!bs.Read(g) || !std::isfinite(g)) return;
        worldGravity = g;
    }

    void handleDisableRemoteVehicleCollisions(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t disable = 0;
        if (!bs.Read(disable)) return;
        remoteVehicleCollisionsDisabled = (disable != 0);
#if defined(__APPLE__)
        const bool enableCol = !remoteVehicleCollisionsDisabled;
        std::vector<void*> vehs;
        vehs.reserve(remoteVehicles.size());
        for (const auto& kv : remoteVehicles) {
            if (kv.second.vehicle) vehs.push_back(kv.second.vehicle);
        }
        if (!vehs.empty()) {
            runOnMainSync([vehs, enableCol] {
                auto& engine = GTAIOSMappedEngine::shared();
                if (!engine.isWorldRunning()) return;
                for (void* v : vehs) {
                    int32_t vh = engine.getVehicleHandle(v);
                    if (vh) engine.setVehicleCollisionEnabled(vh, enableCol);
                }
            });
        }
#endif
    }

    void handleStopObject(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objectId = 0;
        if (!bs.Read(objectId)) return;
        auto it = worldObjects.find(objectId);
        if (it != worldObjects.end()) it->second.moving = false;
    }

    void handleDeathMessage(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t killerId = kInvalidPlayerId, victimId = kInvalidPlayerId;
        uint8_t reason = 0;
        if (!bs.Read(killerId) || !bs.Read(victimId) || !bs.Read(reason)) return;
        SampKillFeedEntry entry{};
        entry.killerId = killerId;
        entry.victimId = victimId;
        entry.reason = reason;
        KillFeedCallback cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (killerId != kInvalidPlayerId) {
                auto kit = playerDirectory.find(killerId);
                entry.killerName = (kit != playerDirectory.end()) ? kit->second.name : ("Player " + std::to_string(killerId));
            }
            if (victimId != kInvalidPlayerId) {
                auto vit = playerDirectory.find(victimId);
                entry.victimName = (vit != playerDirectory.end()) ? vit->second.name : ("Player " + std::to_string(victimId));
            }
            cb = killFeedCallback;
        }
        if (cb) cb(entry);
    }

    void handleSetPlayerChatBubble(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = 0;
        uint32_t color = 0xFFFFFFFF;
        float drawDist = 30.0f;
        uint32_t durationMs = 5000;
        uint8_t textLen = 0;
        if (!bs.Read(playerId) || !bs.Read(color) || !bs.Read(drawDist) ||
            !bs.Read(durationMs) || !bs.Read(textLen)) return;
        std::string text(textLen, '\0');
        if (textLen > 0 && !bs.Read(text.data(), textLen)) return;
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        auto it = remotePeds.find(playerId);
        if (it != remotePeds.end()) {
            it->second.chatBubble = std::move(text);
            it->second.chatBubbleColor = color;
            it->second.chatBubbleDistance = drawDist;
            it->second.chatBubbleExpiryMs = nowMs + static_cast<int64_t>(std::min<uint32_t>(durationMs, 60000u));
        }
    }

    void handleShowActor(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t actorId = 0;
        int32_t skin = 0;
        float x = 0, y = 0, z = 0, angle = 0, health = 100.0f;
        if (bs.GetNumberOfUnreadBits() >= 31 * 8) {
            uint32_t customSkin = 0;
            if (!bs.Read(actorId) || !bs.Read(skin) || !bs.Read(customSkin) ||
                !bs.Read(x) || !bs.Read(y) || !bs.Read(z) || !bs.Read(angle)) return;
        } else {
            if (!bs.Read(actorId) || !bs.Read(skin) ||
                !bs.Read(x) || !bs.Read(y) || !bs.Read(z) || !bs.Read(angle)) return;
        }
        bs.Read(health);
        auto& st = serverActors[actorId];
        st.actorId = actorId;
        st.skin = (skin >= 0 && skin < 20000) ? skin : 0;
        st.x = x; st.y = y; st.z = z;
        st.headingRadians = degreesToRadians(angle);
        if (!st.ped) {
            st.pendingSpawn = true;
            st.spawnAttempts = 0;
        }
    }

    void handleHideActor(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t actorId = 0;
        if (!bs.Read(actorId)) return;
        auto it = serverActors.find(actorId);
        if (it == serverActors.end()) return;
#if defined(__APPLE__)
        if (it->second.ped) {
            void* ped = it->second.ped;
            PedClothesIOS::shared().unbindPed(ped);
            runOnMainSync([ped] {
                auto& engine = GTAIOSMappedEngine::shared();
                engine.clearPedAnimations(ped);
                engine.destroyRemoteCivilianPed(ped);
            });
        }
#endif
        serverActors.erase(it);
    }

    void handleApplyActorAnimation(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t actorId = 0;
        uint8_t libLen = 0, nameLen = 0;
        if (!bs.Read(actorId) || !bs.Read(libLen) || libLen == 0 || libLen >= 64) return;
        char lib[65] = {};
        if (!bs.Read(lib, libLen)) return;
        if (!bs.Read(nameLen) || nameLen == 0 || nameLen >= 64) return;
        char name[65] = {};
        if (!bs.Read(name, nameLen)) return;
        float delta = 4.1f;
        bool loop = false, lockX = false, lockY = false, freeze = false;
        int32_t timeMs = 0;
        if (!bs.Read(delta) || !bs.Read(loop) || !bs.Read(lockX) ||
            !bs.Read(lockY) || !bs.Read(freeze) || !bs.Read(timeMs)) return;

        auto it = serverActors.find(actorId);
        if (it == serverActors.end()) return;
        auto& st = it->second;
        st.animLib = lib;
        st.animName = name;
        st.animDelta = delta;
        st.animLoop = loop;
        st.animLockX = lockX;
        st.animLockY = lockY;
        st.animFreeze = freeze;
        st.animTime = timeMs;
#if defined(__APPLE__)
        if (st.ped) {
            void* ped = st.ped;
            const std::string animLib(lib);
            const std::string animName(name);
            const float animDelta = delta;
            const bool animLoop = loop;
            const bool animLockX = lockX;
            const bool animLockY = lockY;
            const bool animFreeze = freeze;
            const int32_t animTimeMs = timeMs;
            st.hasPendingAnim = false;
            runOnMainSync([ped, animLib, animName, animDelta, animLoop, animLockX,
                           animLockY, animFreeze, animTimeMs] {
                GTAIOSMappedEngine::shared().applyPedAnimation(
                    ped, animLib.c_str(), animName.c_str(), animDelta, animLoop,
                    animLockX, animLockY, animFreeze, animTimeMs);
            });
        } else {
            st.hasPendingAnim = true;
        }
#endif
    }

    void handleClearActorAnimations(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t actorId = 0;
        if (!bs.Read(actorId)) return;
        auto it = serverActors.find(actorId);
        if (it == serverActors.end()) return;
        it->second.hasPendingAnim = false;
#if defined(__APPLE__)
        if (it->second.ped) {
            void* ped = it->second.ped;
            runOnMainSync([ped] { GTAIOSMappedEngine::shared().clearPedAnimations(ped); });
        }
#endif
    }

    void handleSetActorFacingAngle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t actorId = 0;
        float angle = 0.0f;
        if (!bs.Read(actorId) || !bs.Read(angle)) return;
        auto it = serverActors.find(actorId);
        if (it == serverActors.end()) return;
        it->second.headingRadians = degreesToRadians(angle);
#if defined(__APPLE__)
        if (it->second.ped) {
            void* ped = it->second.ped;
            const float h = it->second.headingRadians;
            runOnMainSync([ped, h] { GTAIOSMappedEngine::shared().setPedHeadingRadians(ped, h, true); });
        }
#endif
    }

    void handleSetActorPos(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t actorId = 0;
        float x = 0.0f, y = 0.0f, z = 0.0f;
        if (!bs.Read(actorId) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
        auto it = serverActors.find(actorId);
        if (it == serverActors.end()) return;
        it->second.x = x; it->second.y = y; it->second.z = z;
#if defined(__APPLE__)
        if (it->second.ped) {
            void* ped = it->second.ped;
            const GTAVec3 pos{x, y, z};
            runOnMainSync([ped, pos] { GTAIOSMappedEngine::shared().setEntityPosition(ped, pos, true); });
        }
#endif
    }

    void handleSetActorHealth(RPCParameters* params) {
        (void)params; // Server actors are invulnerable client-side in SA-MP 0.3.7
    }

    void handleSetPlayerName(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        uint8_t nameLen = 0;
        if (!bs.Read(playerId) || !bs.Read(nameLen) || nameLen > 24) return;
        char nameBuf[25] = {};
        if (nameLen > 0 && !bs.Read(nameBuf, nameLen)) return;
        uint8_t success = 1;
        bs.Read(success);
        if (!success) return;
        std::lock_guard<std::mutex> lock(mutex);
        playerDirectory[playerId].name = std::string(nameBuf, nameLen);
        if (playerId == current.localPlayerId) {
            localNickname = playerDirectory[playerId].name;
        }
    }

    void handleSetPlayerSkillLevel(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        uint32_t skillType = 0;
        uint16_t level = 0;
        if (!bs.Read(playerId) || !bs.Read(skillType) || !bs.Read(level)) return;
        if (skillType > 10) return;
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        if (playerId != localId) return;
#if defined(__APPLE__)
        const int st = static_cast<int>(skillType);
        const int lv = static_cast<int>(level);
        runOnMainSync([st, lv] { GTAIOSMappedEngine::shared().setLocalWeaponSkill(st, lv); });
#endif
    }

    void handleSetPlayerTeam(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        uint8_t team = 0;
        if (!bs.Read(playerId) || !bs.Read(team)) return;
        uint16_t localId = kInvalidPlayerId;
        {
            std::lock_guard<std::mutex> lock(mutex);
            localId = current.localPlayerId;
            if (playerId == localId) {
                localSpawnInfo.team = team;
            } else {
                auto it = remotePeds.find(playerId);
                if (it != remotePeds.end()) it->second.team = team;
            }
        }
    }

    void handleSetPlayerColor(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        uint32_t rgbaColor = 0xFFFFFFFF;
        if (!bs.Read(playerId) || !bs.Read(rgbaColor)) return;
        std::lock_guard<std::mutex> lock(mutex);
        playerDirectory[playerId].color = rgbaColor;
    }

    void handleShowNameTag(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        uint8_t show = 1;
        if (!bs.Read(playerId) || !bs.Read(show)) return;
        std::lock_guard<std::mutex> lock(mutex);
        auto it = remotePeds.find(playerId);
        if (it != remotePeds.end()) {
            it->second.showNameTag = (show != 0);
        }
    }

    void handleSetPlayerVelocity(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float vx = 0.0f, vy = 0.0f, vz = 0.0f;
        if (!bs.Read(vx) || !bs.Read(vy) || !bs.Read(vz)) return;
        if (!std::isfinite(vx) || !std::isfinite(vy) || !std::isfinite(vz)) return;
#if defined(__APPLE__)
        runOnMainSync([vx, vy, vz] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning()) return;
            if (void* ped = engine.findPlayerPed(-1)) {
                engine.setPhysicalMoveSpeed(ped, vx, vy, vz);
            }
        });
#endif
    }

    void handleSetVehicleVelocity(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t turn = 0;
        float vx = 0.0f, vy = 0.0f, vz = 0.0f;
        if (!bs.Read(turn) || !bs.Read(vx) || !bs.Read(vy) || !bs.Read(vz)) return;
        if (!std::isfinite(vx) || !std::isfinite(vy) || !std::isfinite(vz)) return;
#if defined(__APPLE__)
        runOnMainSync([turn, vx, vy, vz] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning()) return;
            int32_t vh = engine.getLocalPlayerVehicleHandle();
            if (!vh) return;
            if (void* veh = engine.getVehicleByHandle(vh)) {
                if (turn) {
                    engine.setPhysicalTurnSpeed(veh, vx, vy, vz);
                } else {
                    engine.setPhysicalMoveSpeed(veh, vx, vy, vz);
                }
            }
        });
#endif
    }

    void handleToggleWidescreen(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t enable = 0;
        if (!bs.Read(enable)) return;
#if defined(__APPLE__)
        const bool on = (enable != 0);
        runOnMainSync([on] { GTAIOSMappedEngine::shared().setWidescreenBorders(on); });
#endif
    }

    void handleRemoveVehicleComponent(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0, compId = 0;
        if (!bs.Read(vehId) || !bs.Read(compId)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end() || !it->second.vehicle) return;
#if defined(__APPLE__)
        void* veh = it->second.vehicle;
        const int cid = static_cast<int>(compId);
        runOnMainSync([veh, cid] {
            auto& engine = GTAIOSMappedEngine::shared();
            int32_t vh = engine.getVehicleHandle(veh);
            if (vh) engine.removeVehicleComponent(vh, cid);
        });
#endif
    }

    void handleLinkVehicleToInterior(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        uint8_t interiorId = 0;
        if (!bs.Read(vehId) || !bs.Read(interiorId)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end() || !it->second.vehicle) return;
#if defined(__APPLE__)
        void* veh = it->second.vehicle;
        const int iid = static_cast<int>(interiorId);
        runOnMainSync([veh, iid] {
            auto& engine = GTAIOSMappedEngine::shared();
            int32_t vh = engine.getVehicleHandle(veh);
            if (vh) engine.linkVehicleToInterior(vh, iid);
        });
#endif
    }

    void handleScmEvent(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = 0;
        int32_t eventType = 0;
        uint32_t p1 = 0, p2 = 0, p3 = 0;
        if (!bs.Read(playerId) || !bs.Read(eventType) || !bs.Read(p1) || !bs.Read(p2) || !bs.Read(p3)) return;
        auto it = remoteVehicles.find(static_cast<uint16_t>(p1));
        if (it == remoteVehicles.end() || !it->second.vehicle) return;
#if defined(__APPLE__)
        void* veh = it->second.vehicle;
        if (eventType == 1) { // EVENT_TYPE_PAINTJOB
            const int pj = static_cast<int>(p2);
            runOnMainSync([veh, pj] {
                auto& engine = GTAIOSMappedEngine::shared();
                int32_t vh = engine.getVehicleHandle(veh);
                if (vh) engine.setVehiclePaintjob(vh, pj);
            });
        } else if (eventType == 2) { // EVENT_TYPE_CARCOMPONENT
            const int comp = static_cast<int>(p2);
            runOnMainSync([veh, comp] {
                auto& engine = GTAIOSMappedEngine::shared();
                int32_t vh = engine.getVehicleHandle(veh);
                if (vh) engine.addVehicleComponent(vh, comp);
            });
        } else if (eventType == 3) { // EVENT_TYPE_CARCOLOR
            it->second.color1 = static_cast<int>(p2);
            it->second.color2 = static_cast<int>(p3);
            const int c1 = static_cast<int>(p2);
            const int c2 = static_cast<int>(p3);
            runOnMainSync([veh, c1, c2] {
                GTAIOSMappedEngine::shared().setVehicleColors(veh, c1, c2);
            });
        } else if (eventType == 4) { // EVENT_ENTEREXIT_MODSHOP
            const int targetInterior = (p2 != 0) ? static_cast<int>(p3) : 0;
            const bool entering = (p2 != 0);
            const bool isLocalVeh = (currentLocalVehicleId == static_cast<uint16_t>(p1));
            runOnMainSync([veh, targetInterior, entering, isLocalVeh] {
                auto& engine = GTAIOSMappedEngine::shared();
                int32_t vh = engine.getVehicleHandle(veh);
                if (vh) engine.linkVehicleToInterior(vh, targetInterior);
                if (isLocalVeh) {
                    engine.setPlayerInterior(targetInterior);
                    engine.setPlayerControllable(!entering);
                }
            });
        }
#endif
    }

    void handleSetVehicleTireStatus(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        uint8_t tires = 0;
        if (!bs.Read(vehId) || !bs.Read(tires)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        it->second.tireStatus = tires;
        it->second.hasDamageStatus = true;
#if defined(__APPLE__)
        if (it->second.vehicle) {
            void* veh = it->second.vehicle;
            runOnMainSync([veh, tires] {
                auto& engine = GTAIOSMappedEngine::shared();
                int32_t vh = engine.getVehicleHandle(veh);
                if (vh) engine.setVehicleTireStatus(vh, tires);
            });
        }
#endif
    }

    void handleAttachTrailerToVehicle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t trailerId = 0, vehId = 0;
        if (!bs.Read(trailerId) || !bs.Read(vehId)) return;
        auto tit = remoteVehicles.find(trailerId);
        auto vit = remoteVehicles.find(vehId);
        if (tit == remoteVehicles.end() || vit == remoteVehicles.end()) return;
        vit->second.trailerId = trailerId;
#if defined(__APPLE__)
        if (tit->second.vehicle && vit->second.vehicle) {
            void* trVeh = tit->second.vehicle;
            void* cabVeh = vit->second.vehicle;
            runOnMainSync([trVeh, cabVeh] {
                auto& engine = GTAIOSMappedEngine::shared();
                int32_t th = engine.getVehicleHandle(trVeh);
                int32_t ch = engine.getVehicleHandle(cabVeh);
                if (th && ch) engine.attachTrailerToCab(th, ch);
            });
        }
#endif
    }

    void handleDetachTrailerFromVehicle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        if (!bs.Read(vehId)) return;
        auto vit = remoteVehicles.find(vehId);
        if (vit == remoteVehicles.end()) return;
        const uint16_t prevTrailerId = vit->second.trailerId;
        vit->second.trailerId = 0;
#if defined(__APPLE__)
        if (prevTrailerId != 0 && vit->second.vehicle) {
            auto tit = remoteVehicles.find(prevTrailerId);
            if (tit != remoteVehicles.end() && tit->second.vehicle) {
                void* trVeh = tit->second.vehicle;
                void* cabVeh = vit->second.vehicle;
                runOnMainSync([trVeh, cabVeh] {
                    auto& engine = GTAIOSMappedEngine::shared();
                    int32_t th = engine.getVehicleHandle(trVeh);
                    int32_t ch = engine.getVehicleHandle(cabVeh);
                    if (th && ch) engine.detachTrailerFromCab(th, ch);
                });
            }
        }
#endif
    }

    void handleSetVehicleParams(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        uint8_t objective = 0, doorsLocked = 0;
        if (!bs.Read(vehId) || !bs.Read(objective) || !bs.Read(doorsLocked)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        it->second.paramObjective = static_cast<int>(objective);
        it->second.paramDoors = static_cast<int>(doorsLocked);
        it->second.hasParamsEx = true;
#if defined(__APPLE__)
        if (it->second.vehicle) {
            void* veh = it->second.vehicle;
            const int doors = static_cast<int>(doorsLocked);
            runOnMainSync([veh, doors] {
                auto& engine = GTAIOSMappedEngine::shared();
                int32_t vh = engine.getVehicleHandle(veh);
                if (vh) engine.setVehicleParams(vh, -1, -1, doors);
            });
        }
#endif
    }

    void handleRemoveBuilding(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint32_t modelIdRaw = 0;
        float x = 0.0f, y = 0.0f, z = 0.0f, radius = 0.0f;
        if (!bs.Read(modelIdRaw) || !bs.Read(x) || !bs.Read(y) || !bs.Read(z) || !bs.Read(radius)) return;
        if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z) || !std::isfinite(radius) || radius <= 0.0f) return;
        const int32_t modelId = static_cast<int32_t>(modelIdRaw);
        bool appliedNow = false;
#if defined(__APPLE__)
        runOnMainSync([modelId, x, y, z, radius, &appliedNow] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (engine.isWorldRunning()) {
                engine.removeBuildingInSphere(modelId, x, y, z, radius);
                appliedNow = true;
            }
        });
#endif
        if (removedBuildings.size() < 1000) {
            removedBuildings.push_back({ modelId, x, y, z, radius, appliedNow });
        }
    }

    void handleAttachObjectToPlayer(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objId = 0, playerId = kInvalidPlayerId;
        float ox = 0.0f, oy = 0.0f, oz = 0.0f, rx = 0.0f, ry = 0.0f, rz = 0.0f;
        if (!bs.Read(objId) || !bs.Read(playerId) ||
            !bs.Read(ox) || !bs.Read(oy) || !bs.Read(oz) ||
            !bs.Read(rx) || !bs.Read(ry) || !bs.Read(rz)) return;
        auto oit = worldObjects.find(objId);
        if (oit == worldObjects.end() || !oit->second.object) return;
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        void* obj = oit->second.object;
        void* remotePed = nullptr;
        const bool isLocal = (playerId == localId);
        if (!isLocal) {
            auto pit = remotePeds.find(playerId);
            if (pit == remotePeds.end() || !pit->second.ped) return;
            remotePed = pit->second.ped;
        }
#if defined(__APPLE__)
        runOnMainSync([obj, remotePed, isLocal, ox, oy, oz, rx, ry, rz] {
            auto& engine = GTAIOSMappedEngine::shared();
            void* targetPed = isLocal ? engine.findPlayerPed(-1) : remotePed;
            if (targetPed) {
                engine.attachObjectToPed(obj, targetPed, ox, oy, oz, rx, ry, rz);
            }
        });
#endif
    }

    void handleAttachCameraToObject(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t objId = kInvalidPlayerId;
        if (!bs.Read(objId)) return;
        attachedCameraObjectId = objId;
        auto oit = worldObjects.find(objId);
        if (oit == worldObjects.end()) return;
        const float cx = oit->second.x, cy = oit->second.y, cz = oit->second.z;
#if defined(__APPLE__)
        runOnMainSync([cx, cy, cz] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (engine.isWorldRunning()) {
                RLNotifyServerCameraActive();
                engine.setCameraPos(cx, cy, cz);
            }
        });
#endif
    }

    void handleAddGangZone(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t zoneId = 0;
        float minX = 0.0f, minY = 0.0f, maxX = 0.0f, maxY = 0.0f;
        uint32_t color = 0;
        if (!bs.Read(zoneId) || !bs.Read(minX) || !bs.Read(minY) ||
            !bs.Read(maxX) || !bs.Read(maxY) || !bs.Read(color)) return;
        if (!std::isfinite(minX) || !std::isfinite(minY) || !std::isfinite(maxX) || !std::isfinite(maxY)) return;
        SampGangZone gz{};
        gz.id = zoneId;
        gz.minX = minX;
        gz.minY = minY;
        gz.maxX = maxX;
        gz.maxY = maxY;
        gz.color = color;
        gz.flashing = false;
        std::lock_guard<std::mutex> lock(mutex);
        gangZonesMap[zoneId] = gz;
    }

    void handleRemoveGangZone(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t zoneId = 0;
        if (!bs.Read(zoneId)) return;
        std::lock_guard<std::mutex> lock(mutex);
        gangZonesMap.erase(zoneId);
    }

    void handleFlashGangZone(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t zoneId = 0;
        uint32_t flashColor = 0;
        if (!bs.Read(zoneId) || !bs.Read(flashColor)) return;
        std::lock_guard<std::mutex> lock(mutex);
        auto it = gangZonesMap.find(zoneId);
        if (it != gangZonesMap.end()) {
            it->second.flashColor = flashColor;
            it->second.flashing = true;
        }
    }

    void handleStopFlashGangZone(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t zoneId = 0;
        if (!bs.Read(zoneId)) return;
        std::lock_guard<std::mutex> lock(mutex);
        auto it = gangZonesMap.find(zoneId);
        if (it != gangZonesMap.end()) {
            it->second.flashing = false;
        }
    }

    void handleSetPlayerAttachedObject(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = 0;
        uint32_t slot = 0;
        bool create = false;
        if (!bs.Read(playerId) || !bs.Read(slot) || !bs.Read(create)) return;
        if (slot >= 10) return;
        const uint32_t key = (static_cast<uint32_t>(playerId) << 8) | (slot & 0xFFu);
        auto it = attachedObjects.find(key);
        if (it != attachedObjects.end()) {
#if defined(__APPLE__)
            {
                std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                renderAttachedObjects.erase(key);
            }
            if (it->second.object) {
                void* obj = it->second.object;
                it->second.object = nullptr;
                runOnMainSync([obj] { GTAIOSMappedEngine::shared().destroyWorldObject(obj); });
            }
#endif
            attachedObjects.erase(it);
        }
        if (!create) return;
        uint32_t modelId = 0, boneId = 1;
        float ox = 0, oy = 0, oz = 0, rx = 0, ry = 0, rz = 0, sx = 1, sy = 1, sz = 1;
        uint32_t col1 = 0, col2 = 0;
        if (!bs.Read(modelId) || !bs.Read(boneId) ||
            !bs.Read(ox) || !bs.Read(oy) || !bs.Read(oz) ||
            !bs.Read(rx) || !bs.Read(ry) || !bs.Read(rz) ||
            !bs.Read(sx) || !bs.Read(sy) || !bs.Read(sz)) return;
        bs.Read(col1);
        bs.Read(col2);
        if (modelId == 0 || modelId >= 20000) return;
        AttachedObjectSlot ao{};
        ao.modelId = static_cast<int32_t>(modelId);
        ao.boneId = static_cast<int32_t>(boneId);
        ao.ox = ox; ao.oy = oy; ao.oz = oz;
        ao.rx = rx; ao.ry = ry; ao.rz = rz;
        ao.sx = (std::isfinite(sx) && sx > 0.05f) ? sx : 1.0f;
        ao.sy = (std::isfinite(sy) && sy > 0.05f) ? sy : 1.0f;
        ao.sz = (std::isfinite(sz) && sz > 0.05f) ? sz : 1.0f;
        ao.col1 = col1;
        ao.col2 = col2;
        ao.pendingSpawn = true;
        attachedObjects[key] = ao;
    }

    void handleCreateExplosion(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        float x = 0, y = 0, z = 0, radius = 0;
        int32_t type = 0;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z) || !bs.Read(type)) return;
        bs.Read(radius);
#if defined(__APPLE__)
        runOnMainSync([x, y, z, type] {
            GTAIOSMappedEngine::shared().createExplosion(x, y, z, type);
        });
#endif
    }

    void handleSetFightingStyle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = 0;
        uint8_t style = 4;
        if (!bs.Read(playerId) || !bs.Read(style)) return;
#if defined(__APPLE__)
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        if (playerId == localId) {
            runOnMainSync([style] { GTAIOSMappedEngine::shared().setLocalFightingStyle(style); });
        }
#endif
    }

    void handleSetPlayerWantedLevel(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t level = 0;
        if (!bs.Read(level)) return;
#if defined(__APPLE__)
        runOnMainSync([level] { GTAIOSMappedEngine::shared().setPlayerWantedLevel(level); });
#endif
    }

    void handleCreate3DTextLabel(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        Samp3DTextLabel label{};
        uint8_t testLOS = 0;
        if (!bs.Read(label.id) || !bs.Read(label.color) ||
            !bs.Read(label.x) || !bs.Read(label.y) || !bs.Read(label.z) ||
            !bs.Read(label.distance) || !bs.Read(testLOS) ||
            !bs.Read(label.attachedPlayerId) || !bs.Read(label.attachedVehicleId)) {
            return;
        }
        char buf[2049] = {};
        if (stringCompressor) {
            stringCompressor->DecodeString(buf, sizeof(buf) - 1, &bs);
        }
        buf[sizeof(buf) - 1] = '\0';
        label.text = buf;
        std::lock_guard<std::mutex> lock(mutex);
        if (label.text.empty()) {
            text3DLabelsMap.erase(label.id);
        } else {
            text3DLabelsMap[label.id] = std::move(label);
        }
    }

    void handleDelete3DTextLabel(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t labelId = 0;
        if (!bs.Read(labelId)) return;
        // RPC 58 (RPC_ScrUpdate3DTextLabel) deletes when only labelId (16 bits) is sent,
        // or updates color + compressed text in-place when extra payload is present.
        if (params->numberOfBitsOfData >= 48) {
            uint32_t newColor = 0;
            if (bs.Read(newColor)) {
                char buf[2049] = {};
                if (stringCompressor) {
                    stringCompressor->DecodeString(buf, sizeof(buf) - 1, &bs);
                }
                buf[sizeof(buf) - 1] = '\0';
                std::lock_guard<std::mutex> lock(mutex);
                auto it = text3DLabelsMap.find(labelId);
                if (it != text3DLabelsMap.end()) {
                    it->second.color = newColor;
                    it->second.text = buf;
                    if (it->second.text.empty()) text3DLabelsMap.erase(it);
                }
                return;
            }
        }
        std::lock_guard<std::mutex> lock(mutex);
        text3DLabelsMap.erase(labelId);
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
        // RPC callbacks run on RakNet's worker thread. Keep handle bookkeeping
        // synchronized and perform the actual GTA script calls on the game thread.
        std::lock_guard<std::mutex> lock(scriptMapIconsMutex);
        int32_t oldHandle = 0;
        auto it = scriptMapIcons.find(iconSlot);
        if (it != scriptMapIcons.end()) oldHandle = it->second;
        int32_t newHandle = 0;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning()) return;
            if (oldHandle) engine.destroyScriptMapIcon(oldHandle);
            newHandle = engine.createScriptMapIcon(x, y, z, static_cast<int>(iconType));
        });
        if (newHandle) scriptMapIcons[iconSlot] = newHandle;
        else scriptMapIcons.erase(iconSlot);
#endif
    }

    void handleRemovePlayerMapIcon(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t iconSlot = 0;
        if (!bs.Read(iconSlot)) return;
        int32_t h = 0;
        {
            std::lock_guard<std::mutex> lock(scriptMapIconsMutex);
            auto it = scriptMapIcons.find(iconSlot);
            if (it == scriptMapIcons.end()) return;
            h = it->second;
            scriptMapIcons.erase(it);
        }
#if defined(__APPLE__)
        runOnMainSync([h] {
            if (GTAIOSMappedEngine::shared().isWorldRunning()) {
                GTAIOSMappedEngine::shared().destroyScriptMapIcon(h);
            }
        });
#endif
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

    void handleSetVehicleParamsEx(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        uint8_t engine = 0xFF, lights = 0xFF, alarm = 0xFF, doors = 0xFF;
        uint8_t bonnet = 0xFF, boot = 0xFF, objective = 0xFF, siren = 0xFF;
        if (!bs.Read(vehId) || !bs.Read(engine) || !bs.Read(lights) || !bs.Read(alarm) || !bs.Read(doors)) return;
        bs.Read(bonnet);
        bs.Read(boot);
        bs.Read(objective);
        bs.Read(siren);
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        const int eng = (engine == 0 || engine == 1) ? static_cast<int>(engine) : -1;
        const int lgt = (lights == 0 || lights == 1) ? static_cast<int>(lights) : -1;
        const int alm = (alarm == 0 || alarm == 1) ? static_cast<int>(alarm) : -1;
        const int lck = (doors == 0 || doors == 1) ? static_cast<int>(doors) : -1;
        const int bnt = (bonnet == 0 || bonnet == 1) ? static_cast<int>(bonnet) : -1;
        const int bot = (boot == 0 || boot == 1) ? static_cast<int>(boot) : -1;
        const int obj = (objective == 0 || objective == 1) ? static_cast<int>(objective) : -1;
        const int srn = (siren == 0 || siren == 1) ? static_cast<int>(siren) : -1;
        auto& st = it->second;
        if (eng >= 0) st.paramEngine = eng;
        if (lgt >= 0) st.paramLights = lgt;
        if (alm >= 0) st.paramAlarm = alm;
        if (lck >= 0) st.paramDoors = lck;
        if (bnt >= 0) st.paramBonnet = bnt;
        if (bot >= 0) st.paramBoot = bot;
        if (obj >= 0) st.paramObjective = obj;
        if (srn >= 0) st.paramSiren = srn;
        st.hasParamsEx = true;
#if defined(__APPLE__)
        if (st.vehicle) {
            void* veh = st.vehicle;
            runOnMainSync([veh, eng, lgt, alm, lck, srn] {
                auto& engineObj = GTAIOSMappedEngine::shared();
                int32_t handle = engineObj.getVehicleHandle(veh);
                if (handle) engineObj.setVehicleParamsEx(handle, eng, lgt, alm, lck, srn);
            });
        }
#endif
    }

    void handleDamageVehicle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        uint32_t panels = 0, doors = 0;
        uint8_t lights = 0, tires = 0;
        if (!bs.Read(vehId) || !bs.Read(panels) || !bs.Read(doors) ||
            !bs.Read(lights) || !bs.Read(tires)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        auto& st = it->second;
        st.panelStatus = panels;
        st.doorStatus = doors;
        st.lightStatus = lights;
        st.tireStatus = tires;
        st.hasDamageStatus = true;
#if defined(__APPLE__)
        if (st.vehicle) {
            void* veh = st.vehicle;
            runOnMainSync([veh, panels, doors, lights, tires] {
                auto& engineObj = GTAIOSMappedEngine::shared();
                int32_t handle = engineObj.getVehicleHandle(veh);
                if (handle) engineObj.setVehicleDamageStatus(handle, panels, doors, lights, tires);
            });
        }
#endif
    }

    void handleEnterVehicle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId, vehId = 0;
        uint8_t isPassenger = 0;
        if (!bs.Read(playerId) || !bs.Read(vehId) || !bs.Read(isPassenger)) return;
        auto pit = remotePeds.find(playerId);
        if (pit == remotePeds.end()) return;
        const uint8_t seat = isPassenger ? 1 : 0;
        pit->second.inVehicleId = vehId;
        pit->second.seatId = seat;
        pit->second.seatedInVehicle = false;
#if defined(__APPLE__)
        auto vit = remoteVehicles.find(vehId);
        if (pit->second.ped && vit != remoteVehicles.end() && vit->second.vehicle) {
            void* ped = pit->second.ped;
            void* veh = vit->second.vehicle;
            bool seatedOk = false;
            runOnMainSync([ped, veh, seat, &seatedOk] {
                seatedOk = GTAIOSMappedEngine::shared().putPedInVehicle(ped, veh, static_cast<int>(seat));
            });
            if (seatedOk) pit->second.seatedInVehicle = true;
        }
#endif
    }

    void handleExitVehicle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId, vehId = 0;
        if (!bs.Read(playerId) || !bs.Read(vehId)) return;
        (void)vehId;
        auto pit = remotePeds.find(playerId);
        if (pit == remotePeds.end()) return;
        const bool wasSeated = pit->second.seatedInVehicle || pit->second.inVehicleId != 0;
        pit->second.inVehicleId = 0;
        pit->second.seatId = 0;
        pit->second.seatedInVehicle = false;
#if defined(__APPLE__)
        if (wasSeated && pit->second.ped) {
            void* ped = pit->second.ped;
            const float x = pit->second.x, y = pit->second.y, z = pit->second.z;
            runOnMainSync([ped, x, y, z] {
                GTAIOSMappedEngine::shared().removePedFromVehicle(ped, x, y, z);
            });
        }
#endif
    }

    void handleUpdateScoresPingsIPs(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData <= 0) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        const int count = (params->numberOfBitsOfData / 8) / 10;
        std::lock_guard<std::mutex> lock(mutex);
        for (int i = 0; i < count; ++i) {
            uint16_t pid = kInvalidPlayerId;
            int32_t score = 0, ping = 0;
            if (!bs.Read(pid) || !bs.Read(score) || !bs.Read(ping)) break;
            auto& entry = playerDirectory[pid];
            entry.score = score;
            entry.ping = ping;
            if (pid == current.localPlayerId && entry.name.empty()) {
                entry.name = localNickname;
            }
        }
    }

    void handleShowTextDraw(RPCParameters* params) {
        if (!params || !params->input || params->numberOfBitsOfData < 65 * 8) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t tdId = 0;
        TextDrawTransmitRaw raw{};
        uint16_t textLen = 0;
        if (!bs.Read(tdId) || !bs.Read(reinterpret_cast<char*>(&raw), sizeof(raw)) || !bs.Read(textLen)) return;
        if (textLen > 1024) textLen = 1024;
        char textBuf[1025] = {};
        if (textLen > 0 && !bs.Read(textBuf, textLen)) return;
        textBuf[textLen] = '\0';

        SampTextDraw td{};
        td.id = tdId;
        td.visible = true;
        td.selectable = (raw.selectable != 0);
        td.hasBox = (raw.flags & 0x01) != 0;
        if (raw.flags & 0x08) td.align = 2;
        else if (raw.flags & 0x04) td.align = 3;
        else td.align = 1;
        td.x = std::isfinite(raw.x) ? raw.x : 0.0f;
        td.y = std::isfinite(raw.y) ? raw.y : 0.0f;
        td.width = std::isfinite(raw.lineWidth) ? raw.lineWidth : 0.0f;
        td.height = std::isfinite(raw.lineHeight) ? raw.lineHeight : 0.0f;
        td.letterWidth = std::isfinite(raw.letterWidth) ? raw.letterWidth : 0.4f;
        td.letterHeight = std::isfinite(raw.letterHeight) ? raw.letterHeight : 1.0f;
        td.letterColor = raw.letterColor;
        td.boxColor = raw.boxColor;
        td.text = textBuf;
        {
            std::lock_guard<std::mutex> lock(mutex);
            textDraws[tdId] = std::move(td);
        }
        emitTextDraws();
    }

    void handleHideTextDraw(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t tdId = 0;
        if (!bs.Read(tdId)) return;
        {
            std::lock_guard<std::mutex> lock(mutex);
            textDraws.erase(tdId);
        }
        emitTextDraws();
    }

    void handleTextDrawSetString(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t tdId = 0, textLen = 0;
        if (!bs.Read(tdId) || !bs.Read(textLen) || textLen > 1024) return;
        char textBuf[1025] = {};
        if (textLen > 0 && !bs.Read(textBuf, textLen)) return;
        textBuf[textLen] = '\0';
        bool updated = false;
        {
            std::lock_guard<std::mutex> lock(mutex);
            auto it = textDraws.find(tdId);
            if (it != textDraws.end()) {
                it->second.text = textBuf;
                updated = true;
            }
        }
        if (updated) emitTextDraws();
    }

    void handleSelectTextDraw(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        bool enable = false;
        uint32_t hoverColor = 0;
        if (!bs.Read(enable)) return;
        bs.Read(hoverColor);
        {
            std::lock_guard<std::mutex> lock(mutex);
            textDrawSelectMode = enable;
        }
        emitTextDraws();
    }

    void handleWorldPlayerDeath(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t playerId = kInvalidPlayerId;
        if (!bs.Read(playerId)) return;
        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;

        // RPC 166 is a death notification, not a stream removal. Keep the player
        // in the pool so a later WorldPlayerAdd/respawn can reuse the same state.
        it->second.health = 0.0f;
        it->second.armour = 0.0f;
        it->second.animMode = 0;
        it->second.lastSyncMs = 0;
#if defined(__APPLE__)
        void* ped = it->second.ped;
        if (ped) {
            runOnMainSync([ped] {
                GTAIOSMappedEngine::shared().clearPedAnimations(ped);
            });
        }
#endif
    }

    void removeRemotePlayer(uint16_t playerId) {
        for (auto ait = attachedObjects.begin(); ait != attachedObjects.end(); ) {
            if (static_cast<uint16_t>(ait->first >> 8) == playerId) {
#if defined(__APPLE__)
                {
                    std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                    renderAttachedObjects.erase(ait->first);
                }
                if (ait->second.object) {
                    void* obj = ait->second.object;
                    runOnMainSync([obj] { GTAIOSMappedEngine::shared().destroyWorldObject(obj); });
                }
#endif
                ait = attachedObjects.erase(ait);
            } else {
                ++ait;
            }
        }
        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
#if defined(__APPLE__)
        int32_t markerHandle = 0;
        {
            std::lock_guard<std::mutex> lock(globalPlayerMarkersMutex);
            auto markerIt = globalPlayerMarkers.find(playerId);
            if (markerIt != globalPlayerMarkers.end()) {
                markerHandle = markerIt->second;
                globalPlayerMarkers.erase(markerIt);
            }
        }
        if (markerHandle) {
            runOnMainSync([markerHandle] {
                GTAIOSMappedEngine::shared().destroyScriptMapIcon(markerHandle);
            });
        }
        if (it->second.ped) {
            void* ped = it->second.ped;
            removeRenderPed(ped);
            PedClothesIOS::shared().unbindPed(ped);
            WeaponSkinIOS::shared().unbindPed(ped);
            runOnMainSync([ped] {
                auto& engine = GTAIOSMappedEngine::shared();
                engine.clearPedAnimations(ped);
                engine.destroyRemoteCivilianPed(ped);
            });
        }
        PedClothesIOS::shared().clearPlayer(playerId);
        WeaponSkinIOS::shared().clearPlayer(playerId);
#endif
        remotePeds.erase(it);
        updateGameplayStatus("Remote player left stream.");
    }

    void clearRemotePlayers() {
#if defined(__APPLE__)
        {
            std::lock_guard<std::mutex> lock(renderPedPosesMutex);
            renderPedPoses.clear();
            renderVehiclePoses.clear();
            renderAttachedObjects.clear();
        }
        std::vector<void*> peds;
        for (auto& entry : remotePeds) if (entry.second.ped) peds.push_back(entry.second.ped);
        for (auto& entry : serverActors) if (entry.second.ped) peds.push_back(entry.second.ped);
        std::vector<void*> vehs;
        for (auto& entry : remoteVehicles) if (entry.second.vehicle) vehs.push_back(entry.second.vehicle);
        std::vector<void*> objs;
        for (auto& entry : worldObjects) if (entry.second.object) objs.push_back(entry.second.object);
        for (auto& entry : attachedObjects) if (entry.second.object) objs.push_back(entry.second.object);
        std::vector<int32_t> pickups;
        for (auto& entry : scriptPickups) if (entry.second.handle) pickups.push_back(entry.second.handle);
        std::vector<int32_t> icons;
        for (auto& entry : scriptMapIcons) if (entry.second) icons.push_back(entry.second);
        std::vector<int32_t> globalMarkers;
        {
            std::lock_guard<std::mutex> lock(globalPlayerMarkersMutex);
            for (auto& entry : globalPlayerMarkers) if (entry.second) globalMarkers.push_back(entry.second);
        }
        const int32_t cp = activeCheckpointHandle;
        const int32_t rcp = activeRaceCheckpointHandle;
        RLStopAudioStream();
        if (!peds.empty() || !vehs.empty() || !objs.empty() || !pickups.empty() || !icons.empty() ||
            !globalMarkers.empty() || cp || rcp) {
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                for (void* ped : peds) {
                    engine.clearPedAnimations(ped);
                    engine.destroyRemoteCivilianPed(ped);
                }
                for (void* veh : vehs) engine.destroyVehicle(veh);
                engine.destroyAllPoolVehicles();
                for (void* obj : objs) engine.destroyWorldObject(obj);
                for (int32_t p : pickups) engine.destroyScriptPickup(p);
                for (int32_t m : icons) engine.destroyScriptMapIcon(m);
                for (int32_t m : globalMarkers) engine.destroyScriptMapIcon(m);
                if (cp) engine.destroyScriptCheckpoint(cp);
                if (rcp) engine.destroyScriptCheckpoint(rcp);
            });
        }
#endif
        activeCheckpointHandle = 0;
        activeRaceCheckpointHandle = 0;
        scriptPickups.clear();
        serverActors.clear();
        attachedObjects.clear();
#if defined(__APPLE__)
        PedClothesIOS::shared().clearAll();
        WeaponSkinIOS::shared().clearAll();
#endif
        {
            std::lock_guard<std::mutex> lock(mutex);
            text3DLabelsMap.clear();
        }
        {
            std::lock_guard<std::mutex> lock(scriptMapIconsMutex);
            scriptMapIcons.clear();
        }
        {
            std::lock_guard<std::mutex> lock(globalPlayerMarkersMutex);
            globalPlayerMarkers.clear();
        }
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
        if (modelId < 400 || modelId >= 20000) return;

        auto& st = remoteVehicles[vehId];
#if defined(__APPLE__)
        if (st.vehicle) {
            void* oldVeh = st.vehicle;
            st.vehicle = nullptr;
            removeRenderVehicle(oldVeh);
            runOnMainSync([oldVeh] { GTAIOSMappedEngine::shared().destroyVehicle(oldVeh); });
        }
#endif
        st.vehicleId = vehId;
        st.modelId = modelId;
        st.x = x; st.y = y; st.z = z;
        st.headingRadians = degreesToRadians(angle);
        st.color1 = c1;
        st.color2 = c2;
        st.health = health;
        st.pendingSpawn = true;
        st.spawnAttempts = 0;
    }

    void handleWorldVehicleRemove(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vehId = 0;
        if (!bs.Read(vehId)) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        if (prevSyncedVehicleId == vehId) prevSyncedVehicleId = 0;
        if (currentLocalVehicleId == vehId) currentLocalVehicleId = 0;
#if defined(__APPLE__)
        std::vector<std::pair<void*, GTAVec3>> seatedPeds;
        for (auto& pkv : remotePeds) {
            if (pkv.second.inVehicleId == vehId) {
                pkv.second.inVehicleId = 0;
                pkv.second.seatId = 0;
                pkv.second.seatedInVehicle = false;
                if (pkv.second.ped) {
                    seatedPeds.push_back({pkv.second.ped, {pkv.second.x, pkv.second.y, pkv.second.z}});
                }
            }
            if (pkv.second.surfingVehicleId == vehId) {
                pkv.second.surfingVehicleId = 0;
            }
        }
        if (it->second.vehicle) {
            void* veh = it->second.vehicle;
            removeRenderVehicle(veh);
            runOnMainSync([veh, seatedPeds] {
                auto& engine = GTAIOSMappedEngine::shared();
                for (const auto& sp : seatedPeds) {
                    engine.removePedFromVehicle(sp.first, sp.second.x, sp.second.y, sp.second.z);
                }
                engine.destroyVehicle(veh);
            });
        }
#endif
        remoteVehicles.erase(it);
    }

    void handleVehicleSync(Packet* packet) {
        if (!packet || !packet->data || packet->length < 24) return;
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
        float vx = 0.0f, vy = 0.0f, vz = 0.0f;
        uint16_t carHp = 1000;
        if (!bs.Read(pktId) || pktId != kPktVehicleSync || !bs.Read(playerId) || !bs.Read(vehId)) return;
        if (!bs.Read(lr) || !bs.Read(ud) || !bs.Read(keys)) return;
        // Incoming ID_VEHICLE_SYNC uses compressed normalized quaternion (ReadNormQuat), matching Android netgame.cpp!
        if (!bs.ReadNormQuat(qw, qx, qy, qz)) return;
        if (!bs.Read(x) || !bs.Read(y) || !bs.Read(z)) return;
        bs.ReadVector(vx, vy, vz);
        bool hasHp = bs.Read(carHp);
        uint8_t driverHealthArmour = 0;
        bool hasDriverHA = bs.Read(driverHealthArmour);
        uint8_t driverWeapon = 0;
        bool hasDriverWep = bs.Read(driverWeapon);
        bool sirenOn = false;
        bool hasSiren = bs.ReadCompressed(sirenOn);
        bool landingGear = false;
        (void)bs.ReadCompressed(landingGear);
        bool hasTrainSpeed = false;
        if (bs.ReadCompressed(hasTrainSpeed) && hasTrainSpeed) {
            uint16_t trainSpeedRaw = 0;
            bs.Read(trainSpeedRaw);
        }
        bool hasTrailer = false;
        uint16_t trailerId = 0;
        if (bs.ReadCompressed(hasTrailer) && hasTrailer) {
            bs.Read(trailerId);
        }

        if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) return;
        if (!std::isfinite(vx) || !std::isfinite(vy) || !std::isfinite(vz)) { vx = vy = vz = 0.0f; }
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        const float upX = 2.0f * (qx * qy + qz * qw);
        const float upY = -qx * qx + qy * qy - qz * qz + qw * qw;
        const float yaw = std::atan2(-upX, upY);
        it->second.x = x; it->second.y = y; it->second.z = z;
        it->second.qw = qw; it->second.qx = qx; it->second.qy = qy; it->second.qz = qz;
        it->second.vx = vx; it->second.vy = vy; it->second.vz = vz;
        it->second.headingRadians = yaw;
        it->second.lastSyncMs = nowMs;
        it->second.hasQuatSync = true;
        if (hasHp) it->second.health = static_cast<float>(carHp);
        const bool sirenChanged = hasSiren && (sirenOn != it->second.sirenOn);
        if (hasSiren) it->second.sirenOn = sirenOn;
        if (hasTrailer) it->second.trailerId = trailerId;
#if defined(__APPLE__)
        void* veh = it->second.vehicle;
        void* driverPed = nullptr;
        bool needSeatDriver = false;
        auto pit = remotePeds.find(playerId);
        if (pit != remotePeds.end()) {
            pit->second.x = x;
            pit->second.y = y;
            pit->second.z = z;
            pit->second.headingRadians = yaw;
            pit->second.lastSyncMs = nowMs;
            if (hasDriverHA) {
                const uint8_t hpNib = (driverHealthArmour >> 4) & 0x0F;
                const uint8_t arNib = driverHealthArmour & 0x0F;
                pit->second.health = (hpNib == 0x0F) ? 100.0f : static_cast<float>(hpNib * 7);
                pit->second.armour = (arNib == 0x0F) ? 100.0f : static_cast<float>(arNib * 7);
            }
            if (hasDriverWep) {
                pit->second.weapon = driverWeapon & 0x3Fu;
            }
            if (pit->second.inVehicleId != vehId || pit->second.seatId != 0 || !pit->second.seatedInVehicle) {
                pit->second.inVehicleId = vehId;
                pit->second.seatId = 0;
                pit->second.seatedInVehicle = false;
                needSeatDriver = (pit->second.ped != nullptr && veh != nullptr);
            }
            driverPed = pit->second.ped;
            if (!driverPed) pit->second.pendingSpawn = true;
        }
        if (veh) {
            const float hp = it->second.health;
            const float distFromRender = it->second.hasRenderTransform
                ? std::hypot(x - it->second.renderX, y - it->second.renderY)
                : 999.0f;
            const bool snapVeh = (!it->second.hasRenderTransform || distFromRender > 12.0f);
            if (snapVeh) {
                it->second.renderX = x;
                it->second.renderY = y;
                it->second.renderZ = z;
                it->second.renderQw = qw;
                it->second.renderQx = qx;
                it->second.renderQy = qy;
                it->second.renderQz = qz;
                it->second.hasRenderTransform = true;
            }
            if (driverPed) {
                removeRenderPed(driverPed);
            }
            {
                std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                auto& vpose = renderVehiclePoses[veh];
                vpose.targetX = x;
                vpose.targetY = y;
                vpose.targetZ = z;
                vpose.targetQw = qw;
                vpose.targetQx = qx;
                vpose.targetQy = qy;
                vpose.targetQz = qz;
                vpose.vx = vx;
                vpose.vy = vy;
                vpose.vz = vz;
                vpose.lastSyncMs = nowMs;
                vpose.driverPed = driverPed;
                if (!vpose.hasRenderTransform || snapVeh) {
                    vpose.renderX = x;
                    vpose.renderY = y;
                    vpose.renderZ = z;
                    vpose.renderQw = qw;
                    vpose.renderQx = qx;
                    vpose.renderQy = qy;
                    vpose.renderQz = qz;
                    vpose.hasRenderTransform = true;
                }
            }
            bool seatedOk = false;
            if (needSeatDriver || snapVeh || hasHp || sirenChanged) {
                runOnMainSync([veh, driverPed, needSeatDriver, snapVeh, x, y, z, qw, qx, qy, qz, vx, vy, vz, hp, hasHp, sirenChanged, sirenOn, &seatedOk] {
                    auto& engine = GTAIOSMappedEngine::shared();
                    if (needSeatDriver && driverPed) {
                        seatedOk = engine.putPedInVehicle(driverPed, veh, 0);
                    }
                    if (snapVeh) {
                        engine.setEntityTransformQuat(veh, {x, y, z}, qw, qx, qy, qz, true);
                        engine.setPhysicalMoveSpeed(veh, vx, vy, vz);
                        engine.setPhysicalTurnSpeed(veh, 0.0f, 0.0f, 0.0f);
                    }
                    if (hasHp) engine.setVehicleHealth(veh, hp);
                    if (sirenChanged) {
                        int32_t vh = engine.getVehicleHandle(veh);
                        if (vh) engine.setVehicleSirenState(vh, sirenOn);
                    }
                });
            }
            if (needSeatDriver && seatedOk && pit != remotePeds.end()) {
                pit->second.seatedInVehicle = true;
            }
        } else {
            it->second.pendingSpawn = true;
        }
#endif
    }

    void handleTrailerSync(Packet* packet) {
        if (!packet || !packet->data) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        uint16_t playerId = kInvalidPlayerId;
        TrailerSyncRaw trailer{};
        if (!bs.Read(pktId) || pktId != kPktTrailerSync || !bs.Read(playerId) ||
            !bs.Read(reinterpret_cast<char*>(&trailer), sizeof(trailer))) return;
        if (trailer.trailerId == 0 ||
            !std::isfinite(trailer.x) || !std::isfinite(trailer.y) || !std::isfinite(trailer.z) ||
            !std::isfinite(trailer.qw) || !std::isfinite(trailer.qx) ||
            !std::isfinite(trailer.qy) || !std::isfinite(trailer.qz) ||
            !std::isfinite(trailer.moveX) || !std::isfinite(trailer.moveY) ||
            !std::isfinite(trailer.moveZ) || !std::isfinite(trailer.turnX) ||
            !std::isfinite(trailer.turnY) || !std::isfinite(trailer.turnZ)) return;

        auto it = remoteVehicles.find(trailer.trailerId);
        if (it == remoteVehicles.end()) return;
        it->second.trailerId = trailer.trailerId;
        it->second.trailerX = trailer.x;
        it->second.trailerY = trailer.y;
        it->second.trailerZ = trailer.z;
        it->second.trailerQw = trailer.qw;
        it->second.trailerQx = trailer.qx;
        it->second.trailerQy = trailer.qy;
        it->second.trailerQz = trailer.qz;
        it->second.trailerMoveX = trailer.moveX;
        it->second.trailerMoveY = trailer.moveY;
        it->second.trailerMoveZ = trailer.moveZ;
        it->second.trailerTurnX = trailer.turnX;
        it->second.trailerTurnY = trailer.turnY;
        it->second.trailerTurnZ = trailer.turnZ;
        it->second.hasTrailerSync = true;
#if defined(__APPLE__)
        if (it->second.vehicle) {
            void* vehicle = it->second.vehicle;
            runOnMainSync([vehicle, trailer] {
                auto& engine = GTAIOSMappedEngine::shared();
                engine.setEntityTransformQuat(vehicle, {trailer.x, trailer.y, trailer.z},
                                               trailer.qw, trailer.qx, trailer.qy, trailer.qz, true);
                engine.setPhysicalMoveSpeed(vehicle, trailer.moveX, trailer.moveY, trailer.moveZ);
                engine.setPhysicalTurnSpeed(vehicle, trailer.turnX, trailer.turnY, trailer.turnZ);
            });
        }
#endif
    }

    void handleMarkerSync(Packet* packet) {
        if (!packet || !packet->data) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        int32_t playerCount = 0;
        if (!bs.Read(pktId) || pktId != kPktMarkerSync || !bs.Read(playerCount)) return;
        if (playerCount < 0 || playerCount > 1004) return;

        struct MarkerUpdateItem {
            uint16_t playerId;
            bool active;
            int16_t sx, sy, sz;
            int32_t oldHandle;
            int32_t newHandle;
        };
        std::vector<MarkerUpdateItem> updates;
        updates.reserve(static_cast<size_t>(playerCount));
        for (int32_t i = 0; i < playerCount; ++i) {
            uint16_t playerId = kInvalidPlayerId;
            bool active = false;
            if (!bs.Read(playerId) || !bs.ReadCompressed(active)) break;
            int16_t sx = 0, sy = 0, sz = 0;
            if (active && (!bs.Read(sx) || !bs.Read(sy) || !bs.Read(sz))) break;
            if (playerId == kInvalidPlayerId) continue;

            int32_t oldHandle = 0;
            {
                std::lock_guard<std::mutex> lock(globalPlayerMarkersMutex);
                auto it = globalPlayerMarkers.find(playerId);
                if (it != globalPlayerMarkers.end()) oldHandle = it->second;
                globalPlayerMarkers.erase(playerId);
            }
            updates.push_back({playerId, active, sx, sy, sz, oldHandle, 0});
        }
#if defined(__APPLE__)
        if (!updates.empty()) {
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                if (!engine.isWorldRunning()) return;
                for (auto& item : updates) {
                    if (item.oldHandle) engine.destroyScriptMapIcon(item.oldHandle);
                    if (item.active) {
                        // Global player markers use the standard SA-MP player blip type.
                        item.newHandle = engine.createScriptMapIcon(
                            static_cast<float>(item.sx), static_cast<float>(item.sy), static_cast<float>(item.sz), 0);
                    }
                }
            });
            std::lock_guard<std::mutex> lock(globalPlayerMarkersMutex);
            for (const auto& item : updates) {
                if (item.newHandle) {
                    globalPlayerMarkers[item.playerId] = item.newHandle;
                }
            }
        }
#endif
    }

    void handleUnoccupiedSync(Packet* packet) {
        if (!packet || !packet->data || packet->length < 68) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        uint16_t playerId = 0, vehId = 0;
        uint8_t seatId = 0;
        float rollX = 1.0f, rollY = 0.0f, rollZ = 0.0f;
        float dirX = 0.0f, dirY = 1.0f, dirZ = 0.0f;
        float x = 0.0f, y = 0.0f, z = 0.0f;
        float vx = 0.0f, vy = 0.0f, vz = 0.0f;
        float tx = 0.0f, ty = 0.0f, tz = 0.0f;
        float carHp = 1000.0f;
        if (!bs.Read(pktId) || pktId != kPktUnoccupiedSync || !bs.Read(playerId)) return;
        if (!bs.Read(vehId) || !bs.Read(seatId) ||
            !bs.Read(rollX) || !bs.Read(rollY) || !bs.Read(rollZ) ||
            !bs.Read(dirX) || !bs.Read(dirY) || !bs.Read(dirZ) ||
            !bs.Read(x) || !bs.Read(y) || !bs.Read(z) ||
            !bs.Read(vx) || !bs.Read(vy) || !bs.Read(vz) ||
            !bs.Read(tx) || !bs.Read(ty) || !bs.Read(tz) ||
            !bs.Read(carHp)) return;
        if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z) ||
            !std::isfinite(dirX) || !std::isfinite(dirY) ||
            !std::isfinite(vx) || !std::isfinite(vy) || !std::isfinite(vz) ||
            !std::isfinite(tx) || !std::isfinite(ty) || !std::isfinite(tz) ||
            !std::isfinite(carHp)) return;
        if (currentLocalVehicleId != 0 && vehId == currentLocalVehicleId) return;
        auto it = remoteVehicles.find(vehId);
        if (it == remoteVehicles.end()) return;
        const float yaw = std::atan2(-dirX, dirY);
        it->second.x = x; it->second.y = y; it->second.z = z;
        it->second.lastUnoccX = x; it->second.lastUnoccY = y; it->second.lastUnoccZ = z;
        it->second.hasLastUnoccPos = true;
        it->second.vx = vx; it->second.vy = vy; it->second.vz = vz;
        it->second.headingRadians = yaw;
        it->second.health = carHp;
        it->second.hasQuatSync = false;
#if defined(__APPLE__)
        if (it->second.vehicle) {
            void* veh = it->second.vehicle;
            runOnMainSync([veh, x, y, z, yaw, vx, vy, vz, tx, ty, tz, carHp] {
                auto& engine = GTAIOSMappedEngine::shared();
                engine.setEntityTransform(veh, {x, y, z}, yaw, true);
                engine.setPhysicalMoveSpeed(veh, vx, vy, vz);
                engine.setPhysicalTurnSpeed(veh, tx, ty, tz);
                engine.setVehicleHealth(veh, carHp);
            });
        }
#endif
    }

    void handlePassengerSync(Packet* packet) {
        if (!packet || !packet->data || packet->length < 27) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        uint16_t playerId = kInvalidPlayerId;
        PassengerSyncRaw ps{};
        if (!bs.Read(pktId) || pktId != kPktPassengerSync || !bs.Read(playerId)) return;
        if (!bs.Read(reinterpret_cast<char*>(&ps), sizeof(ps))) return;
        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        it->second.x = ps.x; it->second.y = ps.y; it->second.z = ps.z;
        it->second.health = ps.playerHealth;
        it->second.armour = ps.playerArmour;
        it->second.lastSyncMs = nowMs;
        const uint8_t seat = static_cast<uint8_t>(ps.seatFlags & 0x3Fu);
        const uint8_t effectiveSeat = seat > 0 ? seat : 1;
        const uint8_t wep = static_cast<uint8_t>(ps.currentWeaponAndEx & 0x3Fu);
        const bool weaponChanged = (wep != it->second.weapon);
        if (weaponChanged) it->second.weapon = wep;
#if defined(__APPLE__)
        void* veh = nullptr;
        auto vit = remoteVehicles.find(ps.vehicleId);
        if (vit != remoteVehicles.end()) veh = vit->second.vehicle;
        const bool needSeat = (it->second.inVehicleId != ps.vehicleId || it->second.seatId != effectiveSeat || !it->second.seatedInVehicle);
        it->second.inVehicleId = ps.vehicleId;
        it->second.seatId = effectiveSeat;
        if (needSeat) it->second.seatedInVehicle = false;
        if (it->second.ped && veh) {
            removeRenderPed(it->second.ped);
            {
                std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                auto& pax = renderVehiclePoses[veh].passengerPeds;
                if (std::find(pax.begin(), pax.end(), it->second.ped) == pax.end()) {
                    pax.push_back(it->second.ped);
                }
            }
        }
        if (it->second.ped && veh && (needSeat || weaponChanged)) {
            void* ped = it->second.ped;
            bool seatedOk = it->second.seatedInVehicle;
            runOnMainSync([ped, veh, effectiveSeat, needSeat, weaponChanged, wep, &seatedOk] {
                auto& engine = GTAIOSMappedEngine::shared();
                if (needSeat) {
                    seatedOk = engine.putPedInVehicle(ped, veh, static_cast<int>(effectiveSeat));
                }
                if (weaponChanged && wep > 0 && wep <= 46) {
                    engine.givePedWeapon(ped, static_cast<int>(wep), 9999);
                }
            });
            if (needSeat && seatedOk) it->second.seatedInVehicle = true;
        } else if (it->second.ped && !veh && std::isfinite(ps.x) && std::isfinite(ps.y) && std::isfinite(ps.z)) {
            void* ped = it->second.ped;
            const GTAVec3 pos{ps.x, ps.y, ps.z};
            runOnMainSync([ped, pos] {
                GTAIOSMappedEngine::shared().setEntityPosition(ped, pos, true);
            });
        }
#endif
    }

    // ID_SPECTATOR_SYNC (212) - receive handler for remote players spectating
    void handleSpectatorSync(Packet* packet) {
        if (!packet || !packet->data || packet->length < 20) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        uint16_t playerId = kInvalidPlayerId;
        SpectatorSyncRaw sp{};
        if (!bs.Read(pktId) || pktId != kPktSpectatorSync || !bs.Read(playerId)) return;
        if (!bs.Read(reinterpret_cast<char*>(&sp), sizeof(sp))) return;
        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        it->second.x = sp.x; it->second.y = sp.y; it->second.z = sp.z;
        it->second.lastSyncMs = nowMs;
        // Store spectator camera position for potential name tag / overhead display
        it->second.spectatorCameraPos = {sp.x, sp.y, sp.z};
        it->second.isSpectating = true;
#if defined(__APPLE__)
        // Spectator sync received - could update overhead name tag position to camera pos
        // but typically spectating players are invisible to others, so this is informational
#endif
    }

    // ID_WEAPONS_UPDATE (204) - receive handler for remote player weapon/ammo changes
    void handleWeaponsUpdate(Packet* packet) {
        if (!packet || !packet->data || packet->length < 5) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        uint16_t playerId = kInvalidPlayerId;
        if (!bs.Read(pktId) || pktId != kPktWeaponsUpdate || !bs.Read(playerId)) return;
        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
        // Format: 13 slots of (slotIndex[0-12], weaponType, ammo)
        for (int slot = 0; slot < 13; ++slot) {
            uint8_t slotIdx = 0;
            uint8_t weaponType = 0;
            uint16_t ammo = 0;
            if (!bs.Read(slotIdx) || !bs.Read(weaponType) || !bs.Read(ammo)) break;
            if (slotIdx >= 13) continue;
            it->second.weaponSlots[slotIdx] = weaponType;
            it->second.weaponAmmo[slotIdx] = ammo;
        }
        // Update current weapon to first non-zero slot if current is 0
        if (it->second.weapon == 0) {
            for (int i = 0; i < 13; ++i) {
                if (it->second.weaponSlots[i] != 0) {
                    it->second.weapon = it->second.weaponSlots[i];
                    break;
                }
            }
        }
#if defined(__APPLE__)
        if (it->second.ped) {
            void* ped = it->second.ped;
            runOnMainSync([ped, weapon = it->second.weapon] {
                if (weapon > 0 && weapon <= 46) {
                    GTAIOSMappedEngine::shared().givePedWeapon(ped, weapon, 9999);
                }
            });
        }
#endif
    }

    // ID_STATS_UPDATE (205) - receive handler for remote player money/stats changes
    void handleStatsUpdate(Packet* packet) {
        if (!packet || !packet->data || packet->length < 8) return;
        RakNet::BitStream bs(packet->data, packet->length, false);
        if (packet->data[0] == ID_TIMESTAMP) {
            if (packet->length <= 5) return;
            bs.IgnoreBits(40);
        }
        uint8_t pktId = 0;
        uint16_t playerId = kInvalidPlayerId;
        uint32_t money = 0;
        int32_t drunkLevel = 0;
        if (!bs.Read(pktId) || pktId != kPktStatsUpdate || !bs.Read(playerId)) return;
        if (!bs.Read(money) || !bs.Read(drunkLevel)) return;
        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
        it->second.money = money;
        it->second.drunkLevel = drunkLevel;
        // Could trigger UI update for money display, drunk effects, etc.
    }

    void handleConnectionRejected(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t reason = 0;
        if (!bs.Read(reason)) return;
        switch (reason) {
            case 1: // REJECT_REASON_BAD_VERSION
                rejectedBadVersion = true;
                emitChat(0xFF5555FF, "CONNECTION REJECTED: Incorrect SA-MP client version.");
                break;
            case 2: // REJECT_REASON_BAD_NICKNAME
                emitChat(0xFF5555FF, "CONNECTION REJECTED: Unacceptable nickname (use 3-20 valid chars).");
                break;
            case 3: // REJECT_REASON_BAD_MOD
                emitChat(0xFF5555FF, "CONNECTION REJECTED: Bad mod version.");
                break;
            case 4: // REJECT_REASON_BAD_PLAYERID
                emitChat(0xFF5555FF, "CONNECTION REJECTED: Unable to allocate player slot.");
                break;
            default:
                emitChat(0xFF5555FF, "CONNECTION REJECTED by server.");
                break;
        }
    }

    void handleGameModeRestart(RPCParameters* params) {
        (void)params;
        clearRemotePlayers();
        localSpectating = false;
        localSpawnPending = false;
        {
            std::lock_guard<std::mutex> lock(mutex);
            current.localSpawned = false;
            current.gameplayActive = false;
        }
#if defined(__APPLE__)
        {
            std::lock_guard<std::mutex> lock(renderPedPosesMutex);
            renderPedPoses.clear();
            renderVehiclePoses.clear();
            renderAttachedObjects.clear();
        }
        runOnMainSync([] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (engine.isWorldRunning()) {
                engine.destroyAllPoolVehicles();
                engine.applySampLoadingScene();
            }
        });
        PedClothesIOS::shared().clearAll();
        RealLifeEffectsIOS::shared().clearAll();
#endif
        emitChat(0xA9C4E4FF, "The server is restarting...");
    }

    void handleForceClassSelection(RPCParameters* params) {
        (void)params;
        {
            std::lock_guard<std::mutex> lock(mutex);
            current.localSpawned = false;
            current.gameplayActive = false;
        }
        sendRequestClass(0);
    }

    void handleSetPlayerSpecialAction(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t action = 0;
        if (!bs.Read(action)) return;
        localSpecialAction = action;
#if defined(__APPLE__)
        runOnMainSync([action] {
            GTAIOSMappedEngine::shared().setPlayerSpecialAction(static_cast<int>(action));
        });
#endif
    }

    void handleSetPlayerAmmo(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint8_t weapon = 0;
        uint16_t ammo = 0;
        if (!bs.Read(weapon) || !bs.Read(ammo) || weapon > 46) return;
#if defined(__APPLE__)
        runOnMainSync([weapon, ammo] {
            GTAIOSMappedEngine::shared().givePlayerWeapon(static_cast<int>(weapon), static_cast<int>(ammo));
        });
#endif
    }

    void handleSpectatePlayer(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t pid = kInvalidPlayerId;
        uint8_t mode = 1;
        if (!bs.Read(pid) || !bs.Read(mode)) return;
        auto it = remotePeds.find(pid);
        if (it == remotePeds.end() || !it->second.ped) return;
#if defined(__APPLE__)
        void* ped = it->second.ped;
        int camMode = (mode == 2) ? 15 : ((mode == 3) ? 14 : 4);
        runOnMainSync([ped, camMode] {
            auto& engine = GTAIOSMappedEngine::shared();
            int32_t handle = engine.getPedHandle(ped);
            if (handle) {
                RLNotifyServerCameraActive();
                engine.spectateActorHandle(handle, camMode);
                engine.cameraFade(0, 1);
            }
        });
#endif
    }

    void handleSpectateVehicle(RPCParameters* params) {
        if (!params || !params->input) return;
        RakNet::BitStream bs(reinterpret_cast<unsigned char*>(params->input),
                             (params->numberOfBitsOfData / 8) + 1, false);
        uint16_t vid = 0;
        uint8_t mode = 1;
        if (!bs.Read(vid) || !bs.Read(mode)) return;
        auto it = remoteVehicles.find(vid);
        if (it == remoteVehicles.end() || !it->second.vehicle) return;
#if defined(__APPLE__)
        void* veh = it->second.vehicle;
        int camMode = (mode == 2) ? 15 : ((mode == 3) ? 14 : 3);
        runOnMainSync([veh, camMode] {
            auto& engine = GTAIOSMappedEngine::shared();
            int32_t handle = engine.getVehicleHandle(veh);
            if (handle) {
                RLNotifyServerCameraActive();
                engine.spectateVehicleHandle(handle, camMode);
                engine.cameraFade(0, 1);
            }
        });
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

        float drawDist = 0.0f;
        uint8_t noCamCol = 0;
        uint16_t attachVehId = kInvalidPlayerId;
        uint16_t attachObjId = kInvalidPlayerId;
        float aox = 0.0f, aoy = 0.0f, aoz = 0.0f, arx = 0.0f, ary = 0.0f, arz = 0.0f;
        uint8_t syncRot = 0;
        if (bs.Read(drawDist) && bs.Read(noCamCol) && bs.Read(attachVehId) && bs.Read(attachObjId)) {
            if (attachVehId != kInvalidPlayerId || attachObjId != kInvalidPlayerId) {
                if (!bs.Read(aox) || !bs.Read(aoy) || !bs.Read(aoz) ||
                    !bs.Read(arx) || !bs.Read(ary) || !bs.Read(arz) || !bs.Read(syncRot)) {
                    attachVehId = kInvalidPlayerId;
                    attachObjId = kInvalidPlayerId;
                }
            }
        }

        auto& st = worldObjects[objId];
#if defined(__APPLE__)
        if (st.object) {
            void* oldObj = st.object;
            st.object = nullptr;
            runOnMainSync([oldObj] { GTAIOSMappedEngine::shared().destroyWorldObject(oldObj); });
        }
#endif
        st.objectId = objId;
        st.modelId = static_cast<int>(modelId);
        st.x = x; st.y = y; st.z = z;
        st.rxDeg = rx; st.ryDeg = ry; st.rzDeg = rz;
        st.headingRadians = degreesToRadians(rz);
        st.moving = false;
        st.hasTargetRot = false;
        st.attachVehicleId = attachVehId;
        st.attachObjectId = attachObjId;
        st.attachOx = aox; st.attachOy = aoy; st.attachOz = aoz;
        st.attachRx = arx; st.attachRy = ary; st.attachRz = arz;
        st.attached = false;
        st.pendingSpawn = true;
        st.spawnAttempts = 0;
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
        if (attachedCameraObjectId == objId) attachedCameraObjectId = kInvalidPlayerId;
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
        bool spawned = false;
        { std::lock_guard<std::mutex> lock(mutex); spawned = current.localSpawned; }
        if (!spawned) return;
        int spawnedThisTick = 0;
        for (auto& pair : remoteVehicles) {
            auto& st = pair.second;
            if (!st.pendingSpawn || st.vehicle) continue;
            if (spawnedThisTick >= 12) break;
            void* created = nullptr;
            bool worldReady = false;
            const int model = st.modelId;
            const GTAVec3 pos{st.x, st.y, st.z};
            const float heading = st.headingRadians;
            const int c1 = st.color1, c2 = st.color2;
            const float hp = st.health;
            const std::string plate = st.numberPlate;
            const bool disableCol = remoteVehicleCollisionsDisabled;
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                worldReady = engine.isWorldRunning();
                if (worldReady) {
                    if (!plate.empty()) {
                        engine.setVehicleNumberPlateForNextCar(model, plate.c_str());
                    }
                    created = engine.createVehicle(model, pos, heading, c1, c2, hp);
                    if (created && disableCol) {
                        int32_t vh = engine.getVehicleHandle(created);
                        if (vh) engine.setVehicleCollisionEnabled(vh, false);
                    }
                }
            });
            if (!worldReady) break;
            spawnedThisTick++;
            if (created) {
                st.vehicle = created;
                st.pendingSpawn = false;
                if (st.hasParamsEx || st.hasDamageStatus) {
                    const bool applyParams = st.hasParamsEx;
                    const bool applyDmg = st.hasDamageStatus;
                    const int eng = st.paramEngine, lgt = st.paramLights, alm = st.paramAlarm;
                    const int lck = st.paramDoors, srn = st.paramSiren;
                    const uint32_t panels = st.panelStatus, doors = st.doorStatus;
                    const uint8_t dlights = st.lightStatus, tires = st.tireStatus;
                    runOnMainSync([created, applyParams, applyDmg, eng, lgt, alm, lck, srn, panels, doors, dlights, tires] {
                        auto& engine = GTAIOSMappedEngine::shared();
                        int32_t handle = engine.getVehicleHandle(created);
                        if (!handle) return;
                        if (applyParams) engine.setVehicleParamsEx(handle, eng, lgt, alm, lck, srn);
                        if (applyDmg) engine.setVehicleDamageStatus(handle, panels, doors, dlights, tires);
                    });
                }
            } else if (++st.spawnAttempts >= 40) {
                st.pendingSpawn = false;
            }
        }
        // Smooth dead-reckoning interpolation for actively driven remote vehicles +
        // deferred driver/passenger seating when ped & vehicle finish spawning.
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        struct InterpVeh {
            void* veh;
            GTAVec3 pos;
            float qw, qx, qy, qz;
            float vx, vy, vz;
        };
        std::vector<InterpVeh> toInterp;
        for (auto& pair : remoteVehicles) {
            auto& st = pair.second;
            if (!st.vehicle || !st.hasQuatSync || st.lastSyncMs <= 0) continue;
            const int64_t ageMs = nowMs - st.lastSyncMs;
            if (ageMs <= 12 || ageMs > 320) continue;
            // GTA:SA velocity is units per 20ms physics frame (50 Hz)
            const float frames = static_cast<float>(ageMs) * 0.05f;
            const float speedSq = st.vx * st.vx + st.vy * st.vy + st.vz * st.vz;
            if (speedSq < 0.0001f) continue;
            toInterp.push_back({
                st.vehicle,
                { st.x + st.vx * frames, st.y + st.vy * frames, st.z + st.vz * frames },
                st.qw, st.qx, st.qy, st.qz,
                st.vx, st.vy, st.vz
            });
        }
        struct PendingSeat {
            uint16_t pid;
            void* ped;
            void* veh;
            int seat;
        };
        std::vector<PendingSeat> toSeat;
        for (auto& pp : remotePeds) {
            auto& ps = pp.second;
            if (ps.ped && ps.inVehicleId != 0 && !ps.seatedInVehicle) {
                auto vit = remoteVehicles.find(ps.inVehicleId);
                if (vit != remoteVehicles.end() && vit->second.vehicle) {
                    toSeat.push_back({ pp.first, ps.ped, vit->second.vehicle, static_cast<int>(ps.seatId) });
                }
            }
        }
        if (!toInterp.empty() || !toSeat.empty()) {
            std::vector<uint16_t> seatedPids;
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                if (!engine.isWorldRunning()) return;
                for (const auto& s : toSeat) {
                    if (engine.putPedInVehicle(s.ped, s.veh, s.seat)) {
                        seatedPids.push_back(s.pid);
                    }
                }
                for (const auto& iv : toInterp) {
                    engine.setEntityTransformQuat(iv.veh, iv.pos, iv.qw, iv.qx, iv.qy, iv.qz, true);
                    engine.setPhysicalMoveSpeed(iv.veh, iv.vx, iv.vy, iv.vz);
                    engine.setPhysicalTurnSpeed(iv.veh, 0.0f, 0.0f, 0.0f);
                }
            });
            for (uint16_t pid : seatedPids) {
                auto pit = remotePeds.find(pid);
                if (pit != remotePeds.end()) {
                    pit->second.seatedInVehicle = true;
                    if (pit->second.ped && pit->second.seatId > 0) {
                        auto vit = remoteVehicles.find(pit->second.inVehicleId);
                        if (vit != remoteVehicles.end() && vit->second.vehicle) {
                            removeRenderPed(pit->second.ped);
                            std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                            auto& pax = renderVehiclePoses[vit->second.vehicle].passengerPeds;
                            if (std::find(pax.begin(), pax.end(), pit->second.ped) == pax.end()) {
                                pax.push_back(pit->second.ped);
                            }
                        }
                    }
                }
            }
        }
#endif
    }

    void pumpObjects() {
#if defined(__APPLE__)
        bool spawned = false;
        { std::lock_guard<std::mutex> lock(mutex); spawned = current.localSpawned; }
        if (!spawned) return;
        GTAVec3 localPos{};
        bool hasLocal = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (engine.isWorldRunning()) {
                if (void* ped = engine.findPlayerPed(-1)) {
                    hasLocal = engine.getEntityPosition(ped, localPos);
                }
            }
        });
        if (!hasLocal) return;
        // Apply any RemoveBuildingForPlayer rules that arrived before the world finished loading.
        bool hasUnappliedBuildings = false;
        for (const auto& rule : removedBuildings) {
            if (!rule.applied) { hasUnappliedBuildings = true; break; }
        }
        if (hasUnappliedBuildings) {
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                if (!engine.isWorldRunning()) return;
                for (auto& rule : removedBuildings) {
                    if (!rule.applied) {
                        engine.removeBuildingInSphere(rule.modelId, rule.x, rule.y, rule.z, rule.radius);
                        rule.applied = true;
                    }
                }
            });
        }
        // Keep camera locked to attached object when RPC_AttachCameraToObject (81) is active.
        if (attachedCameraObjectId != kInvalidPlayerId) {
            auto coit = worldObjects.find(attachedCameraObjectId);
            if (coit != worldObjects.end()) {
                const float cx = coit->second.x, cy = coit->second.y, cz = coit->second.z;
                runOnMainSync([cx, cy, cz] {
                    auto& engine = GTAIOSMappedEngine::shared();
                    if (engine.isWorldRunning()) engine.setCameraPos(cx, cy, cz);
                });
            }
        }
        int spawnedThisTick = 0;
        for (auto& pair : worldObjects) {
            auto& st = pair.second;
            if (!st.pendingSpawn || st.object) continue;
            if (spawnedThisTick >= 2) break;
            float checkX = st.x, checkY = st.y, checkZ = st.z;
            if (st.attachVehicleId != kInvalidPlayerId) {
                auto vit = remoteVehicles.find(st.attachVehicleId);
                if (vit != remoteVehicles.end()) {
                    checkX = vit->second.x; checkY = vit->second.y; checkZ = vit->second.z;
                }
            } else if (st.attachObjectId != kInvalidPlayerId) {
                auto oit = worldObjects.find(st.attachObjectId);
                if (oit != worldObjects.end()) {
                    checkX = oit->second.x; checkY = oit->second.y; checkZ = oit->second.z;
                }
            }
            const float dx = checkX - localPos.x;
            const float dy = checkY - localPos.y;
            if (dx * dx + dy * dy > 150.0f * 150.0f) continue;
            void* created = nullptr;
            bool worldReady = false;
            const int model = st.modelId;
            const GTAVec3 pos{checkX, checkY, checkZ};
            const float rxDeg = st.rxDeg, ryDeg = st.ryDeg, rzDeg = st.rzDeg;
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                worldReady = engine.isWorldRunning();
                if (worldReady) created = engine.createWorldObject(model, pos, rxDeg, ryDeg, rzDeg);
            });
            if (!worldReady) break;
            spawnedThisTick++;
            if (created) {
                st.object = created;
                st.pendingSpawn = false;
            } else if (++st.spawnAttempts >= 25) {
                st.pendingSpawn = false;
            }
        }
        // Attach spawned world objects to their target vehicle or parent object (SA-MP AttachObjectToVehicle/Object)
        for (auto& pair : worldObjects) {
            auto& st = pair.second;
            if (!st.object || st.attached) continue;
            if (st.attachVehicleId != kInvalidPlayerId) {
                auto vit = remoteVehicles.find(st.attachVehicleId);
                if (vit != remoteVehicles.end() && vit->second.vehicle) {
                    void* objPtr = st.object;
                    void* vehPtr = vit->second.vehicle;
                    const float ox = st.attachOx, oy = st.attachOy, oz = st.attachOz;
                    const float rx = st.attachRx, ry = st.attachRy, rz = st.attachRz;
                    bool ok = false;
                    runOnMainSync([&] {
                        ok = GTAIOSMappedEngine::shared().attachObjectToVehicle(objPtr, vehPtr, ox, oy, oz, rx, ry, rz);
                    });
                    if (ok) st.attached = true;
                }
            } else if (st.attachObjectId != kInvalidPlayerId) {
                auto oit = worldObjects.find(st.attachObjectId);
                if (oit != worldObjects.end() && oit->second.object) {
                    void* objPtr = st.object;
                    void* parentPtr = oit->second.object;
                    const float ox = st.attachOx, oy = st.attachOy, oz = st.attachOz;
                    const float rx = st.attachRx, ry = st.attachRy, rz = st.attachRz;
                    bool ok = false;
                    runOnMainSync([&] {
                        ok = GTAIOSMappedEngine::shared().attachObjectToObject(objPtr, parentPtr, ox, oy, oz, rx, ry, rz);
                    });
                    if (ok) st.attached = true;
                }
            }
        }
#endif
    }

    void pumpLocalModelChange() {
#if defined(__APPLE__)
        if (pendingLocalModel < 0) return;
        const int model = pendingLocalModel;
        bool changed = false;
        bool worldReady = false;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            worldReady = engine.isWorldRunning();
            if (worldReady) {
                if (void* ped = engine.findPlayerPed(-1)) changed = engine.changePedModel(ped, model, 8);
            }
        });
        if (changed && pendingLocalModel == model) {
            pendingLocalModel = -1;
            pendingLocalModelAttempts = 0;
        } else if (worldReady && ++pendingLocalModelAttempts >= 5 && pendingLocalModel == model) {
            std::string diag;
            runOnMainSync([&] { diag = GTAIOSMappedEngine::shared().describeModelStreamState(model); });
            emitChat(0xFFAA44FF, "Skin " + std::to_string(model) + " could not be loaded (" + diag + ").");
            pendingLocalModel = -1;
            pendingLocalModelAttempts = 0;
        }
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
            if (!state.pendingSpawn || state.ped) {
                continue;
            }
            void* created = nullptr;
            bool worldReady = false;
            const int model = state.skin;
            const int pedType = 4; // CIVMALE-compatible neutral remote representation.
            const GTAVec3 pos{state.x, state.y, state.z};
            const float heading = state.headingRadians;
            bool fellBackToCj = false;
            const int attemptsBefore = state.spawnAttempts;
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                worldReady = engine.isWorldRunning();
                if (worldReady) {
                    created = engine.createRemoteCivilianPed(model, pedType, pos, heading);
                    // Wait up to 15 streaming ticks for the real skin to load before falling back to CJ.
                    if (!created && model != 0 && attemptsBefore >= 15) {
                        created = engine.createRemoteCivilianPed(0, pedType, pos, heading);
                        fellBackToCj = (created != nullptr);
                    }
                }
            });
            if (created) {
                state.ped = created;
                state.pendingSpawn = false;
                if (fellBackToCj && model > 0 && model < 312) {
                    state.pendingModelChange = true;
                }
                PedClothesIOS::shared().bindPed(pair.first, created);
                WeaponSkinIOS::shared().bindPed(pair.first, created);
                changed = true;
            } else if (worldReady && ++state.spawnAttempts >= 25) {
                state.pendingSpawn = false;
            }
        }
        for (auto& pair : serverActors) {
            auto& st = pair.second;
            if (!st.pendingSpawn || st.ped) continue;
            void* created = nullptr;
            bool worldReady = false;
            const int model = st.skin;
            const GTAVec3 pos{st.x, st.y, st.z};
            const float heading = st.headingRadians;
            runOnMainSync([&] {
                auto& engine = GTAIOSMappedEngine::shared();
                worldReady = engine.isWorldRunning();
                if (worldReady) {
                    created = engine.createRemoteCivilianPed(model, 4, pos, heading);
                    if (!created && model != 0) created = engine.createRemoteCivilianPed(0, 4, pos, heading);
                }
            });
            if (created) {
                st.ped = created;
                st.pendingSpawn = false;
                if (st.hasPendingAnim && !st.animLib.empty() && !st.animName.empty()) {
                    st.hasPendingAnim = false;
                    const std::string lib = st.animLib;
                    const std::string name = st.animName;
                    const float delta = st.animDelta;
                    const bool loop = st.animLoop, lx = st.animLockX, ly = st.animLockY, frz = st.animFreeze;
                    const int tms = st.animTime;
                    runOnMainSync([=] {
                        GTAIOSMappedEngine::shared().applyPedAnimation(
                            created, lib.c_str(), name.c_str(), delta, loop, lx, ly, frz, tms);
                    });
                }
            } else if (worldReady && ++st.spawnAttempts >= 3) {
                st.pendingSpawn = false;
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
            void* ped = engine.findPlayerPed(-1);
            if (!ped) return;
            const int targetSkin = (pendingLocalModel >= 0) ? pendingLocalModel : info.skin;
            if (targetSkin >= 0 && targetSkin < 20000) {
                if (engine.changePedModel(ped, targetSkin, 8) && pendingLocalModel == targetSkin) {
                    pendingLocalModel = -1;
                    pendingLocalModelAttempts = 0;
                }
            }
            engine.restartIfWastedAt(info.x, info.y, info.z, info.rotationDegrees);
            engine.loadSceneAt(info.x, info.y, info.z);
            GTAVec3 position{info.x, info.y, info.z + 0.5f};
            applied = engine.setEntityTransform(ped, position, degreesToRadians(info.rotationDegrees), true);
            if (applied) {
                RLNotifyServerCameraActive();
                engine.dismissMobileMenuScreens();
                engine.resumeTouchControls();
                engine.clearLocalAnimations();
                engine.resetPlayerWeapons();
                for (int i = 0; i < 3; ++i) {
                    if (info.weapons[i] > 0 && info.weapons[i] <= 46 && info.ammo[i] > 0) {
                        engine.givePlayerWeapon(info.weapons[i], info.ammo[i]);
                    }
                }
                engine.setPlayerHealth(100.0f);
                engine.suppressSinglePlayerTraffic();
                if (hasServerWorldTime) {
                    engine.setWorldTime(serverWorldHour, serverWorldMinute);
                }
                if (hasServerWorldWeather) {
                    engine.setWorldWeather(serverWorldWeather);
                }
                engine.setPlayerControllable(true);
                engine.setDisplayHud(true);
                engine.setDisplayRadar(true);
                engine.setCameraBehindPlayer();
                engine.cameraFade(0, 1);
            }
        });
        if (!applied) return;
        hasPendingControllable = false;

        RakNet::BitStream empty;
        const bool sent = activeClient->RPC(&rpcSpawn, &empty, HIGH_PRIORITY, RELIABLE_ORDERED, 0,
                                             false, UNASSIGNED_NETWORK_ID, nullptr);
        if (!sent) return;
        localSpawnPending = false;
        localDeathSent = false;
        localHealth = 100;
        {
            std::lock_guard<std::mutex> lock(mutex);
            current.localSpawned = true;
            current.gameplayActive = true;
            current.phase = SampPhase::GameplayActive;
        }
#if defined(__APPLE__)
        // Re-assert GTA:SA Mobile's touch joystick, HUD, and player control shortly after spawn
        // so any overlapping loading/spectate state never leaves the joystick hidden until pause/resume.
        dispatch_after_f(
            dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(0.45 * NSEC_PER_SEC)),
            dispatch_get_main_queue(),
            nullptr,
            [](void*) {
                auto* self = active();
                if (!self || self->localSpectating) return;
                auto& engine = GTAIOSMappedEngine::shared();
                if (!engine.isWorldRunning() || engine.isMobileMenuOpen()) return;
                engine.dismissMobileMenuScreens();
                engine.resumeTouchControls();
                engine.setPlayerControllable(true);
                engine.setDisplayHud(true);
                engine.setDisplayRadar(true);
            });
#endif
        lastLocalSync = std::chrono::steady_clock::now() - std::chrono::seconds(1);
        updateGameplayStatus("Local spawn confirmed; on-foot sync & remote players active.");
        emitChat(0x66EE88FF, "Spawned in Real Life Roleplay.");
#endif
    }

    void handlePedClothesPacket(const uint8_t* data, size_t length) {
#if defined(__APPLE__)
        if (!data || length < 4 || data[0] != kPktPedClothes) return;
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        PedClothesIOS::shared().onPacket(data, length, localId);

        // Also update remote player base skin on SUB_SET_OUTFIT (7)
        if (data[1] == 7 && length >= 10) {
            uint16_t rawPid = 0;
            std::memcpy(&rawPid, data + 2, 2);
            const uint8_t genderMode = data[4];
            if (rawPid != 0xFFFFu && rawPid != localId && (genderMode == 1 || genderMode == 2)) {
                auto it = remotePeds.find(rawPid);
                if (it != remotePeds.end()) {
                    it->second.skin = (genderMode == 2) ? 298 : 0;
                    it->second.pendingModelChange = true;
                }
            }
        }
#else
        (void)data; (void)length;
#endif
    }

    void handleWeaponSkinPacket(const uint8_t* data, size_t length) {
#if defined(__APPLE__)
        if (!data || length < 4 || data[0] != kPktWeaponSkin) return;
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        WeaponSkinIOS::shared().onPacket(data, length, localId);
#else
        (void)data; (void)length;
#endif
    }

    void handleAimSync(Packet* packet) {
        if (!packet || !packet->data) return;
        const unsigned char* data = packet->data;
        size_t offset = 0;
        if (data[0] == ID_TIMESTAMP) {
            if (packet->length < 5) return;
            offset = 5;
        }
        if (packet->length < offset + 1 + 2 + sizeof(AimSyncRaw)) return;
        if (data[offset] != kPktAimSync) return;

        uint16_t playerId = 0;
        std::memcpy(&playerId, data + offset + 1, sizeof(playerId));
        AimSyncRaw aim{};
        std::memcpy(&aim, data + offset + 3, sizeof(aim));
        if (playerId == kInvalidPlayerId ||
            !std::isfinite(aim.aimX) || !std::isfinite(aim.aimY) || !std::isfinite(aim.aimZ) ||
            !std::isfinite(aim.aimPosX) || !std::isfinite(aim.aimPosY) || !std::isfinite(aim.aimPosZ) ||
            !std::isfinite(aim.aimZAngle)) return;

        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
        it->second.aimCameraMode = aim.cameraMode;
        it->second.aimX = aim.aimX;
        it->second.aimY = aim.aimY;
        it->second.aimZ = aim.aimZ;
        it->second.aimPosX = aim.aimPosX;
        it->second.aimPosY = aim.aimPosY;
        it->second.aimPosZ = aim.aimPosZ;
        it->second.aimZAngle = aim.aimZAngle;
        it->second.aimZoom = aim.cameraExtZoomAndWeaponState & 0x3F;
        it->second.aimWeaponState = (aim.cameraExtZoomAndWeaponState >> 6) & 0x03;
        it->second.aimAspectRatio = aim.aspectRatio;
#if defined(__APPLE__)
        // Orient aiming/firing on-foot remote peds toward their aim vector
        const bool isAimingMode = (aim.cameraMode == 7 || aim.cameraMode == 8 ||
                                   aim.cameraMode == 53 || aim.cameraMode == 55 || aim.cameraMode == 65);
        if (it->second.ped && it->second.inVehicleId == 0 && (isAimingMode || it->second.aimWeaponState > 0)) {
            const float aimLenSq = aim.aimX * aim.aimX + aim.aimY * aim.aimY;
            if (aimLenSq > 1e-4f) {
                const float aimHeading = std::atan2(-aim.aimX, aim.aimY);
                it->second.headingRadians = aimHeading;
                void* ped = it->second.ped;
                const bool isFiringWep = (it->second.aimWeaponState == 2 && it->second.weapon >= 22 && it->second.weapon <= 38);
                const bool needAimPose = isFiringWep && (it->second.animMode != 8);
                if (needAimPose) it->second.animMode = 8;
                runOnMainSync([ped, aimHeading, needAimPose] {
                    auto& engine = GTAIOSMappedEngine::shared();
                    engine.setPedHeadingRadians(ped, aimHeading, false);
                    if (needAimPose) {
                        engine.applyPedAnimation(ped, "COLT45", "colt45_fire", 4.0f, true, true, true, false, 0);
                    }
                });
            }
        }
#endif
    }

    void handleBulletSync(Packet* packet, RakClient& client) {
        if (!packet || !packet->data) return;
        const unsigned char* data = packet->data;
        size_t offset = 0;
        if (data[0] == ID_TIMESTAMP) {
            if (packet->length < 5) return;
            offset = 5;
        }
        if (packet->length < offset + 1 + 2 + sizeof(BulletSyncRaw)) return;
        if (data[offset] != kPktBulletSync) return;

        uint16_t playerId = 0;
        std::memcpy(&playerId, data + offset + 1, sizeof(playerId));
        BulletSyncRaw bullet{};
        std::memcpy(&bullet, data + offset + 3, sizeof(bullet));
        if (playerId == kInvalidPlayerId ||
            !std::isfinite(bullet.originX) || !std::isfinite(bullet.originY) ||
            !std::isfinite(bullet.originZ) || !std::isfinite(bullet.hitX) ||
            !std::isfinite(bullet.hitY) || !std::isfinite(bullet.hitZ) ||
            !std::isfinite(bullet.offsetX) || !std::isfinite(bullet.offsetY) ||
            !std::isfinite(bullet.offsetZ)) return;

        const int64_t bulletNowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        uint16_t myId = kInvalidPlayerId;
        bool isSpawned = false;
        { std::lock_guard<std::mutex> lock(mutex); myId = current.localPlayerId; isSpawned = current.localSpawned; }
        if (bullet.hitType == 1 && myId != kInvalidPlayerId && bullet.hitId == myId && isSpawned && !localSpectating) {
            lastAttackerPlayerId = playerId;
            lastAttackerWeapon = bullet.weaponId;
            lastAttackerMs = bulletNowMs;
            // Apply client-side bullet damage & notify server via RPC_GiveTakeDamage (TakeDamage)
            // when native GTA damage hook hasn't already fired in the last 90ms.
            if (bulletNowMs - lastNativeTakeDamageMs > 90 && !localDeathSent && localHealth > 0) {
                lastNativeTakeDamageMs = bulletNowMs;
                const float dmg = weaponDamageAmount(static_cast<int>(bullet.weaponId));
                float rem = dmg;
                float newAr = static_cast<float>(localArmour);
                float newHp = static_cast<float>(localHealth);
                if (newAr > 0.0f) {
                    const float absorb = std::min(newAr, rem);
                    newAr -= absorb;
                    rem -= absorb;
                }
                if (rem > 0.0f) {
                    newHp = std::max(0.0f, newHp - rem);
                }
                localArmour = static_cast<uint8_t>(std::max(0.0f, std::min(100.0f, newAr)));
                localHealth = static_cast<uint8_t>(std::max(0.0f, std::min(100.0f, newHp)));
                sendGiveTakeDamage(client, true, playerId, dmg, static_cast<uint32_t>(bullet.weaponId), 3);
#if defined(__APPLE__)
                runOnMainSync([newHp, newAr] {
                    auto& engine = GTAIOSMappedEngine::shared();
                    if (!engine.isWorldRunning()) return;
                    engine.setPlayerArmour(newAr);
                    engine.setPlayerHealth(newHp);
                });
#endif
            }
        }

        auto it = remotePeds.find(playerId);
        if (it != remotePeds.end()) {
            it->second.lastBulletHitId = bullet.hitId;
            it->second.lastBulletHitType = bullet.hitType;
            it->second.lastBulletWeapon = bullet.weaponId;
            it->second.lastBulletOriginX = bullet.originX;
            it->second.lastBulletOriginY = bullet.originY;
            it->second.lastBulletOriginZ = bullet.originZ;
            it->second.lastBulletPosX = bullet.hitX;
            it->second.lastBulletPosY = bullet.hitY;
            it->second.lastBulletPosZ = bullet.hitZ;
            it->second.lastBulletOffsetX = bullet.offsetX;
            it->second.lastBulletOffsetY = bullet.offsetY;
            it->second.lastBulletOffsetZ = bullet.offsetZ;
            it->second.lastBulletMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now().time_since_epoch()).count();
        }
#if defined(__APPLE__)
        runOnMainSync([bullet] {
            GTAIOSMappedEngine::shared().playBulletImpactEffect(
                bullet.originX, bullet.originY, bullet.originZ,
                bullet.hitX, bullet.hitY, bullet.hitZ,
                static_cast<int>(bullet.weaponId), bullet.hitType);
        });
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
        uint16_t surf = 0; float sx = 0, sy = 0, sz = 0;
        if (hasSurf) {
            if (!bs.Read(surf) || !bs.Read(sx) || !bs.Read(sy) || !bs.Read(sz)) return;
        }
        if (!bs.Read(hasAnim)) return;
        uint32_t syncAnim = 0;
        if (hasAnim) { if (!bs.Read(syncAnim)) return; }
        const uint16_t syncAnimId = hasAnim ? static_cast<uint16_t>(syncAnim & 0xFFFFu) : 0;

        auto it = remotePeds.find(playerId);
        if (it == remotePeds.end()) return;
        it->second.isSpectating = false;
        it->second.surfingVehicleId = (hasSurf && surf > 0 && surf < 2000) ? surf : 0;
        it->second.surfX = sx;
        it->second.surfY = sy;
        it->second.surfZ = sz;
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        const float prevX = it->second.x;
        const float prevY = it->second.y;
        const int64_t prevSyncMs = it->second.lastSyncMs;
        it->second.x = x; it->second.y = y; it->second.z = z;
        it->second.vx = moveX; it->second.vy = moveY; it->second.vz = moveZ;
        it->second.headingRadians = quaternionYaw(qw, qx, qy, qz);
        it->second.weapon = weapon & 0x3F;
        // Unpack SA-MP 4-bit compressed health/armour byte
        const uint8_t hpNib = (healthArmour >> 4) & 0x0F;
        const uint8_t arNib = healthArmour & 0x0F;
        it->second.health = (hpNib == 0x0F) ? 100.0f : static_cast<float>(hpNib * 7);
        it->second.armour = (arNib == 0x0F) ? 100.0f : static_cast<float>(arNib * 7);
        it->second.lastSyncMs = nowMs;
        if (!it->second.ped) { it->second.pendingSpawn = true; return; }

#if defined(__APPLE__)
        void* ped = it->second.ped;
        const GTAVec3 pos{x, y, z};
        const float heading = it->second.headingRadians;
        const int currentWeapon = it->second.weapon;
        const bool weaponChanged = (it->second.equippedWeapon != it->second.weapon);
        if (weaponChanged) {
            it->second.equippedWeapon = it->second.weapon;
        }

        // Compute horizontal speed strictly from authoritative network velocity (moveX/moveY).
        // Never let UDP burst dt spikes overwrite netSpeed with posSpeed — only fall back to
        // posSpeed if the sender did not populate moveSpeed and dt is stable (>= 80ms).
        const float netSpeed = std::hypot(moveX, moveY);
        const int16_t sLr = static_cast<int16_t>(lr);
        const int16_t sUd = static_cast<int16_t>(ud);
        const bool stickMoved = (std::abs(sLr) >= 32) || (std::abs(sUd) >= 32);
        float rawSpeed = netSpeed;
        if (netSpeed < 0.002f && stickMoved && prevSyncMs > 0 && nowMs > prevSyncMs && (nowMs - prevSyncMs) < 1000) {
            const float dt = static_cast<float>(nowMs - prevSyncMs) * 0.001f;
            if (dt >= 0.08f) {
                const float posSpeed = (std::hypot(x - prevX, y - prevY) / dt) * (1.0f / 50.0f);
                rawSpeed = std::min(posSpeed, 0.14f);
            }
        }
        if (!stickMoved && netSpeed < 0.012f) {
            it->second.smoothedSpeed = 0.0f;
        } else {
            it->second.smoothedSpeed = it->second.smoothedSpeed * 0.45f + rawSpeed * 0.55f;
        }
        const float horizSpeed = it->second.smoothedSpeed;

        const bool firePressed = ((keys & 4u) != 0) || ((keys & 16u) != 0);
        const bool aimPressed = (keys & 128u) != 0;
        const bool jumpPressed = ((keys & 32u) != 0) || (moveZ > 0.14f);
        const bool sprintPressed = (keys & 8u) != 0;
        const bool crouchPressed = (keys & 2u) != 0;
        const bool walkPressed = (keys & 1024u) != 0;

        // Exact SA-MP 0.3.7 animation IDs (verified against Android game/util.cpp anim_names):
        //   1188..1190 = PED:idle_* (1189=idle_stance)
        //   1222..1236 = PED:run_* (1224=run_civi, 1231=run_player), 1276..1280 = PED:woman_run*
        //   1246..1248 = PED:sprint_* (1246=sprint_civi, 1247=sprint_panic, 1248=sprint_wuzi)
        //   1256..1273 = PED:walk_* (1257=walk_civi, 1266=walk_player), 1281..1285 = PED:woman_walk*
        const bool animIsIdle = hasAnim && (syncAnimId >= 1188 && syncAnimId <= 1190);
        const bool animIsWalk = (syncAnimId >= 1256 && syncAnimId <= 1273) || (syncAnimId >= 1281 && syncAnimId <= 1285);
        const bool animIsRun = (syncAnimId >= 1222 && syncAnimId <= 1236) || (syncAnimId >= 1276 && syncAnimId <= 1280);
        const bool animIsSprint = (syncAnimId >= 1246 && syncAnimId <= 1248);
        const bool animIsCrouch = (syncAnimId == 1274);
        const bool animFlagDefault = ((syncAnim >> 31) != 0);
        const bool animIsBasicLocomotion = animIsIdle || animIsWalk || animIsRun || animIsSprint || animIsCrouch;

        // Detect synced non-locomotion SA-MP animations (e.g. /sit, /dance, /handsup, /wave, swim, climb, fall)
        std::string syncedLib, syncedName;
        bool hasCustomSyncAnim = false;
        float syncedDelta = 4.0f;
        if (hasAnim && syncAnimId >= 1 && syncAnimId <= kSampAnimCount && !animIsBasicLocomotion) {
            if (lookupSampAnimById(syncAnimId, syncedLib, syncedName)) {
                const bool isNonPedLib = (strcasecmp(syncedLib.c_str(), "PED") != 0);
                if (!animFlagDefault || isNonPedLib) {
                    hasCustomSyncAnim = true;
                    const uint8_t dByte = static_cast<uint8_t>((syncAnim >> 16) & 0xFFu);
                    if (dByte >= 1 && dByte <= 32) syncedDelta = static_cast<float>(dByte);
                }
            }
        }

        const uint8_t curMode = it->second.animMode;
        const bool wasMoving = (curMode >= 1 && curMode <= 3);
        const bool explicitlyIdle = animIsIdle && !stickMoved && netSpeed < 0.02f;
        const bool moving = !explicitlyIdle && !hasCustomSyncAnim && (
            animIsWalk || animIsRun || animIsSprint ||
            (wasMoving ? ((horizSpeed > 0.012f) || stickMoved) : ((horizSpeed > 0.022f) || stickMoved)));

        uint8_t targetMode = 0;
        const bool explicitLocomotionSignal = walkPressed || sprintPressed || animIsWalk || animIsRun || animIsSprint;
        if (hasCustomSyncAnim) {
            targetMode = 9; // authoritative SA-MP synced animation from ID_PLAYER_SYNC
        } else if (firePressed && currentWeapon <= 15) {
            targetMode = 6; // melee / fist / pool cue swing
        } else if ((firePressed || aimPressed) && currentWeapon >= 22 && currentWeapon <= 38) {
            targetMode = crouchPressed ? 4 : 8; // firearm aim/shoot stance (crouched or standing)
        } else if (jumpPressed) {
            targetMode = 5;
        } else if (moving) {
            // Trust authoritative SA-MP keys & animation IDs immediately; apply speed hysteresis
            // when inferring tier from velocity alone so walk/run/sprint never oscillate & restart.
            if (walkPressed || animIsWalk) {
                targetMode = 1;
            } else if (animIsSprint || (sprintPressed && (stickMoved || netSpeed > 0.06f))) {
                targetMode = 3;
            } else if (animIsRun) {
                targetMode = 2;
            } else if (curMode == 1) {
                targetMode = (horizSpeed > 0.068f) ? 2 : 1;
            } else if (curMode == 3) {
                targetMode = (horizSpeed < 0.115f) ? 2 : 3;
            } else {
                if (horizSpeed < 0.042f) targetMode = 1;
                else if (horizSpeed > 0.155f) targetMode = 3;
                else targetMode = 2;
            }
        } else if (crouchPressed || animIsCrouch) {
            targetMode = 4;
        }

        if (targetMode == 0 || targetMode == 9) {
            it->second.vx = 0.0f;
            it->second.vy = 0.0f;
            it->second.vz = 0.0f;
        }

        // Respect active server-applied custom animation unless player starts moving/fighting.
        // Allow immediate transitions on explicit keys/anim IDs; use a 260ms dwell for speed-only
        // walk/run/sprint tier changes so animations complete smooth strides without restarting.
        bool applyLocomotionAnim = false;
        const bool bothLocomotion = (curMode >= 1 && curMode <= 3 && targetMode >= 1 && targetMode <= 3);
        const int64_t tierDwellMs = explicitLocomotionSignal ? 100 : 260;
        const bool specialChanged = (special != it->second.specialAction);
        it->second.specialAction = special;
        const bool hasSpecialAction = (special > 0 && special != 1);

        if (it->second.animMode == 7 && nowMs < it->second.customAnimUntilMs && targetMode == 0) {
            targetMode = 7;
        } else if (hasSpecialAction && targetMode == 0) {
            targetMode = 10; // SA-MP special action (handsup, dance, phone, drink, smoke, carry, etc.)
            if (specialChanged || it->second.animMode != 10) {
                applyLocomotionAnim = true;
                it->second.animMode = 10;
                it->second.lastAnimChangeMs = nowMs;
            }
        } else if (targetMode == 9) {
            if (it->second.animMode != 9 || it->second.syncedAnimId != syncAnimId) {
                applyLocomotionAnim = true;
                it->second.animMode = 9;
                it->second.syncedAnimId = syncAnimId;
                it->second.lastAnimChangeMs = nowMs;
            }
        } else if (targetMode != it->second.animMode &&
                   (!bothLocomotion || (nowMs - it->second.lastAnimChangeMs) >= tierDwellMs)) {
            applyLocomotionAnim = true;
            it->second.animMode = targetMode;
            it->second.syncedAnimId = 0;
            it->second.lastAnimChangeMs = nowMs;
        } else if (targetMode == 6 && (nowMs - it->second.lastAnimChangeMs) >= 420) {
            // Re-trigger melee swing while fire key is held
            applyLocomotionAnim = true;
            it->second.lastAnimChangeMs = nowMs;
        }

        const bool wasInVehicle = (it->second.inVehicleId != 0 || it->second.seatedInVehicle);
        if (wasInVehicle) {
            it->second.inVehicleId = 0;
            it->second.seatId = 0;
            it->second.seatedInVehicle = false;
            detachRenderPedFromVehicles(ped);
        }
        const float distFromRender = it->second.hasRenderPos
            ? std::hypot(x - it->second.renderX, y - it->second.renderY)
            : 999.0f;
        const bool snapTransform = (!it->second.hasRenderPos || wasInVehicle || distFromRender > 8.0f);
        if (snapTransform) {
            it->second.renderX = x;
            it->second.renderY = y;
            it->second.renderZ = z;
            it->second.renderHeading = heading;
            it->second.hasRenderPos = true;
        }
        void* surfVehPtr = nullptr;
        if (it->second.surfingVehicleId > 0) {
            auto svit = remoteVehicles.find(it->second.surfingVehicleId);
            if (svit != remoteVehicles.end()) surfVehPtr = svit->second.vehicle;
        }
        {
            std::lock_guard<std::mutex> lock(renderPedPosesMutex);
            auto& pose = renderPedPoses[ped];
            pose.targetX = x;
            pose.targetY = y;
            pose.targetZ = z;
            pose.vx = it->second.vx;
            pose.vy = it->second.vy;
            pose.vz = it->second.vz;
            pose.targetHeading = heading;
            pose.animMode = it->second.animMode;
            pose.lastSyncMs = nowMs;
            pose.surfVehicle = surfVehPtr;
            pose.surfX = it->second.surfX;
            pose.surfY = it->second.surfY;
            pose.surfZ = it->second.surfZ;
            if (!pose.hasRenderPos || snapTransform) {
                pose.renderX = x;
                pose.renderY = y;
                pose.renderZ = z;
                pose.renderHeading = heading;
                pose.hasRenderPos = true;
            }
        }

        const int specialActionVal = static_cast<int>(it->second.specialAction);
        if (snapTransform || weaponChanged || applyLocomotionAnim || wasInVehicle) {
            runOnMainSync([ped, pos, heading, snapTransform, currentWeapon, weaponChanged, applyLocomotionAnim, targetMode, wasInVehicle, syncedLib, syncedName, syncedDelta, specialActionVal] {
                auto& engine = GTAIOSMappedEngine::shared();
                if (wasInVehicle) {
                    engine.removePedFromVehicle(ped, pos.x, pos.y, pos.z);
                }
                if (snapTransform) {
                    engine.setPedTransform(ped, pos, heading, true);
                    engine.setPhysicalMoveSpeed(ped, 0.0f, 0.0f, 0.0f);
                }
                if (weaponChanged && currentWeapon >= 0 && currentWeapon <= 46) {
                    engine.givePedWeapon(ped, currentWeapon, 9999);
                }
                if (applyLocomotionAnim) {
                    // CRITICAL: lockX=true, lockY=true sets ANIM_FLAG_TRANSLATE_X | ANIM_FLAG_TRANSLATE_Y
                    // in GTA:SA TASK_PLAY_ANIM (0x0812), matching Android CPlayerPed::PlayAnimationFromIndex
                    // (playerped.cpp:484). This extracts root-bone X/Y translation out of the RenderWare
                    // skeleton so the 3D body stays locked directly under the ped's matrix/nametag instead
                    // of flying 3m forward and snapping back on every loop wrap, while onPreRenderRemotePeds()
                    // drives the exact smooth interpolated world position every RenderScene frame.
                    switch (targetMode) {
                        case 10:
                            engine.applyPedSpecialAction(ped, specialActionVal);
                            break;
                        case 1:
                            engine.applyPedAnimation(ped, "PED", "walk_player", 4.0f, true, true, true, false, 0);
                            break;
                        case 2:
                            engine.applyPedAnimation(ped, "PED", "run_player", 4.0f, true, true, true, false, 0);
                            break;
                        case 3:
                            engine.applyPedAnimation(ped, "PED", "sprint_civi", 4.0f, true, true, true, false, 0);
                            break;
                        case 4:
                            engine.applyPedAnimation(ped, "PED", "weapon_crouch", 4.1f, true, true, true, true, 0);
                            break;
                        case 5:
                            engine.applyPedAnimation(ped, "PED", "jump_glide", 4.1f, false, true, true, false, 450);
                            break;
                        case 6:
                            engine.applyPedAnimation(ped, "PED", "fighta_1", 4.1f, false, true, true, false, 420);
                            break;
                        case 8:
                            engine.applyPedAnimation(ped, "PED", "Gun_stand", 4.0f, true, true, true, true, 0);
                            break;
                        case 9:
                            if (!syncedLib.empty() && !syncedName.empty()) {
                                engine.applyPedAnimation(ped, syncedLib.c_str(), syncedName.c_str(), syncedDelta, true, true, true, false, 0);
                            }
                            break;
                        default:
                            engine.clearPedAnimations(ped);
                            break;
                    }
                }
            });
        }
#else
        (void)special;
#endif
    }

    void sendLocalOnFoot(RakClient& client, std::chrono::steady_clock::time_point now) {
#if defined(__APPLE__)
        bool spawned = false;
        { std::lock_guard<std::mutex> lock(mutex); spawned = current.localSpawned; }

        // Dynamic send rate matching Android GetOptimumOnFootSendRate / GetOptimumInCarSendRate
        // Android: iNetModeNormalOnFootSendRate = 30, iNetModeNormalInCarSendRate = 30
        // Plus players in range (bUsedPlayerSlots count)
        int playersInRange = static_cast<int>(remotePeds.size());
        uint32_t sendRateMs = 30 + static_cast<uint32_t>(playersInRange);
        if (sendRateMs < 30) sendRateMs = 30; // Minimum
        if (sendRateMs > 1000) sendRateMs = 1000; // Maximum

        const bool immediateKeySync = forceImmediateLocalSync.exchange(false);
        if ((!spawned && !localSpectating) || (!immediateKeySync && now - lastLocalSync < std::chrono::milliseconds(sendRateMs))) return;

        // Read active virtual keys (Y/N/H/ALT/C/F)
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count();
        uint16_t vKeys = 0;
        uint8_t vExKey = 0;
        if (nowMs <= virtualKeysExpiryMs.load()) {
            vKeys = virtualKeysMask.load();
            vExKey = virtualExKey.load();
        } else if (virtualKeysMask.load() != 0 || virtualExKey.load() != 0) {
            virtualKeysMask.store(0);
            virtualExKey.store(0);
        }

        bool ok = false;
        bool isDead = false;
        bool inVeh = false;
        bool isDriver = false;
        int32_t vehHandle = 0;
        void* vehPtr = nullptr;
        GTAVec3 pos{};
        GTAVec3 physVel{};
        GTAVec3 physTurn{};
        bool hasPhysVel = false;
        float heading = 0.0f;
        float qw = 1.0f, qx = 0.0f, qy = 0.0f, qz = 0.0f;
        bool hasQuat = false;
        int liveHp = localHealth;
        int liveAr = localArmour;
        int liveWeap = localCurrentWeapon;
        bool localAiming = false;
        bool localFiring = false;
        bool localCrouching = false;
        bool localUsingJetpack = false;
        int localMoveState = 1;
        int localVehSeat = 1;
        bool localVehSiren = false;
        float liveVehHp = 1000.0f;
        float liveSpeedMps = 0.0f;

        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning()) return;
            void* ped = engine.findPlayerPed(-1);
            if (!ped) return;
            isDead = engine.isLocalPlayerDead();
            liveHp = engine.getLocalPlayerHealth();
            if (isDead || liveHp <= 0) {
                isDead = true;
                liveHp = 0;
                engine.getEntityPosition(ped, pos);
                ok = true;
                return;
            }
            liveAr = engine.getLocalPlayerArmour();
            liveWeap = engine.getLocalPlayerWeapon();
            vehHandle = engine.getLocalPlayerVehicleHandle();
            if (vehHandle) {
                vehPtr = engine.getVehicleByHandle(vehHandle);
                if (vehPtr) {
                    inVeh = true;
                    isDriver = engine.isLocalPlayerDriverOfVehicle(vehHandle);
                    localVehSeat = isDriver ? 0 : engine.getLocalPlayerVehicleSeat(vehHandle);
                    localVehSiren = isDriver ? engine.getVehicleSirenState(vehHandle) : false;
                    engine.getLocalPlayerCombatState(localAiming, localFiring, localCrouching);
                    ok = engine.getEntityPosition(vehPtr, pos);
                    heading = engine.getEntityHeadingRadians(vehPtr);
                    hasQuat = engine.getEntityQuaternion(vehPtr, qw, qx, qy, qz);
                    hasPhysVel = engine.getPhysicalMoveSpeed(vehPtr, physVel);
                    engine.getPhysicalTurnSpeed(vehPtr, physTurn);
                    liveVehHp = engine.getVehicleHealthByHandle(vehHandle);
                    liveSpeedMps = engine.getVehicleSpeedMetersPerSec(vehHandle);
                    return;
                }
            }
            if (!engine.getEntityPosition(ped, pos)) return;
            heading = engine.getEntityHeadingRadians(ped);
            hasQuat = engine.getEntityQuaternion(ped, qw, qx, qy, qz);
            hasPhysVel = engine.getPhysicalMoveSpeed(ped, physVel);
            engine.getLocalPlayerCombatState(localAiming, localFiring, localCrouching);
            localMoveState = engine.getLocalPlayerMoveState();
            localUsingJetpack = engine.isLocalPlayerUsingJetpack();
            ok = true;
        });
        if (!ok) return;

        localHealth = static_cast<uint8_t>(std::max(0, std::min(255, liveHp)));
        localArmour = static_cast<uint8_t>(std::max(0, std::min(255, liveAr)));
        localCurrentWeapon = static_cast<uint8_t>(liveWeap & 0x3F);

        // Handle local player death cleanly without triggering GTA:SA singleplayer Wasted/Hospital
        // resurrection (which crashes under SAMP/main.scm; blocked via DisableGameLogicWastedBusted).
        if (isDead) {
            if (!localDeathSent) {
                localDeathSent = true;
                localDeathAtMs = nowMs;
                localSpecialAction = 0;
                // If player died while driving a vehicle, send final InCar sync (matches Android CLocalPlayer::Process)
                if (prevSyncedVehicleId != 0 && hasLastSentInCarSync) {
                    InCarSyncRaw finalIc = lastSentInCarSync;
                    finalIc.playerHealth = 0;
                    finalIc.moveX = 0.0f; finalIc.moveY = 0.0f; finalIc.moveZ = 0.0f;
                    RakNet::BitStream vbs;
                    vbs.Write(static_cast<uint8_t>(kPktVehicleSync));
                    vbs.Write(reinterpret_cast<const char*>(&finalIc), sizeof(finalIc));
                    client.Send(&vbs, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                }
                hasLastSentOnFootSync = false;
                hasLastSentInCarSync = false;
                hasLastSentPassengerSync = false;
                hasLastSentAimSync = false;
                prevSyncedVehicleId = 0;
                currentLocalVehicleId = 0;
                RakNet::BitStream bsDeath;
                const bool hasRecentKiller = (lastAttackerPlayerId != kInvalidPlayerId && (nowMs - lastAttackerMs) < 5000);
                const uint8_t deathReason = hasRecentKiller ? lastAttackerWeapon : 255u;
                const uint16_t deathKiller = hasRecentKiller ? lastAttackerPlayerId : kInvalidPlayerId;
                bsDeath.Write(deathReason);
                bsDeath.Write(deathKiller);
                client.RPC(&rpcDeath, &bsDeath, HIGH_PRIORITY, RELIABLE_ORDERED, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            } else if (nowMs - localDeathAtMs >= 2800) {
                localDeathSent = false;
                localDeathAtMs = 0;
                runOnMainSync([] {
                    GTAIOSMappedEngine::shared().reviveLocalPlayer(100.0f);
                });
                if (hasLocalSpawnInfo) {
                    localSpawnPending = true;
                    pumpLocalSpawn();
                }
            }
            return;
        } else if (localDeathSent && liveHp > 0) {
            localDeathSent = false;
            localDeathAtMs = 0;
            runOnMainSync([liveHp] {
                GTAIOSMappedEngine::shared().reviveLocalPlayer(static_cast<float>(liveHp));
            });
            if (hasLocalSpawnInfo) {
                localSpawnPending = true;
                pumpLocalSpawn();
                return;
            }
        }

        // Compute position-delta velocity fallback (GTA SA move speed is units per 1/50s frame)
        float dvx = 0.0f, dvy = 0.0f, dvz = 0.0f;
        if (hasPrevLocalPos) {
            const float dt = std::chrono::duration<float>(now - prevLocalPosTime).count();
            if (dt > 0.008f && dt < 1.0f) {
                const float scale = (1.0f / 50.0f) / dt;
                dvx = std::max(-4.0f, std::min(4.0f, (pos.x - prevLocalX) * scale));
                dvy = std::max(-4.0f, std::min(4.0f, (pos.y - prevLocalY) * scale));
                dvz = std::max(-4.0f, std::min(4.0f, (pos.z - prevLocalZ) * scale));
            }
        }
        prevLocalX = pos.x; prevLocalY = pos.y; prevLocalZ = pos.z;
        prevLocalPosTime = now;
        hasPrevLocalPos = true;

        // Prefer GTA's live CPhysical::m_vecMoveSpeed when available and non-zero
        float vx = dvx, vy = dvy, vz = dvz;
        if (hasPhysVel) {
            const float pvx = std::max(-4.0f, std::min(4.0f, physVel.x));
            const float pvy = std::max(-4.0f, std::min(4.0f, physVel.y));
            const float pvz = std::max(-4.0f, std::min(4.0f, physVel.z));
            const float pHoriz = std::hypot(pvx, pvy);
            const float dHoriz = std::hypot(dvx, dvy);
            if (inVeh) {
                if (pHoriz > 0.002f || std::fabs(pvz) > 0.002f || dHoriz < 0.005f) {
                    vx = pvx; vy = pvy; vz = pvz;
                }
            } else {
                // On-foot peds can move via anim-delta or physics velocity; use whichever reflects motion
                if (pHoriz > 0.005f) {
                    vx = pvx; vy = pvy;
                }
                if (std::fabs(pvz) > std::fabs(dvz)) {
                    vz = pvz;
                }
            }
        }

        if (!hasQuat) {
            const float half = heading * 0.5f;
            qw = std::cos(half);
            qx = 0.0f;
            qy = 0.0f;
            qz = -std::sin(half); // SA-MP CQuaternion::SetFromMatrix sign convention
        }
        const uint8_t weapWithEx = static_cast<uint8_t>(((vExKey & 0x03u) << 6) | (localCurrentWeapon & 0x3Fu));

        // Local horizontal basis from entity heading (up = forward, right = strafe right)
        const float upX = -std::sin(heading);
        const float upY = std::cos(heading);
        const float rightX = std::cos(heading);
        const float rightY = std::sin(heading);
        const float fwdSpeed = vx * upX + vy * upY;
        const float sideSpeed = vx * rightX + vy * rightY;
        const float horizSpeed = std::hypot(vx, vy);

        uint16_t sampVehId = 0;
        int vehModelId = 0;
        if (inVeh && vehPtr) {
            sampVehId = findSampVehicleIdByPtr(vehPtr);
            if (sampVehId > 0) {
                auto vit = remoteVehicles.find(sampVehId);
                if (vit != remoteVehicles.end()) {
                    vehModelId = vit->second.modelId;
                    vit->second.x = pos.x;
                    vit->second.y = pos.y;
                    vit->second.z = pos.z;
                    vit->second.headingRadians = heading;
                    vit->second.health = liveVehHp;
                    if (isDriver && liveVehHp <= 1.0f && !vit->second.deathNotified) {
                        vit->second.deathNotified = true;
                        RakNet::BitStream dbs;
                        dbs.Write(sampVehId);
                        client.RPC(&rpcVehicleDestroyed, &dbs, HIGH_PRIORITY, RELIABLE_SEQUENCED, 0,
                                   false, UNASSIGNED_NETWORK_ID, nullptr);
                    }
                }
            }
        }
        // Automatically notify server when entering/exiting a vehicle via native GTA touch button
        // (matches Android CLocalPlayer::SendEnterVehicleNotification / SendExitVehicleNotification).
        if (spawned && !localSpectating && sampVehId != prevSyncedVehicleId) {
            if (prevSyncedVehicleId != 0 && sampVehId == 0) {
                RakNet::BitStream ebs;
                ebs.Write(prevSyncedVehicleId);
                client.RPC(&rpcExitVehicle, &ebs, HIGH_PRIORITY, RELIABLE_SEQUENCED, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            } else if (sampVehId != 0) {
                RakNet::BitStream ebs;
                ebs.Write(sampVehId);
                ebs.Write(static_cast<uint8_t>(isDriver ? 0 : 1));
                client.RPC(&rpcEnterVehicle, &ebs, HIGH_PRIORITY, RELIABLE_SEQUENCED, 0,
                           false, UNASSIGNED_NETWORK_ID, nullptr);
            }
            prevSyncedVehicleId = sampVehId;
        }
        currentLocalVehicleId = sampVehId;

        if (localSpectating) {
            // Dynamic send rate for spectator (matches Android GetOptimumOnFootSendRate)
            if (now - lastSpecSyncTime >= std::chrono::milliseconds(sendRateMs)) {
                SpectatorSyncRaw sp{};
                sp.keys = vKeys;
                sp.x = pos.x; sp.y = pos.y; sp.z = pos.z;
                RakNet::BitStream packet;
                packet.Write(static_cast<uint8_t>(kPktSpectatorSync));
                packet.Write(reinterpret_cast<const char*>(&sp), sizeof(sp));
                client.Send(&packet, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                lastSpecSyncTime = now;
            }
        } else if (inVeh && sampVehId > 0 && isDriver) {
            localSpecialAction = 0;
            // Enforce server-configured SetPlayerWorldBounds (RPC 17) while in vehicle
            if (hasWorldBounds && spawned && !localSpectating && vehPtr) {
                const float clampedX = std::max(worldBoundMinX, std::min(worldBoundMaxX, pos.x));
                const float clampedY = std::max(worldBoundMinY, std::min(worldBoundMaxY, pos.y));
                if (clampedX != pos.x || clampedY != pos.y) {
                    const GTAVec3 clampedPos{clampedX, clampedY, pos.z};
                    void* vPtr = vehPtr;
                    runOnMainSync([vPtr, clampedPos] {
                        GTAIOSMappedEngine::shared().setEntityPosition(vPtr, clampedPos, true);
                    });
                }
            }
            InCarSyncRaw ic{};
            ic.vehicleId = sampVehId;
            uint16_t icKeys = vKeys;
            uint16_t icLr = 0;
            uint16_t icUd = 0;
            if (fwdSpeed > 0.02f) {
                icKeys |= 8u; // KEY_SPRINT (accelerate)
            } else if (fwdSpeed < -0.02f) {
                icKeys |= 32u; // KEY_JUMP (brake / reverse)
            }
            if (horizSpeed > 0.015f) {
                const float steer = (fwdSpeed >= -0.02f) ? -physTurn.z : physTurn.z;
                if (steer > 0.008f) {
                    icLr = static_cast<uint16_t>(static_cast<int16_t>(128));
                } else if (steer < -0.008f) {
                    icLr = static_cast<uint16_t>(static_cast<int16_t>(-128));
                }
            }
            ic.lrAnalog = icLr;
            ic.udAnalog = icUd;
            ic.keys = icKeys;
            ic.quatW = qw; ic.quatX = qx; ic.quatY = qy; ic.quatZ = qz;
            if (hasLastSentInCarSync &&
                std::fabs(ic.quatW - lastSentInCarSync.quatW) < 0.00001f &&
                std::fabs(ic.quatX - lastSentInCarSync.quatX) < 0.00001f &&
                std::fabs(ic.quatY - lastSentInCarSync.quatY) < 0.00001f &&
                std::fabs(ic.quatZ - lastSentInCarSync.quatZ) < 0.00001f) {
                ic.quatW = lastSentInCarSync.quatW;
                ic.quatX = lastSentInCarSync.quatX;
                ic.quatY = lastSentInCarSync.quatY;
                ic.quatZ = lastSentInCarSync.quatZ;
            }
            ic.x = pos.x; ic.y = pos.y; ic.z = pos.z;
            ic.moveX = vx; ic.moveY = vy; ic.moveZ = vz;
            ic.carHealth = liveVehHp;
            ic.playerHealth = localHealth;
            ic.playerArmour = localArmour;
            ic.currentWeapon = weapWithEx;
            ic.sirenOn = localVehSiren ? 1 : 0;
            auto vitIc = remoteVehicles.find(sampVehId);
            if (vitIc != remoteVehicles.end()) {
                ic.trailerId = vitIc->second.trailerId;
            }

            // Change detection + 500ms heartbeat (matches Android CLocalPlayer::SendInCarFullSyncData)
            const bool needSendIc = immediateKeySync || !hasLastSentInCarSync ||
                (now - lastSentInCarTime >= std::chrono::milliseconds(500)) ||
                std::memcmp(&lastSentInCarSync, &ic, sizeof(InCarSyncRaw)) != 0;
            if (needSendIc) {
                RakNet::BitStream packet;
                packet.Write(static_cast<uint8_t>(kPktVehicleSync));
                packet.Write(reinterpret_cast<const char*>(&ic), sizeof(ic));
                client.Send(&packet, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                lastSentInCarSync = ic;
                hasLastSentInCarSync = true;
                lastSentInCarTime = now;
            }
        } else if (inVeh && sampVehId > 0 && !isDriver) {
            localSpecialAction = 0;
            PassengerSyncRaw ps{};
            ps.vehicleId = sampVehId;
            const uint8_t seatNum = static_cast<uint8_t>(std::max(1, std::min(7, localVehSeat)));
            const uint8_t driveByBit = (localAiming || localFiring) ? 0x40u : 0x00u;
            ps.seatFlags = static_cast<uint8_t>(seatNum | driveByBit);
            ps.currentWeaponAndEx = weapWithEx;
            ps.playerHealth = localHealth;
            ps.playerArmour = localArmour;
            uint16_t psKeys = vKeys;
            if (localFiring) psKeys |= 4u;
            if (localAiming) psKeys |= 128u;
            ps.keys = psKeys;
            ps.x = pos.x; ps.y = pos.y; ps.z = pos.z;

            // Change detection + 500ms heartbeat (matches Android CLocalPlayer::SendPassengerFullSyncData)
            const bool needSendPs = immediateKeySync || !hasLastSentPassengerSync ||
                (now - lastSentPassengerTime >= std::chrono::milliseconds(500)) ||
                std::memcmp(&lastSentPassengerSync, &ps, sizeof(PassengerSyncRaw)) != 0;
            if (needSendPs) {
                RakNet::BitStream packet;
                packet.Write(static_cast<uint8_t>(kPktPassengerSync));
                packet.Write(reinterpret_cast<const char*>(&ps), sizeof(ps));
                client.Send(&packet, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                lastSentPassengerSync = ps;
                hasLastSentPassengerSync = true;
                lastSentPassengerTime = now;
            }
        } else {
            OnFootSyncRaw sync{};
            uint16_t ofKeys = vKeys;
            uint16_t ofLr = 0;
            uint16_t ofUd = 0;
            // Drive walk/run/sprint keys & anim ID directly from GTA's authoritative CPed::m_nMoveState
            // (4=PEDMOVE_WALK, 6=PEDMOVE_RUN, 7=PEDMOVE_SPRINT) so PC & Android never see flickering
            // walk/sprint glitches during acceleration, turning, or deceleration.
            const bool isMovingState = (localMoveState == 4 || localMoveState == 6 || localMoveState == 7) || (horizSpeed > 0.02f);
            if (isMovingState) {
                ofUd = static_cast<uint16_t>(static_cast<int16_t>(fwdSpeed >= -0.01f ? -128 : 128));
                if (std::fabs(sideSpeed) > std::fabs(fwdSpeed) * 0.65f && std::fabs(sideSpeed) > 0.015f) {
                    ofLr = static_cast<uint16_t>(static_cast<int16_t>(sideSpeed > 0.0f ? 128 : -128));
                }
                if (localMoveState == 4) {
                    ofKeys |= 1024u; // KEY_WALK
                } else if (localMoveState == 7) {
                    ofKeys |= 8u; // KEY_SPRINT
                }
            }
            if (vz > 0.08f) {
                ofKeys |= 32u; // KEY_JUMP
            }
            if (localFiring) {
                ofKeys |= 4u; // KEY_FIRE
            }
            if (localAiming) {
                ofKeys |= 128u; // KEY_HANDBRAKE (aim)
            }
            if (localCrouching) {
                ofKeys |= 2u; // KEY_CROUCH
            }
            sync.lrAnalog = ofLr;
            sync.udAnalog = ofUd;
            sync.keys = ofKeys;
            sync.x = pos.x; sync.y = pos.y; sync.z = pos.z;
            sync.quatW = qw; sync.quatX = qx; sync.quatY = qy; sync.quatZ = qz;
            if (hasLastSentOnFootSync &&
                std::fabs(sync.quatW - lastSentOnFootSync.quatW) < 0.00001f &&
                std::fabs(sync.quatX - lastSentOnFootSync.quatX) < 0.00001f &&
                std::fabs(sync.quatY - lastSentOnFootSync.quatY) < 0.00001f &&
                std::fabs(sync.quatZ - lastSentOnFootSync.quatZ) < 0.00001f) {
                sync.quatW = lastSentOnFootSync.quatW;
                sync.quatX = lastSentOnFootSync.quatX;
                sync.quatY = lastSentOnFootSync.quatY;
                sync.quatZ = lastSentOnFootSync.quatZ;
            }
            sync.health = localHealth;
            sync.armour = localArmour;
            sync.currentWeapon = weapWithEx;
            // Combine live engine crouch/jetpack with server-assigned special action (RPC 88)
            uint8_t outSpecialAction = localSpecialAction;
            if (localCrouching) outSpecialAction = 1; // SPECIAL_ACTION_DUCK
            else if (localUsingJetpack) outSpecialAction = 2; // SPECIAL_ACTION_USEJETPACK
            sync.specialAction = outSpecialAction;
            sync.moveX = vx; sync.moveY = vy; sync.moveZ = vz;
            // Detect local vehicle surfing (standing on top of a streamed remote vehicle)
            for (const auto& vpair : remoteVehicles) {
                const auto& rv = vpair.second;
                if (!rv.vehicle) continue;
                const float sdx = pos.x - rv.x;
                const float sdy = pos.y - rv.y;
                const float sdz = pos.z - rv.z;
                if (sdx * sdx + sdy * sdy < 4.5f && sdz > 0.35f && sdz < 2.6f) {
                    sync.surfId = vpair.first;
                    sync.surfX = sdx;
                    sync.surfY = sdy;
                    sync.surfZ = sdz;
                    break;
                }
            }
            // Enforce server-configured SetPlayerWorldBounds (RPC 17)
            if (hasWorldBounds && spawned && !localSpectating) {
                const float clampedX = std::max(worldBoundMinX, std::min(worldBoundMaxX, pos.x));
                const float clampedY = std::max(worldBoundMinY, std::min(worldBoundMaxY, pos.y));
                if (clampedX != pos.x || clampedY != pos.y) {
                    const GTAVec3 clampedPos{clampedX, clampedY, pos.z};
                    runOnMainSync([clampedPos] {
                        auto& engine = GTAIOSMappedEngine::shared();
                        if (void* ped = engine.findPlayerPed(-1)) {
                            engine.setEntityPosition(ped, clampedPos, true);
                        }
                    });
                }
            }
            // Populate exact SA-MP 0.3.7 anim ID so PC, Android & iOS peers see exact posture & custom anims.
            const int64_t syncNowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                now.time_since_epoch()).count();
            if (localCustomAnimId > 0) {
                if (syncNowMs >= localCustomAnimUntilMs ||
                    (!localCustomAnimFreeze && (horizSpeed > 0.04f || vz > 0.08f))) {
                    localCustomAnimId = 0;
                    localCustomAnimUntilMs = 0;
                    localCustomAnimFreeze = false;
                }
            }
            if (localCustomAnimId > 0) {
                sync.animation = (static_cast<uint32_t>(localCustomAnimFlags) << 16) | static_cast<uint32_t>(localCustomAnimId);
            } else {
                uint16_t outAnimId = 1189; // PED:idle_stance
                if (localCrouching) {
                    outAnimId = 1274; // PED:weapon_crouch
                } else if (isMovingState) {
                    if (localMoveState == 4) outAnimId = 1266;        // PED:walk_player
                    else if (localMoveState == 7) outAnimId = 1246;   // PED:sprint_civi
                    else outAnimId = 1231;                            // PED:run_player
                }
                sync.animation = (0x8004u << 16) | static_cast<uint32_t>(outAnimId);
            }

            // Change detection + 500ms heartbeat (matches Android CLocalPlayer::SendOnFootFullSyncData)
            const bool needSend = immediateKeySync || !hasLastSentOnFootSync ||
                (now - lastSentOnFootTime >= std::chrono::milliseconds(500)) ||
                std::memcmp(&lastSentOnFootSync, &sync, sizeof(OnFootSyncRaw)) != 0;
            if (needSend) {
                RakNet::BitStream packet;
                packet.Write(static_cast<uint8_t>(ID_PLAYER_SYNC));
                packet.Write(reinterpret_cast<const char*>(&sync), sizeof(sync));
                client.Send(&packet, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                lastSentOnFootSync = sync;
                hasLastSentOnFootSync = true;
                lastSentOnFootTime = now;
            }
        }

        // Update live telemetry snapshot for UIKit HUD & Speedometer
        {
            std::lock_guard<std::mutex> lock(mutex);
            liveTelemetry.connected = true;
            liveTelemetry.spawned = spawned && !localSpectating;
            liveTelemetry.health = localHealth;
            liveTelemetry.armour = localArmour;
            liveTelemetry.money = localMoney;
            liveTelemetry.inVehicle = inVeh && sampVehId > 0;
            liveTelemetry.isDriver = isDriver;
            liveTelemetry.vehicleId = sampVehId;
            liveTelemetry.vehicleModelId = vehModelId;
            liveTelemetry.vehicleHealth = liveVehHp;
            liveTelemetry.speedKmh = liveSpeedMps * 3.6f;
            liveTelemetry.ping = client.GetLastPing();
            liveTelemetry.onlinePlayers = static_cast<int>(playerDirectory.size()) + 1;
            liveTelemetry.serverName = serverHostName;
        }
        lastLocalSync = now;

        // 1. Check pickup proximity (< 1.8m) -> notify server via RPC_PickedUpPickup (131)
        if (spawned && !localSpectating && !scriptPickups.empty()) {
            const int64_t nowMsVal = std::chrono::duration_cast<std::chrono::milliseconds>(
                now.time_since_epoch()).count();
            for (auto& kv : scriptPickups) {
                auto& pk = kv.second;
                if (nowMsVal - pk.lastPickedMs < 1500) continue;
                const float dx = pos.x - pk.x, dy = pos.y - pk.y, dz = pos.z - pk.z;
                if (dx * dx + dy * dy + dz * dz <= 3.24f) {
                    pk.lastPickedMs = nowMsVal;
                    RakNet::BitStream pbs;
                    int32_t pid = kv.first;
                    pbs.Write(pid);
                    client.RPC(&rpcPickedUpPickup, &pbs, HIGH_PRIORITY, RELIABLE_ORDERED, 0,
                               false, UNASSIGNED_NETWORK_ID, nullptr);
                }
            }
        }

        // 2. Interpolate moving world objects (MoveObject RPC 99)
        if (lastMoveTick.time_since_epoch().count() > 0) {
            const float dt = std::min(0.25f, std::chrono::duration<float>(now - lastMoveTick).count());
            for (auto& kv : worldObjects) {
                auto& obj = kv.second;
                if (!obj.moving || !obj.object) continue;
                const float dx = obj.targetX - obj.x;
                const float dy = obj.targetY - obj.y;
                const float dz = obj.targetZ - obj.z;
                const float dist = std::sqrt(dx * dx + dy * dy + dz * dz);
                const float step = obj.moveSpeed * dt;
                if (dist <= step || dist < 1e-3f) {
                    obj.x = obj.targetX; obj.y = obj.targetY; obj.z = obj.targetZ;
                    if (obj.hasTargetRot) {
                        obj.rxDeg = obj.targetRxDeg;
                        obj.ryDeg = obj.targetRyDeg;
                        obj.rzDeg = obj.targetRzDeg;
                        obj.headingRadians = degreesToRadians(obj.rzDeg);
                    }
                    obj.moving = false;
                } else {
                    const float inv = step / dist;
                    obj.x += dx * inv; obj.y += dy * inv; obj.z += dz * inv;
                    if (obj.hasTargetRot) {
                        obj.rxDeg += (obj.targetRxDeg - obj.rxDeg) * inv;
                        obj.ryDeg += (obj.targetRyDeg - obj.ryDeg) * inv;
                        obj.rzDeg += (obj.targetRzDeg - obj.rzDeg) * inv;
                        obj.headingRadians = degreesToRadians(obj.rzDeg);
                    }
                }
                void* ptr = obj.object;
                const GTAVec3 np{obj.x, obj.y, obj.z};
                const float nrx = obj.rxDeg, nry = obj.ryDeg, nrz = obj.rzDeg;
                runOnMainSync([ptr, np, nrx, nry, nrz] {
                    GTAIOSMappedEngine::shared().setEntityTransformEuler(ptr, np, nrx, nry, nrz, false);
                });
            }
        }
        lastMoveTick = now;

        // 3. Send ID_AIM_SYNC (203): Dynamic rate matching Android CalculateAimSendRate
        // Android: baseRate = NETMODE_HEADSYNC_SENDRATE (500), increases when targeting/firing
        // NETMODE_FIRING_SENDRATE (100) + playersInRange when firing
        // NETMODE_AIM_SENDRATE (300) + playersInRange when aiming
        // NETMODE_HEADSYNC_SENDRATE (500) when idle
        uint32_t aimSendRate = 500; // NETMODE_HEADSYNC_SENDRATE
        if (localFiring) {
            aimSendRate = 100 + static_cast<uint32_t>(playersInRange); // NETMODE_FIRING_SENDRATE + playersInRange
        } else if (localAiming) {
            aimSendRate = 300 + static_cast<uint32_t>(playersInRange); // NETMODE_AIM_SENDRATE + playersInRange
        }
        const auto aimInterval = std::chrono::milliseconds(aimSendRate);
        if (spawned && !localSpectating && now - lastAimSync >= aimInterval) {
            GTAVec3 camPos{}, camLook{};
            bool gotCam = false;
            runOnMainSync([&] {
                gotCam = GTAIOSMappedEngine::shared().getActiveCamera(camPos, camLook);
            });
            if (gotCam) {
                float fx = camLook.x - camPos.x, fy = camLook.y - camPos.y, fz = camLook.z - camPos.z;
                const float flen = std::sqrt(fx * fx + fy * fy + fz * fz);
                if (flen > 1e-4f) {
                    fx /= flen; fy /= flen; fz /= flen;
                    AimSyncRaw aim{};
                    aim.cameraMode = (localAiming || localFiring) ? 53 : 4; // 53=MODE_AIMWEAPON, 4=MODE_FOLLOWPED
                    aim.aimX = fx; aim.aimY = fy; aim.aimZ = fz;
                    aim.aimPosX = camPos.x; aim.aimPosY = camPos.y; aim.aimPosZ = camPos.z;
                    aim.aimZAngle = std::asin(std::max(-1.0f, std::min(1.0f, fz)));
                    const uint8_t wepState = localFiring ? 2u : 0u; // 2=WS_MORE_BULLETS
                    aim.cameraExtZoomAndWeaponState = static_cast<uint8_t>((wepState << 6) | 0x3Fu);
                    aim.aspectRatio = 0x55;
                    const bool needSendAim = !hasLastSentAimSync ||
                        (now - lastSentAimTime >= std::chrono::milliseconds(500)) ||
                        std::memcmp(&lastSentAimSync, &aim, sizeof(AimSyncRaw)) != 0;
                    if (needSendAim) {
                        RakNet::BitStream abs;
                        abs.Write(static_cast<uint8_t>(kPktAimSync));
                        abs.Write(reinterpret_cast<const char*>(&aim), sizeof(aim));
                        client.Send(&abs, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                        lastSentAimSync = aim;
                        hasLastSentAimSync = true;
                        lastSentAimTime = now;
                    }
                }
            }
            lastAimSync = now;
        }

        // 4. Outgoing bullet synchronization (ID_BULLET_SYNC = 206) on firearm ammo drop
        //    + outgoing melee GiveDamage (RPC 115) for cross-platform fist/melee PvP
        if (spawned && !localSpectating) {
            const int curWep = static_cast<int>(localCurrentWeapon);
            if (!inVeh && localFiring && curWep <= 15 && (nowMs - lastMeleeDamageMs) >= 420) {
                uint16_t bestVictim = kInvalidPlayerId;
                float bestDistSq = 2.3f * 2.3f;
                for (const auto& rp : remotePeds) {
                    if (rp.second.inVehicleId != 0) continue;
                    const float rx = rp.second.x - pos.x;
                    const float ry = rp.second.y - pos.y;
                    const float rz = rp.second.z - pos.z;
                    const float d2 = rx * rx + ry * ry + rz * rz;
                    if (d2 >= bestDistSq || d2 < 0.01f) continue;
                    const float invD = 1.0f / std::sqrt(d2);
                    const float dot = (rx * upX + ry * upY) * invD;
                    if (dot > 0.35f) {
                        bestDistSq = d2;
                        bestVictim = rp.first;
                    }
                }
                if (bestVictim != kInvalidPlayerId) {
                    lastMeleeDamageMs = nowMs;
                    const float meleeDmg = (curWep == 0 || curWep == 1) ? 2.64f : 6.6f;
                    sendGiveTakeDamage(client, false, bestVictim, meleeDmg,
                                       static_cast<uint32_t>(curWep), 3u);
                }
            }
            if (curWep >= 22 && curWep <= 38) {
                int curAmmo = -1;
                GTAVec3 camPos{}, camLook{};
                bool gotCam = false;
                runOnMainSync([&] {
                    auto& eng = GTAIOSMappedEngine::shared();
                    curAmmo = eng.getLocalPlayerWeaponAmmo(curWep);
                    gotCam = eng.getActiveCamera(camPos, camLook);
                });
                if (curWep == prevLocalWeapon && prevLocalWeaponAmmo > 0 && curAmmo >= 0 && curAmmo < prevLocalWeaponAmmo && gotCam) {
                    float dx = camLook.x - camPos.x, dy = camLook.y - camPos.y, dz = camLook.z - camPos.z;
                    const float dlen = std::sqrt(dx * dx + dy * dy + dz * dz);
                    if (dlen > 1e-4f) {
                        dx /= dlen; dy /= dlen; dz /= dlen;
                        const GTAVec3 origin{ pos.x, pos.y, pos.z + 0.55f };
                        float bestT = 80.0f;
                        BulletSyncRaw b{};
                        b.hitType = 0;
                        b.hitId = 0xFFFF;
                        b.weaponId = static_cast<uint8_t>(curWep);
                        b.originX = origin.x; b.originY = origin.y; b.originZ = origin.z;
                        b.hitX = origin.x + dx * bestT;
                        b.hitY = origin.y + dy * bestT;
                        b.hitZ = origin.z + dz * bestT;
                        // Ray-sphere test against streamed remote peds
                        for (const auto& rp : remotePeds) {
                            const float rx = rp.second.x - origin.x;
                            const float ry = rp.second.y - origin.y;
                            const float rz = (rp.second.z + 0.35f) - origin.z;
                            const float proj = rx * dx + ry * dy + rz * dz;
                            if (proj <= 0.2f || proj >= bestT) continue;
                            const float px = rx - dx * proj, py = ry - dy * proj, pz = rz - dz * proj;
                            if (px * px + py * py + pz * pz <= 0.65f * 0.65f) {
                                bestT = proj;
                                b.hitType = 1; // BULLET_HIT_TYPE_PLAYER
                                b.hitId = rp.first;
                                b.hitX = origin.x + dx * proj;
                                b.hitY = origin.y + dy * proj;
                                b.hitZ = origin.z + dz * proj;
                                b.offsetX = b.hitX - rp.second.x;
                                b.offsetY = b.hitY - rp.second.y;
                                b.offsetZ = b.hitZ - rp.second.z;
                            }
                        }
                        // Ray-sphere test against streamed vehicles
                        for (const auto& rv : remoteVehicles) {
                            if (inVeh && rv.first == sampVehId) continue;
                            const float rx = rv.second.x - origin.x;
                            const float ry = rv.second.y - origin.y;
                            const float rz = rv.second.z - origin.z;
                            const float proj = rx * dx + ry * dy + rz * dz;
                            if (proj <= 0.5f || proj >= bestT) continue;
                            const float px = rx - dx * proj, py = ry - dy * proj, pz = rz - dz * proj;
                            if (px * px + py * py + pz * pz <= 1.65f * 1.65f) {
                                bestT = proj;
                                b.hitType = 2; // BULLET_HIT_TYPE_VEHICLE
                                b.hitId = rv.first;
                                b.hitX = origin.x + dx * proj;
                                b.hitY = origin.y + dy * proj;
                                b.hitZ = origin.z + dz * proj;
                                b.offsetX = b.hitX - rv.second.x;
                                b.offsetY = b.hitY - rv.second.y;
                                b.offsetZ = b.hitZ - rv.second.z;
                            }
                        }
                        RakNet::BitStream bbs;
                        bbs.Write(static_cast<uint8_t>(kPktBulletSync));
                        bbs.Write(reinterpret_cast<const char*>(&b), sizeof(b));
                        client.Send(&bbs, HIGH_PRIORITY, RELIABLE, 1);

                        if (b.hitType == 1 && b.hitId != kInvalidPlayerId && (nowMs - lastNativeGiveDamageMs) > 120) {
                            const uint32_t bodypart = (b.offsetZ > 0.45f) ? 9u : ((b.offsetZ < -0.25f) ? 7u : 3u);
                            sendGiveTakeDamage(client, false, b.hitId, weaponDamageAmount(curWep),
                                               static_cast<uint32_t>(curWep), bodypart);
                        }
                    }
                }
                prevLocalWeapon = curWep;
                prevLocalWeaponAmmo = curAmmo;
            } else {
                prevLocalWeapon = curWep;
                prevLocalWeaponAmmo = -1;
            }
        }

        // 5. Outgoing trailer sync (ID_TRAILER_SYNC = 210) when driving a vehicle with a trailer
        if (spawned && !localSpectating && inVeh && isDriver && sampVehId > 0 &&
            now - lastTrailerSync >= std::chrono::milliseconds(150)) {
            auto vit = remoteVehicles.find(sampVehId);
            if (vit != remoteVehicles.end() && vit->second.trailerId > 0) {
                auto tit = remoteVehicles.find(vit->second.trailerId);
                if (tit != remoteVehicles.end() && tit->second.vehicle) {
                    void* tveh = tit->second.vehicle;
                    GTAVec3 tpos{}, tvel{}, tturn{};
                    float tqw = 1.0f, tqx = 0.0f, tqy = 0.0f, tqz = 0.0f;
                    bool gotTrailer = false;
                    runOnMainSync([&] {
                        auto& eng = GTAIOSMappedEngine::shared();
                        gotTrailer = eng.getEntityPosition(tveh, tpos);
                        if (gotTrailer) {
                            eng.getEntityQuaternion(tveh, tqw, tqx, tqy, tqz);
                            eng.getPhysicalMoveSpeed(tveh, tvel);
                            eng.getPhysicalTurnSpeed(tveh, tturn);
                        }
                    });
                    if (gotTrailer) {
                        TrailerSyncRaw ts{};
                        ts.trailerId = tit->first;
                        ts.x = tpos.x; ts.y = tpos.y; ts.z = tpos.z;
                        ts.qw = tqw; ts.qx = tqx; ts.qy = tqy; ts.qz = tqz;
                        ts.moveX = tvel.x; ts.moveY = tvel.y; ts.moveZ = tvel.z;
                        ts.turnX = tturn.x; ts.turnY = tturn.y; ts.turnZ = tturn.z;
                        RakNet::BitStream tbs;
                        tbs.Write(static_cast<uint8_t>(kPktTrailerSync));
                        tbs.Write(reinterpret_cast<const char*>(&ts), sizeof(ts));
                        client.Send(&tbs, HIGH_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                    }
                }
            }
            lastTrailerSync = now;
        }

        // 6. Outgoing unoccupied sync (ID_UNOCCUPIED_SYNC = 209) for nearby moved unoccupied vehicles
        // Matches Android CLocalPlayer::ProcessUnoccupiedSync hybrid logic:
        // - Priority 1: Player pushing/ramming vehicle (distance < 1.5m)
        // - Priority 2: Closest player to vehicle (if no one pushing)
        // - Only local player syncs if they have highest priority
        if (spawned && !localSpectating && now - lastUnoccSync >= std::chrono::milliseconds(500)) {
            int sentCount = 0;
            for (auto& kv : remoteVehicles) {
                if (sentCount >= 2) break;
                auto& rv = kv.second;
                if (!rv.vehicle) continue;
                if (inVeh && kv.first == sampVehId) continue;
                bool occupied = false;
                for (const auto& rp : remotePeds) {
                    if (rp.second.inVehicleId == kv.first) { occupied = true; break; }
                }
                if (occupied) continue;
                // Coarse distance pre-filter (50m) so we don't hop to the main thread for far-away vehicles
                const float approxDx = rv.x - pos.x, approxDy = rv.y - pos.y;
                if (approxDx * approxDx + approxDy * approxDy > 50.0f * 50.0f) continue;

                // Single main-thread query for live position, heading, velocity, turn speed, and health
                void* unoccVehPtr = rv.vehicle;
                GTAVec3 vpos{}, vvel{}, vturn{};
                float vhead = 0.0f, vhp = rv.health;
                bool okVeh = false;
                runOnMainSync([&] {
                    auto& eng = GTAIOSMappedEngine::shared();
                    okVeh = eng.getEntityPosition(unoccVehPtr, vpos);
                    if (okVeh) {
                        vhead = eng.getEntityHeadingRadians(unoccVehPtr);
                        eng.getPhysicalMoveSpeed(unoccVehPtr, vvel);
                        eng.getPhysicalTurnSpeed(unoccVehPtr, vturn);
                        int32_t vh = eng.getVehicleHandle(unoccVehPtr);
                        if (vh) vhp = eng.getVehicleHealthByHandle(vh);
                    }
                });
                if (!okVeh) continue;
                if (vhp <= 1.0f && !rv.deathNotified) {
                    rv.deathNotified = true;
                    RakNet::BitStream dbs;
                    dbs.Write(kv.first);
                    client.RPC(&rpcVehicleDestroyed, &dbs, HIGH_PRIORITY, RELIABLE_SEQUENCED, 0,
                               false, UNASSIGNED_NETWORK_ID, nullptr);
                    continue;
                }

                // Calculate distance from local player to vehicle
                const float dx = vpos.x - pos.x;
                const float dy = vpos.y - pos.y;
                const float dz = vpos.z - pos.z;
                const float distSq = dx * dx + dy * dy + dz * dz;
                if (distSq > 45.0f * 45.0f) continue;

                // Android hybrid logic: check if local player is pushing/ramming (< 1.5m)
                const bool isPushing = (distSq < 1.5f * 1.5f);

                // Check if any remote player is closer or pushing
                bool hasHigherPriorityRemote = false;
                float closestRemoteDistSq = distSq;
                for (const auto& rp : remotePeds) {
                    const float rdx = rp.second.x - vpos.x;
                    const float rdy = rp.second.y - vpos.y;
                    const float rdz = rp.second.z - vpos.z;
                    const float rdistSq = rdx * rdx + rdy * rdy + rdz * rdz;

                    if (rdistSq < 1.5f * 1.5f) {
                        hasHigherPriorityRemote = true;
                        break;
                    }
                    if (rdistSq < closestRemoteDistSq) {
                        closestRemoteDistSq = rdistSq;
                    }
                }

                // Only sync if local player has priority (pushing or closest when no one pushing)
                if (hasHigherPriorityRemote) continue;
                if (!isPushing && closestRemoteDistSq < distSq) continue;

                // Check if vehicle actually moved
                if (!rv.hasLastUnoccPos) {
                    rv.lastUnoccX = vpos.x; rv.lastUnoccY = vpos.y; rv.lastUnoccZ = vpos.z;
                    rv.hasLastUnoccPos = true;
                    continue;
                }
                const float mx = vpos.x - rv.lastUnoccX;
                const float my = vpos.y - rv.lastUnoccY;
                const float mz = vpos.z - rv.lastUnoccZ;
                if (mx * mx + my * my + mz * mz < 0.35f * 0.35f) continue;
                rv.lastUnoccX = vpos.x; rv.lastUnoccY = vpos.y; rv.lastUnoccZ = vpos.z;
                rv.x = vpos.x; rv.y = vpos.y; rv.z = vpos.z;

                #pragma pack(push, 1)
                struct UnoccupiedSyncOut {
                    uint16_t vehId;
                    uint8_t seatId;
                    float rollX, rollY, rollZ;
                    float dirX, dirY, dirZ;
                    float x, y, z;
                    float vx, vy, vz;
                    float tx, ty, tz;
                    float health;
                } uo{};
                #pragma pack(pop)
                uo.vehId = kv.first;
                uo.seatId = 1;
                uo.rollX = std::cos(vhead); uo.rollY = std::sin(vhead); uo.rollZ = 0.0f;
                uo.dirX = -std::sin(vhead); uo.dirY = std::cos(vhead); uo.dirZ = 0.0f;
                uo.x = vpos.x; uo.y = vpos.y; uo.z = vpos.z;
                uo.vx = vvel.x; uo.vy = vvel.y; uo.vz = vvel.z;
                uo.tx = vturn.x; uo.ty = vturn.y; uo.tz = vturn.z;
                uo.health = vhp;

                RakNet::BitStream ubs;
                ubs.Write(static_cast<uint8_t>(kPktUnoccupiedSync));
                ubs.Write(reinterpret_cast<const char*>(&uo), sizeof(uo));
                client.Send(&ubs, MEDIUM_PRIORITY, UNRELIABLE_SEQUENCED, 1);
                ++sentCount;
            }
            lastUnoccSync = now;
        }

        // 7. Outgoing TakeDamage (RPC 115) when local HP+Armour drops
        if (spawned && !localSpectating && !isDead) {
            if (hasPrevLocalVitals) {
                const int prevTotal = static_cast<int>(prevLocalHealthForDamage) + static_cast<int>(prevLocalArmourForDamage);
                const int curTotal = static_cast<int>(localHealth) + static_cast<int>(localArmour);
                const int lost = prevTotal - curTotal;
                if (lost > 0 && lost <= 150 && (nowMs - lastNativeTakeDamageMs) > 250) {
                    const bool recentAttacker = (lastAttackerPlayerId != kInvalidPlayerId && (nowMs - lastAttackerMs) < 1500);
                    const uint16_t issuerId = recentAttacker ? lastAttackerPlayerId : kInvalidPlayerId;
                    const uint32_t issuerWeap = recentAttacker ? static_cast<uint32_t>(lastAttackerWeapon) : 54u; // 54=collision/fall
                    sendGiveTakeDamage(client, true, issuerId, static_cast<float>(lost), issuerWeap, 3u);
                }
            }
            prevLocalHealthForDamage = localHealth;
            prevLocalArmourForDamage = localArmour;
            hasPrevLocalVitals = true;
        } else {
            hasPrevLocalVitals = false;
        }

        // 8. Outgoing ID_STATS_UPDATE (205), ID_WEAPONS_UPDATE (204), & RPC_SetInteriorId (118) every 500ms when changed
        if (spawned && !localSpectating && now - lastWeaponsStatsSync >= std::chrono::milliseconds(500)) {
            // Decay localDrunkLevel (~60/sec, matching SA-MP client ProcessDrunk for server FPS & alcohol systems)
            if (localDrunkLevel > 0) {
                const float dtSec = (lastDrunkDecayTime.time_since_epoch().count() > 0)
                    ? std::min(2.0f, std::chrono::duration<float>(now - lastDrunkDecayTime).count())
                    : 0.5f;
                const int32_t decay = std::max<int32_t>(1, static_cast<int32_t>(dtSec * 60.0f));
                localDrunkLevel = std::max<int32_t>(0, localDrunkLevel - decay);
            }
            lastDrunkDecayTime = now;
            lastWeaponsStatsSync = now;
            if (!hasLastStatsSync || localMoney != lastSyncedMoney || localDrunkLevel != lastSyncedDrunkLevel) {
                lastSyncedMoney = localMoney;
                lastSyncedDrunkLevel = localDrunkLevel;
                hasLastStatsSync = true;
                RakNet::BitStream sbs;
                sbs.Write(static_cast<uint8_t>(kPktStatsUpdate));
                sbs.Write(static_cast<int32_t>(localMoney));
                sbs.Write(static_cast<int32_t>(localDrunkLevel));
                client.Send(&sbs, HIGH_PRIORITY, UNRELIABLE, 0);
            }
            // Outgoing interior sync (RPC_SetInteriorId = 118, matches Android CLocalPlayer::UpdateRemoteInterior)
            int curInterior = -1;
            uint8_t curW[13]{};
            uint16_t curA[13]{};
            bool gotSlots = false;
            runOnMainSync([&] {
                auto& eng = GTAIOSMappedEngine::shared();
                curInterior = eng.getActiveInterior();
                if (!inVeh) {
                    gotSlots = eng.getLocalPlayerWeaponSlots(curW, curA);
                }
            });
            if (curInterior >= 0 && curInterior <= 255) {
                const uint8_t interiorByte = static_cast<uint8_t>(curInterior);
                if (!hasLastSyncedInterior || interiorByte != lastSyncedInterior) {
                    lastSyncedInterior = interiorByte;
                    hasLastSyncedInterior = true;
                    RakNet::BitStream ibs;
                    ibs.Write(interiorByte);
                    client.RPC(&rpcSetInteriorId, &ibs, HIGH_PRIORITY, RELIABLE, 0,
                               false, UNASSIGNED_NETWORK_ID, nullptr);
                }
            }
            if (!inVeh && gotSlots) {
                bool changed = !hasLastWeaponsSync;
                for (int i = 0; i < 13 && !changed; ++i) {
                    if (curW[i] != lastSyncedWeapons[i] || curA[i] != lastSyncedAmmo[i]) {
                        changed = true;
                    }
                }
                if (changed) {
                    std::memcpy(lastSyncedWeapons, curW, sizeof(curW));
                    std::memcpy(lastSyncedAmmo, curA, sizeof(curA));
                    hasLastWeaponsSync = true;
                    RakNet::BitStream wbs;
                    wbs.Write(static_cast<uint8_t>(kPktWeaponsUpdate));
                    wbs.Write(static_cast<uint16_t>(kInvalidPlayerId));
                    wbs.Write(static_cast<uint16_t>(kInvalidPlayerId));
                    for (uint8_t i = 0; i < 13; ++i) {
                        wbs.Write(i);
                        wbs.Write(lastSyncedWeapons[i]);
                        wbs.Write(lastSyncedAmmo[i]);
                    }
                    client.Send(&wbs, HIGH_PRIORITY, RELIABLE, 0);
                }
            }
        }
#else
        (void)client; (void)now;
#endif
    }

    void pumpDeferredWorldState() {
#if defined(__APPLE__)
        const auto now = std::chrono::steady_clock::now();
        const bool needPeriodicEnvSync =
            (hasServerWorldTime || hasServerWorldWeather) &&
            (lastWorldEnvSync.time_since_epoch().count() == 0 ||
             now - lastWorldEnvSync >= std::chrono::seconds(5));
        if (!hasPendingCamPos && !hasPendingCamLookAt && !pendingCamBehind &&
            !hasPendingTime && !hasPendingWeather && !hasPendingControllable &&
            !needPeriodicEnvSync) return;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning() || engine.isMobileMenuOpen()) return;
            if (hasPendingTime) {
                engine.setWorldTime(pendingHour, pendingMinute);
                hasPendingTime = false;
                lastWorldEnvSync = now;
            } else if (needPeriodicEnvSync && hasServerWorldTime) {
                engine.setWorldTime(serverWorldHour, serverWorldMinute);
                lastWorldEnvSync = now;
            }
            if (hasPendingWeather) {
                engine.setWorldWeather(pendingWeather);
                hasPendingWeather = false;
                lastWorldEnvSync = now;
            } else if (needPeriodicEnvSync && hasServerWorldWeather) {
                engine.setWorldWeather(serverWorldWeather);
                lastWorldEnvSync = now;
            }
            if (hasPendingControllable) {
                engine.setPlayerControllable(pendingControllable);
                hasPendingControllable = false;
            }
            if (hasPendingCamPos) {
                RLNotifyServerCameraActive();
                engine.setCameraPos(pendingCamPosX, pendingCamPosY, pendingCamPosZ);
                engine.cameraFade(0, 1);
                hasPendingCamPos = false;
            }
            if (hasPendingCamLookAt) {
                RLNotifyServerCameraActive();
                engine.setCameraLookAt(pendingCamLookX, pendingCamLookY, pendingCamLookZ, pendingCamCut);
                engine.cameraFade(0, 1);
                hasPendingCamLookAt = false;
            }
            if (pendingCamBehind) {
                RLNotifyServerCameraActive();
                engine.setCameraBehindPlayer();
                engine.cameraFade(0, 1);
                pendingCamBehind = false;
            }
        });
#endif
    }

    void pumpAttachedObjects() {
#if defined(__APPLE__)
        if (attachedObjects.empty()) return;
        bool spawned = false;
        { std::lock_guard<std::mutex> lock(mutex); spawned = current.localSpawned; }
        if (!spawned) return;
        uint16_t localId = kInvalidPlayerId;
        { std::lock_guard<std::mutex> lock(mutex); localId = current.localPlayerId; }
        std::vector<uint32_t> orphanKeys;
        runOnMainSync([&] {
            auto& engine = GTAIOSMappedEngine::shared();
            if (!engine.isWorldRunning()) return;
            GTAVec3 localPos{};
            float localHeading = 0.0f;
            void* localPed = engine.findPlayerPed(-1);
            const bool hasLocal = (localPed != nullptr) && engine.getEntityPosition(localPed, localPos);
            if (hasLocal) localHeading = engine.getEntityHeadingRadians(localPed);
            for (auto& kv : attachedObjects) {
                const uint32_t key = kv.first;
                const uint16_t pid = static_cast<uint16_t>(key >> 8);
                auto& ao = kv.second;
                const bool isLocal = (pid == localId);
                void* ownerPed = nullptr;
                GTAVec3 pPos{};
                float pHead = 0.0f;
                bool ok = false;
                if (isLocal) {
                    ownerPed = localPed;
                    ok = hasLocal;
                    pPos = localPos;
                    pHead = localHeading;
                } else {
                    auto rit = remotePeds.find(pid);
                    if (rit == remotePeds.end()) {
                        // Remote owner left stream — clean up orphaned attached object
                        {
                            std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                            renderAttachedObjects.erase(key);
                        }
                        if (ao.object) {
                            engine.destroyWorldObject(ao.object);
                            ao.object = nullptr;
                        }
                        orphanKeys.push_back(key);
                        continue;
                    }
                    ownerPed = rit->second.ped;
                    if (ownerPed) {
                        ok = engine.getEntityPosition(ownerPed, pPos);
                        pHead = engine.getEntityHeadingRadians(ownerPed);
                    }
                }
                if (!ok || !ownerPed) continue;
                if (!ao.object && ao.pendingSpawn) {
                    const float headDeg = pHead * (180.0f / kPi);
                    ao.object = engine.createWorldObject(ao.modelId, pPos, ao.rx, ao.ry, headDeg + ao.rz);
                    if (ao.object) {
                        // Disable collision so the attached object never fights the ped's physics!
                        engine.setObjectCollision(ao.object, false);
                        engine.updateAttachedObjectToPedBone(ao.object, ownerPed, ao.boneId,
                                                             ao.ox, ao.oy, ao.oz,
                                                             ao.rx, ao.ry, ao.rz,
                                                             ao.sx, ao.sy, ao.sz);
                        ao.pendingSpawn = false;
                        RenderAttachedObject ra{};
                        ra.object = ao.object;
                        ra.ped = ownerPed;
                        ra.isLocal = isLocal;
                        ra.boneId = ao.boneId;
                        ra.ox = ao.ox; ra.oy = ao.oy; ra.oz = ao.oz;
                        ra.rx = ao.rx; ra.ry = ao.ry; ra.rz = ao.rz;
                        ra.sx = ao.sx; ra.sy = ao.sy; ra.sz = ao.sz;
                        std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                        renderAttachedObjects[key] = ra;
                    } else if (++ao.spawnAttempts >= 30) {
                        ao.pendingSpawn = false;
                    }
                } else if (ao.object) {
                    // Keep ownerPed pointer refreshed (e.g. after remote ped re-stream)
                    std::lock_guard<std::mutex> lock(renderPedPosesMutex);
                    auto& ra = renderAttachedObjects[key];
                    ra.object = ao.object;
                    ra.ped = ownerPed;
                    ra.isLocal = isLocal;
                    ra.boneId = ao.boneId;
                    ra.ox = ao.ox; ra.oy = ao.oy; ra.oz = ao.oz;
                    ra.rx = ao.rx; ra.ry = ao.ry; ra.rz = ao.rz;
                    ra.sx = ao.sx; ra.sy = ao.sy; ra.sz = ao.sz;
                }
            }
        });
        for (uint32_t k : orphanKeys) attachedObjects.erase(k);
#endif
    }

    static float weaponDamageAmount(int weaponId) {
        switch (weaponId) {
            case 22: return 8.25f;  // 9mm
            case 23: return 13.2f;  // Silenced 9mm
            case 24: return 46.2f;  // Desert Eagle
            case 25: return 30.0f;  // Shotgun
            case 26: return 30.0f;  // Sawnoff
            case 27: return 30.0f;  // Combat Shotgun
            case 28: return 6.6f;   // Uzi
            case 29: return 8.25f;  // MP5
            case 30: return 9.9f;   // AK-47
            case 31: return 9.9f;   // M4
            case 32: return 6.6f;   // Tec-9
            case 33: return 24.75f; // Country Rifle
            case 34: return 41.25f; // Sniper Rifle
            case 38: return 46.2f;  // Minigun
            default: return 10.0f;
        }
    }

    void sendGiveTakeDamage(RakClient& client, bool bGiveOrTake, uint16_t playerId,
                            float amount, uint32_t weaponId, uint32_t bodypart) {
        RakNet::BitStream bs;
        bs.Write(bGiveOrTake);
        bs.Write(playerId);
        bs.Write(amount);
        bs.Write(weaponId);
        bs.Write(bodypart);
        client.RPC(&rpcGiveTakeDamage, &bs, HIGH_PRIORITY, RELIABLE_ORDERED, 0,
                   false, UNASSIGNED_NETWORK_ID, nullptr);
    }

    void pumpRemoteVehicleInterpolation(std::chrono::steady_clock::time_point now) {
#if defined(__APPLE__)
        if (remoteVehicles.empty()) return;
        const float dt = (lastRemoteVehInterp.time_since_epoch().count() > 0)
            ? std::chrono::duration<float>(now - lastRemoteVehInterp).count()
            : 0.016f;
        if (dt < 0.016f) return;
        lastRemoteVehInterp = now;
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            now.time_since_epoch()).count();

        std::lock_guard<std::mutex> lock(renderPedPosesMutex);
        for (auto& kv : remoteVehicles) {
            auto& rv = kv.second;
            if (!rv.vehicle || !rv.hasQuatSync || rv.lastSyncMs <= 0) continue;
            const float ageSec = (nowMs >= rv.lastSyncMs)
                ? static_cast<float>(nowMs - rv.lastSyncMs) * 0.001f
                : 0.0f;
            if (ageSec > 1.5f) {
                renderVehiclePoses.erase(rv.vehicle);
                continue;
            }
            auto vit = renderVehiclePoses.find(rv.vehicle);
            if (vit != renderVehiclePoses.end() && vit->second.hasRenderTransform) {
                rv.renderX = vit->second.renderX;
                rv.renderY = vit->second.renderY;
                rv.renderZ = vit->second.renderZ;
                rv.renderQw = vit->second.renderQw;
                rv.renderQx = vit->second.renderQx;
                rv.renderQy = vit->second.renderQy;
                rv.renderQz = vit->second.renderQz;
                rv.hasRenderTransform = true;
            }
        }
        // Keep seated drivers' & passengers' renderX/Y/Z glued to their vehicle's smooth render position
        // so overhead name tags follow the vehicle smoothly instead of staying at the entry spot.
        for (auto& pkv : remotePeds) {
            auto& rp = pkv.second;
            if (rp.inVehicleId == 0) continue;
            auto vit = remoteVehicles.find(rp.inVehicleId);
            if (vit != remoteVehicles.end() && vit->second.hasRenderTransform) {
                rp.renderX = vit->second.renderX;
                rp.renderY = vit->second.renderY;
                rp.renderZ = vit->second.renderZ + 0.35f;
                rp.hasRenderPos = true;
            }
        }
#else
        (void)now;
#endif
    }

    void pumpRemotePedInterpolation(std::chrono::steady_clock::time_point now) {
#if defined(__APPLE__)
        if (remotePeds.empty()) return;
        const float dt = (lastRemotePedInterp.time_since_epoch().count() > 0)
            ? std::chrono::duration<float>(now - lastRemotePedInterp).count()
            : 0.008f;
        if (dt < 0.016f) return;
        lastRemotePedInterp = now;
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            now.time_since_epoch()).count();

        std::vector<void*> toClearAnim;
        {
            std::lock_guard<std::mutex> lock(renderPedPosesMutex);
            for (auto& kv : remotePeds) {
                auto& rp = kv.second;
                if (!rp.ped) continue;
                if (rp.seatedInVehicle || rp.inVehicleId != 0) {
                    renderPedPoses.erase(rp.ped);
                    continue;
                }

                const float ageSec = (rp.lastSyncMs > 0 && nowMs >= rp.lastSyncMs)
                    ? static_cast<float>(nowMs - rp.lastSyncMs) * 0.001f
                    : 0.0f;

                if (rp.animMode >= 1 && rp.animMode <= 3 && ageSec > 0.65f) {
                    rp.animMode = 0;
                    rp.vx = rp.vy = rp.vz = 0.0f;
                    toClearAnim.push_back(rp.ped);
                }

                auto& pose = renderPedPoses[rp.ped];
                if (rp.surfingVehicleId != 0) {
                    auto vit = remoteVehicles.find(rp.surfingVehicleId);
                    if (vit != remoteVehicles.end() && vit->second.hasRenderTransform) {
                        const auto& rv = vit->second;
                        pose.targetX = rv.renderX + rp.surfX;
                        pose.targetY = rv.renderY + rp.surfY;
                        pose.targetZ = rv.renderZ + rp.surfZ;
                        pose.vx = pose.vy = pose.vz = 0.0f;
                    }
                }
                if (!pose.hasRenderPos) {
                    pose.targetX = rp.x;
                    pose.targetY = rp.y;
                    pose.targetZ = rp.z;
                    pose.targetHeading = rp.headingRadians;
                    pose.renderX = rp.x;
                    pose.renderY = rp.y;
                    pose.renderZ = rp.z;
                    pose.renderHeading = rp.headingRadians;
                    pose.hasRenderPos = true;
                    pose.lastSyncMs = rp.lastSyncMs;
                }
                pose.animMode = rp.animMode;
                // Keep rp.render* synced with frame-locked render pose for overhead name tags.
                rp.renderX = pose.renderX;
                rp.renderY = pose.renderY;
                rp.renderZ = pose.renderZ;
                rp.renderHeading = pose.renderHeading;
                rp.hasRenderPos = true;
            }
        }

        if (!toClearAnim.empty()) {
            runOnMainSync([&toClearAnim] {
                auto& engine = GTAIOSMappedEngine::shared();
                for (void* ped : toClearAnim) {
                    engine.clearPedAnimations(ped);
                }
            });
        }
#else
        (void)now;
#endif
    }

    // Runs synchronously on GTA's render thread inside RLHookRenderScene (RIGHT AFTER
    // CPed::ProcessControl and RIGHT BEFORE RenderScene draws any ped), completely eliminating
    // walk_player / run_player / sprint_civi root-motion back-and-forth glitching.
    // NOTE: Must NEVER delete/destroy entities here because CRenderer::ConstructRenderList()
    // has already populated CRenderer::ms_aVisibleEntityPtrs[] for this frame; entity
    // creations/deletions are drained in PostRenderCallback right after gOrigRenderScene().
    static void onPreRenderRemotePeds() {
#if defined(__APPLE__)
        gGameRenderThreadId = pthread_self();
        gGameRenderLastTickMs.store(gameTaskSteadyNowMs(), std::memory_order_release);
        gGameRenderThreadSeen.store(true, std::memory_order_release);

        Impl* self = nullptr;
        {
            std::lock_guard<std::mutex> g(nativeDamageMutex());
            self = nativeDamageImpl();
        }
        if (!self) return;
        const auto now = std::chrono::steady_clock::now();
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            now.time_since_epoch()).count();
        auto& engine = GTAIOSMappedEngine::shared();
        std::lock_guard<std::mutex> lock(self->renderPedPosesMutex);
        if (self->renderPedPoses.empty() && self->renderVehiclePoses.empty() &&
            self->renderAttachedObjects.empty()) {
            self->lastPreRenderTick = now;
            return;
        }
        const float dt = (self->lastPreRenderTick.time_since_epoch().count() > 0)
            ? std::chrono::duration<float>(now - self->lastPreRenderTick).count()
            : 0.016f;
        self->lastPreRenderTick = now;
        const float clampedDt = std::max(0.001f, std::min(dt, 0.05f));
        const float posAlpha = 1.0f - std::exp(-14.0f * clampedDt);
        const float rotAlpha = 1.0f - std::exp(-16.0f * clampedDt);

        // 1. Frame-locked remote vehicles (eliminates physics-vs-interp stutter & keeps driver seated cleanly)
        const float vehPosAlpha = 1.0f - std::exp(-15.0f * clampedDt);
        for (auto vit = self->renderVehiclePoses.begin(); vit != self->renderVehiclePoses.end(); ) {
            void* veh = vit->first;
            auto& vp = vit->second;
            if (!veh || engine.getVehicleHandle(veh) == 0) {
                vit = self->renderVehiclePoses.erase(vit);
                continue;
            }
            if (!vp.hasRenderTransform) { ++vit; continue; }

            const float ageSec = (vp.lastSyncMs > 0 && nowMs >= vp.lastSyncMs)
                ? static_cast<float>(nowMs - vp.lastSyncMs) * 0.001f
                : 0.0f;
            if (ageSec > 1.5f) { ++vit; continue; }

            const float predSec = std::min(ageSec, 0.12f);
            const float tx = vp.targetX + vp.vx * 50.0f * predSec;
            const float ty = vp.targetY + vp.vy * 50.0f * predSec;
            const float tz = vp.targetZ + vp.vz * 50.0f * predSec;

            const float dist = std::hypot(tx - vp.renderX, ty - vp.renderY);
            if (dist > 12.0f) {
                vp.renderX = vp.targetX; vp.renderY = vp.targetY; vp.renderZ = vp.targetZ;
                vp.renderQw = vp.targetQw; vp.renderQx = vp.targetQx; vp.renderQy = vp.targetQy; vp.renderQz = vp.targetQz;
            } else {
                vp.renderX += (tx - vp.renderX) * vehPosAlpha;
                vp.renderY += (ty - vp.renderY) * vehPosAlpha;
                vp.renderZ += (tz - vp.renderZ) * vehPosAlpha;

                float tqw = vp.targetQw, tqx = vp.targetQx, tqy = vp.targetQy, tqz = vp.targetQz;
                const float dot = vp.renderQw * tqw + vp.renderQx * tqx + vp.renderQy * tqy + vp.renderQz * tqz;
                if (dot < 0.0f) { tqw = -tqw; tqx = -tqx; tqy = -tqy; tqz = -tqz; }
                vp.renderQw += (tqw - vp.renderQw) * rotAlpha;
                vp.renderQx += (tqx - vp.renderQx) * rotAlpha;
                vp.renderQy += (tqy - vp.renderQy) * rotAlpha;
                vp.renderQz += (tqz - vp.renderQz) * rotAlpha;
                const float qlen = std::sqrt(vp.renderQw * vp.renderQw + vp.renderQx * vp.renderQx +
                                             vp.renderQy * vp.renderQy + vp.renderQz * vp.renderQz);
                if (qlen > 1e-5f) {
                    vp.renderQw /= qlen; vp.renderQx /= qlen; vp.renderQy /= qlen; vp.renderQz /= qlen;
                }
            }

            GTAVec3 oldVehPos{};
            const bool hadOldPos = engine.getEntityPosition(veh, oldVehPos);
            const GTAVec3 newVehPos{vp.renderX, vp.renderY, vp.renderZ};
            engine.setEntityTransformQuat(veh, newVehPos, vp.renderQw, vp.renderQx, vp.renderQy, vp.renderQz, true);
            engine.setPhysicalMoveSpeed(veh, vp.vx, vp.vy, vp.vz);
            engine.setPhysicalTurnSpeed(veh, 0.0f, 0.0f, 0.0f);
            auto shiftSeatedPed = [&](void*& pedPtr) {
                if (!pedPtr) return;
                if (engine.getPedHandle(pedPtr) == 0) {
                    pedPtr = nullptr;
                } else if (hadOldPos) {
                    GTAVec3 pedPos{};
                    if (engine.getEntityPosition(pedPtr, pedPos)) {
                        const GTAVec3 shifted{
                            pedPos.x + (newVehPos.x - oldVehPos.x),
                            pedPos.y + (newVehPos.y - oldVehPos.y),
                            pedPos.z + (newVehPos.z - oldVehPos.z)
                        };
                        // Never call UpdateSectors on a seated ped — only sync its RW frame!
                        engine.setEntityPosition(pedPtr, shifted, false);
                        engine.syncEntityRenderOnly(pedPtr);
                    }
                }
            };
            shiftSeatedPed(vp.driverPed);
            for (auto& paxPed : vp.passengerPeds) {
                shiftSeatedPed(paxPed);
            }
            vp.passengerPeds.erase(
                std::remove(vp.passengerPeds.begin(), vp.passengerPeds.end(), nullptr),
                vp.passengerPeds.end());
            ++vit;
        }

        for (auto pit = self->renderPedPoses.begin(); pit != self->renderPedPoses.end(); ) {
            void* ped = pit->first;
            auto& pose = pit->second;
            if (!ped || engine.getPedHandle(ped) == 0) {
                pit = self->renderPedPoses.erase(pit);
                continue;
            }
            if (!pose.hasRenderPos) { ++pit; continue; }

            // Vehicle Surfing: lock ped smoothly onto surfed vehicle's live interpolated position + offset
            if (pose.surfVehicle) {
                if (engine.getVehicleHandle(pose.surfVehicle) == 0) {
                    pose.surfVehicle = nullptr;
                } else {
                    GTAVec3 svPos{};
                    if (engine.getEntityPosition(pose.surfVehicle, svPos)) {
                        pose.renderX = svPos.x + pose.surfX;
                        pose.renderY = svPos.y + pose.surfY;
                        pose.renderZ = svPos.z + pose.surfZ;
                        float dh = pose.targetHeading - pose.renderHeading;
                        while (dh > kPi) dh -= 2.0f * kPi;
                        while (dh < -kPi) dh += 2.0f * kPi;
                        pose.renderHeading += dh * rotAlpha;
                        engine.setPedTransform(ped, GTAVec3{pose.renderX, pose.renderY, pose.renderZ}, pose.renderHeading, true);
                        engine.setPhysicalMoveSpeed(ped, 0.0f, 0.0f, 0.0f);
                        ++pit;
                        continue;
                    }
                }
            }

            const float ageSec = (pose.lastSyncMs > 0 && nowMs >= pose.lastSyncMs)
                ? static_cast<float>(nowMs - pose.lastSyncMs) * 0.001f
                : 0.0f;
            // Clamped short-horizon velocity prediction (max 120ms) for silky glide between packets.
            const float leadFrames = (pose.animMode >= 1 && pose.animMode <= 3)
                ? (std::min(ageSec, 0.12f) * 50.0f)
                : 0.0f;
            const float tx = pose.targetX + pose.vx * leadFrames;
            const float ty = pose.targetY + pose.vy * leadFrames;
            const float tz = pose.targetZ + pose.vz * leadFrames;

            const float dist = std::hypot(tx - pose.renderX, ty - pose.renderY);
            if (dist > 8.0f || (dist < 0.008f && pose.animMode == 0)) {
                pose.renderX = tx;
                pose.renderY = ty;
                pose.renderZ = tz;
                pose.renderHeading = pose.targetHeading;
            } else {
                pose.renderX += (tx - pose.renderX) * posAlpha;
                pose.renderY += (ty - pose.renderY) * posAlpha;
                pose.renderZ += (tz - pose.renderZ) * posAlpha;

                float dh = pose.targetHeading - pose.renderHeading;
                while (dh > kPi) dh -= 2.0f * kPi;
                while (dh < -kPi) dh += 2.0f * kPi;
                pose.renderHeading += dh * rotAlpha;
                while (pose.renderHeading > kPi) pose.renderHeading -= 2.0f * kPi;
                while (pose.renderHeading < -kPi) pose.renderHeading += 2.0f * kPi;
            }

            engine.setPedTransform(ped, GTAVec3{pose.renderX, pose.renderY, pose.renderZ}, pose.renderHeading, true);
            engine.setPhysicalMoveSpeed(ped, 0.0f, 0.0f, 0.0f);
            engine.setPhysicalTurnSpeed(ped, 0.0f, 0.0f, 0.0f);
            ++pit;
        }

        // 3. Frame-locked player attached objects (exact RpHAnimHierarchy 3D bone matrix every RenderScene frame)
        void* localPed = engine.findPlayerPed(-1);
        for (auto ait = self->renderAttachedObjects.begin(); ait != self->renderAttachedObjects.end(); ) {
            auto& ra = ait->second;
            if (!ra.object || engine.getObjectHandle(ra.object) == 0) {
                ait = self->renderAttachedObjects.erase(ait);
                continue;
            }
            void* ped = ra.isLocal ? localPed : ra.ped;
            if (!ped || (!ra.isLocal && engine.getPedHandle(ped) == 0)) {
                ++ait;
                continue;
            }
            engine.updateAttachedObjectToPedBone(ra.object, ped, ra.boneId,
                                                 ra.ox, ra.oy, ra.oz,
                                                 ra.rx, ra.ry, ra.rz,
                                                 ra.sx, ra.sy, ra.sz);
            ++ait;
        }
#endif
    }

    static std::mutex& nativeDamageMutex() {
        static std::mutex m;
        return m;
    }

    static Impl*& nativeDamageImpl() {
        static Impl* p = nullptr;
        return p;
    }

    static void onNativePedDamage(void* victimPed, void* damagerPed,
                                  float damageFactor, int32_t weaponType,
                                  int32_t bodyPart, bool victimIsLocal) {
        std::lock_guard<std::mutex> g(nativeDamageMutex());
        Impl* self = nativeDamageImpl();
        if (!self) return;
        std::lock_guard<std::mutex> lock(self->damageEventMutex);
        if (self->pendingDamageEvents.size() < 64) {
            self->pendingDamageEvents.push_back(PendingDamageEvent{
                victimPed, damagerPed, damageFactor, weaponType, bodyPart, victimIsLocal
            });
        }
    }

    void pumpNativeDamageEvents(RakClient& client, std::chrono::steady_clock::time_point now) {
        std::vector<PendingDamageEvent> batch;
        {
            std::lock_guard<std::mutex> lock(damageEventMutex);
            if (pendingDamageEvents.empty()) return;
            batch.swap(pendingDamageEvents);
        }
        bool spawned = false;
        {
            std::lock_guard<std::mutex> lock(mutex);
            spawned = current.localSpawned;
        }
        if (!spawned || localSpectating) return;

        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            now.time_since_epoch()).count();
        for (const auto& ev : batch) {
            const uint32_t weap = (ev.weaponType >= 0 && ev.weaponType <= 255)
                ? static_cast<uint32_t>(ev.weaponType) : 54u;
            const uint32_t bp = (ev.bodyPart >= 3 && ev.bodyPart <= 9)
                ? static_cast<uint32_t>(ev.bodyPart) : 3u;
            const float fallbackDmg = (weap <= 1u) ? 2.64f : ((weap <= 15u) ? 6.6f : weaponDamageAmount(static_cast<int>(weap)));
            const float dmg = (std::isfinite(ev.damageFactor) && ev.damageFactor > 0.01f)
                ? ev.damageFactor : fallbackDmg;

            if (!ev.victimIsLocal) {
                uint16_t victimId = kInvalidPlayerId;
                for (const auto& rp : remotePeds) {
                    if (rp.second.ped && rp.second.ped == ev.victimPed) {
                        victimId = rp.first;
                        break;
                    }
                }
                if (victimId != kInvalidPlayerId) {
                    sendGiveTakeDamage(client, false, victimId, dmg, weap, bp);
                    lastNativeGiveDamageMs = nowMs;
                    if (weap <= 15u) {
                        lastMeleeDamageMs = nowMs;
                    }
                }
            } else {
                uint16_t issuerId = kInvalidPlayerId;
                if (ev.damagerPed) {
                    for (const auto& rp : remotePeds) {
                        if (rp.second.ped && rp.second.ped == ev.damagerPed) {
                            issuerId = rp.first;
                            break;
                        }
                    }
                }
                uint32_t issuerWeap = weap;
                if (issuerId == kInvalidPlayerId &&
                    lastAttackerPlayerId != kInvalidPlayerId &&
                    (nowMs - lastAttackerMs) < 1500) {
                    issuerId = lastAttackerPlayerId;
                    issuerWeap = static_cast<uint32_t>(lastAttackerWeapon);
                } else if (issuerId != kInvalidPlayerId) {
                    lastAttackerPlayerId = issuerId;
                    lastAttackerWeapon = static_cast<uint8_t>(weap);
                    lastAttackerMs = nowMs;
                }
                sendGiveTakeDamage(client, true, issuerId, dmg, issuerWeap, bp);
                lastNativeTakeDamageMs = nowMs;
            }
        }
    }

    void pumpGameplay(RakClient& client, std::chrono::steady_clock::time_point now) {
        pumpOutgoing(client);
#if defined(__APPLE__)
        // Do not run GTA script opcodes or world/entity mutations while the native Map / Pause
        // menu is open — GTA's main loop is paused and script/pool calls can corrupt menu state.
        if (GTAIOSMappedEngine::shared().isMobileMenuOpen()) {
            return;
        }
#endif
        pumpDeferredWorldState();
        pumpLocalSpawn();
        pumpLocalModelChange();
        pumpRemoteSpawns();
        pumpRemoteVehicleInterpolation(now);
        pumpRemotePedInterpolation(now);
        pumpVehicles();
        pumpObjects();
        pumpAttachedObjects();
        pumpNativeDamageEvents(client, now);
        sendLocalOnFoot(client, now);
    }

    void run(std::string host, unsigned short port, std::string nickname, std::string password) {
        isRunning = true;
        shouldStop = false;
#if defined(__APPLE__)
        {
            std::lock_guard<std::mutex> g(nativeDamageMutex());
            nativeDamageImpl() = this;
        }
        GTAIOSMappedEngine::shared().setPedDamageCallback(&onNativePedDamage);
        GTAIOSMappedEngine::shared().setPreRenderCallback(&onPreRenderRemotePeds);
        GTAIOSMappedEngine::shared().setPostRenderCallback(&drainGameThreadTasksOnRenderThread);
#endif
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

                    const int32_t netVersion = kSampNetVersion037;
                    const char* clientVer = kClientVersion037;
                    challenge ^= static_cast<uint32_t>(netVersion);

                    emitChat(0xA9C4E4FF, "Connected. Joining the game...");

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
#if defined(__APPLE__)
                    // Append SampVoice v3.1 ConnectPacket trailer (signature 0xDeadBeef, version 11, micro=1)
                    // so the server's SampVoice plugin recognizes this iOS client natively.
                    {
                        const uint32_t svSig = SampVoiceIOS::kSignature;
                        const uint8_t svVer = SampVoiceIOS::kVersion;
                        const uint8_t svMicro = 1;
                        join.Write(svSig);
                        join.Write(svVer);
                        join.Write(svMicro);
                    }
                    SampVoiceIOS::shared().onRaknetConnect(activeHost, activePort);
#endif

                    const bool sent = client.RPC(&rpcClientJoin, &join, HIGH_PRIORITY, RELIABLE, 0, false, UNASSIGNED_NETWORK_ID, nullptr);
                    {
                        std::lock_guard<std::mutex> lock(mutex);
                        current.localPlayerId = myPlayerId;
                        current.joinSent = sent;
                        current.transportConnected = true;
                    }
                    joinSent = sent;
#if defined(__APPLE__)
                    // Start Aurora CEF immediately once ClientJoin is sent so omp-server's
                    // 10s OnPlayerConnect CEF handshake timer is met in <300ms.
                    if (sent && !cefStarted && !activeHost.empty() && myPlayerId != kInvalidPlayerId) {
                        cefStarted = true;
                        RLStartOmpCef(activeHost.c_str(), activePort, static_cast<int32_t>(myPlayerId));
                    }
#endif
                    publish(sent ? SampPhase::JoinSent : SampPhase::ConnectionFailed,
                            sent ? (std::string("ClientJoin ") + clientVer + " sent; waiting for InitGame.") : "Failed to send RPC_ClientJoin.", &client);
                } else if (id == ID_PLAYER_SYNC) {
                    handlePlayerSync(packet);
                } else if (id == kPktAimSync) {
                    handleAimSync(packet);
                } else if (id == kPktMarkerSync) {
                    handleMarkerSync(packet);
                } else if (id == kPktBulletSync) {
                    handleBulletSync(packet, client);
                } else if (id == kPktVehicleSync) {
                    handleVehicleSync(packet);
                } else if (id == kPktUnoccupiedSync) {
                    handleUnoccupiedSync(packet);
                } else if (id == kPktTrailerSync) {
                    handleTrailerSync(packet);
                } else if (id == kPktPassengerSync) {
                    handlePassengerSync(packet);
                } else if (id == kPktSpectatorSync) {
                    handleSpectatorSync(packet);
                } else if (id == kPktWeaponsUpdate) {
                    handleWeaponsUpdate(packet);
                } else if (id == kPktStatsUpdate) {
                    handleStatsUpdate(packet);
                } else if (id == kPktSampVoice) {
#if defined(__APPLE__)
                    if (packet->length > 1) {
                        SampVoiceIOS::shared().onControlPacket(packet->data + 1, packet->length - 1);
                    }
#endif
                } else if (id == kPktSongkranFx) {
#if defined(__APPLE__)
                    RealLifeEffectsIOS::shared().onSongkranFxPacket(packet->data, packet->length);
#endif
                    emitCustomPacket(id, packet->data, packet->length);
                } else if (id == kPktWeaponSkin) {
#if defined(__APPLE__)
                    handleWeaponSkinPacket(packet->data, packet->length);
#endif
                    emitCustomPacket(id, packet->data, packet->length);
                } else if (id == kPktKillFx) {
#if defined(__APPLE__)
                    RealLifeEffectsIOS::shared().onKillFxPacket(packet->data, packet->length);
#endif
                    emitCustomPacket(id, packet->data, packet->length);
                } else if (id == kPktZoneDome) {
#if defined(__APPLE__)
                    RealLifeEffectsIOS::shared().onZoneDomePacket(packet->data, packet->length);
#endif
                    emitCustomPacket(id, packet->data, packet->length);
                } else if (id == kPktPedClothes) {
#if defined(__APPLE__)
                    handlePedClothesPacket(packet->data, packet->length);
#endif
                    emitCustomPacket(id, packet->data, packet->length);
                } else if (id == kPktCef) {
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
                    publish(SampPhase::Disconnected, "Disconnected from server.", &client);
                    emitChat(0xFFAA44FF, "Server closed the connection.");
                    shouldStop = true;
                }

                client.DeallocatePacket(packet);
            }

            const auto now = std::chrono::steady_clock::now();
            pumpGameplay(client, now);
            if (!receivedAny) std::this_thread::sleep_for(std::chrono::milliseconds(4));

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
        {
            std::lock_guard<std::mutex> lock(mutex);
            playerDirectory.clear();
            textDraws.clear();
            textDrawSelectMode = false;
            liveTelemetry = {};
        }
        emitTextDraws();
        {
            std::lock_guard<std::mutex> lock(outgoingMutex);
            outgoingQueue.clear();
        }
#if defined(__APPLE__)
        GTAIOSMappedEngine::shared().setPreRenderCallback(nullptr);
        GTAIOSMappedEngine::shared().setPostRenderCallback(nullptr);
        GTAIOSMappedEngine::shared().setPedDamageCallback(nullptr);
        {
            std::lock_guard<std::mutex> lock(renderPedPosesMutex);
            renderPedPoses.clear();
            renderVehiclePoses.clear();
            renderAttachedObjects.clear();
        }
        {
            std::lock_guard<std::mutex> g(nativeDamageMutex());
            if (nativeDamageImpl() == this) nativeDamageImpl() = nullptr;
        }
        {
            std::lock_guard<std::mutex> lock(damageEventMutex);
            pendingDamageEvents.clear();
        }
        RLStopOmpCef();
        SampVoiceIOS::shared().onRaknetDisconnect();
        RealLifeEffectsIOS::shared().clearAll();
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

void SampIOSSession::setTextDrawCallback(TextDrawCallback callback) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->textDrawCallback = std::move(callback);
}

void SampIOSSession::setKillFeedCallback(KillFeedCallback callback) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->killFeedCallback = std::move(callback);
}

bool SampIOSSession::start(const std::string& host, unsigned short port, const std::string& nickname,
                           const std::string& password, StatusCallback callback) {
    if (impl_->isRunning) return false;
    if (impl_->worker.joinable()) impl_->worker.join();
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->current = {};
        impl_->liveTelemetry = {};
        impl_->playerDirectory.clear();
        impl_->textDraws.clear();
        impl_->gangZonesMap.clear();
        impl_->textDrawSelectMode = false;
        impl_->callback = std::move(callback);
    }
    {
        std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
        impl_->outgoingQueue.clear();
    }
    // Native remote peds are destroyed by Impl::run() before a session ends.
    // Do not clear this map here: doing so would orphan GTA ped pointers if a
    // start() follows an abnormal disconnect before the worker cleanup runs.
    {
        std::lock_guard<std::mutex> lock(impl_->scriptMapIconsMutex);
        impl_->scriptMapIcons.clear();
    }
    impl_->hasLocalSpawnInfo = false;
    impl_->localSpawnPending = false;
    impl_->localDeathSent = false;
    impl_->localDeathAtMs = 0;
    impl_->localSpectating = false;
    impl_->localSpecialAction = 0;
    impl_->rejectedBadVersion = false;
    impl_->hasPrevLocalPos = false;
    impl_->currentLocalVehicleId = 0;
    impl_->prevSyncedVehicleId = 0;
    impl_->lastMeleeDamageMs = 0;
    impl_->lastNativeGiveDamageMs = 0;
    impl_->lastNativeTakeDamageMs = 0;
    impl_->localCurrentWeapon = 0;
    impl_->pendingLocalModel = -1;
    impl_->pendingLocalModelAttempts = 0;
    // Reset sync tracking flags
    impl_->hasLastSentOnFootSync = false;
    impl_->hasLastSentInCarSync = false;
    impl_->hasLastSentPassengerSync = false;
    impl_->hasLastSentAimSync = false;
    impl_->hasLastStatsSync = false;
    impl_->hasLastWeaponsSync = false;
    impl_->hasLastSyncedInterior = false;
    impl_->lastSyncedInterior = 0;
    impl_->lastSyncedDrunkLevel = 0;
    impl_->localDrunkLevel = 0;
    impl_->lastDrunkDecayTime = {};
    impl_->lastSentOnFootTime = {};
    impl_->lastSentInCarTime = {};
    impl_->lastSentPassengerTime = {};
    impl_->lastSentAimTime = {};
    impl_->lastSpecSyncTime = {};
    impl_->removedBuildings.clear();
    impl_->attachedCameraObjectId = kInvalidPlayerId;
    impl_->worker = std::thread([this, host, port, nickname, password] {
        impl_->run(host, port, nickname.empty() ? "RealLifePlayer" : nickname, password);
    });
    return true;
}

std::vector<Samp3DTextLabel> SampIOSSession::text3DLabels() const {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    std::vector<Samp3DTextLabel> out;
    out.reserve(impl_->text3DLabelsMap.size());
    for (const auto& kv : impl_->text3DLabelsMap) {
        Samp3DTextLabel lbl = kv.second;
        // Resolve live position for labels attached to a moving player or vehicle
        if (lbl.attachedPlayerId != kInvalidPlayerId) {
            auto pit = impl_->remotePeds.find(lbl.attachedPlayerId);
            if (pit != impl_->remotePeds.end()) {
                lbl.x = pit->second.x + lbl.x;
                lbl.y = pit->second.y + lbl.y;
                lbl.z = pit->second.z + lbl.z;
            }
        } else if (lbl.attachedVehicleId != kInvalidPlayerId) {
            auto vit = impl_->remoteVehicles.find(lbl.attachedVehicleId);
            if (vit != impl_->remoteVehicles.end()) {
                lbl.x = vit->second.x + lbl.x;
                lbl.y = vit->second.y + lbl.y;
                lbl.z = vit->second.z + lbl.z;
            }
        }
        out.push_back(std::move(lbl));
    }
    return out;
}

std::vector<SampRemoteNameTag> SampIOSSession::remoteNameTags() const {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    std::vector<SampRemoteNameTag> out;
    out.reserve(impl_->remotePeds.size());
    const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
    for (const auto& kv : impl_->remotePeds) {
        const auto& st = kv.second;
        if (!st.ped || !st.showNameTag) continue;
        SampRemoteNameTag tag{};
        tag.playerId = st.playerId;
        tag.x = st.hasRenderPos ? st.renderX : st.x;
        tag.y = st.hasRenderPos ? st.renderY : st.y;
        tag.z = st.hasRenderPos ? st.renderZ : st.z;
        tag.health = st.health;
        tag.armour = st.armour;
        auto dit = impl_->playerDirectory.find(st.playerId);
        if (dit != impl_->playerDirectory.end()) {
            tag.name = dit->second.name;
            tag.color = dit->second.color;
        } else {
            tag.name = "Player " + std::to_string(st.playerId);
        }
        if (!st.chatBubble.empty() && nowMs < st.chatBubbleExpiryMs) {
            tag.chatBubble = st.chatBubble;
            tag.chatBubbleColor = st.chatBubbleColor;
            tag.chatBubbleDistance = st.chatBubbleDistance;
        }
        out.push_back(std::move(tag));
    }
    return out;
}

std::vector<SampGangZone> SampIOSSession::gangZones() const {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    std::vector<SampGangZone> out;
    out.reserve(impl_->gangZonesMap.size());
    for (const auto& kv : impl_->gangZonesMap) {
        out.push_back(kv.second);
    }
    return out;
}

bool SampIOSSession::requestScoreboardUpdate() {
    if (!impl_->isRunning) return false;
    Impl::OutgoingAction action{};
    action.kind = Impl::OutgoingAction::Kind::ScoreboardRequest;
    std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
    impl_->outgoingQueue.push_back(std::move(action));
    return true;
}

bool SampIOSSession::injectVirtualKeys(uint16_t keys, uint8_t exKey, int durationMs) {
    if (!impl_->isRunning) return false;
    const auto now = std::chrono::steady_clock::now();
    const int64_t expiry = std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count() +
                           std::max(100, std::min(1500, durationMs));
    impl_->virtualKeysMask.store(keys);
    impl_->virtualExKey.store(exKey);
    impl_->virtualKeysExpiryMs.store(expiry);
    impl_->forceImmediateLocalSync.store(true);
    return true;
}

bool SampIOSSession::requestEnterOrExitNearestVehicle(bool asPassenger) {
    if (!impl_->isRunning) return false;
    Impl::OutgoingAction action{};
    action.kind = Impl::OutgoingAction::Kind::EnterOrExitVehicle;
    action.boolParam = asPassenger;
    std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
    impl_->outgoingQueue.push_back(std::move(action));
    return true;
}

bool SampIOSSession::clickTextDraw(uint16_t textDrawId) {
    if (!impl_->isRunning) return false;
    Impl::OutgoingAction action{};
    action.kind = Impl::OutgoingAction::Kind::ClickTextDraw;
    action.u16Param = textDrawId;
    std::lock_guard<std::mutex> lock(impl_->outgoingMutex);
    impl_->outgoingQueue.push_back(std::move(action));
    return true;
}

bool SampIOSSession::cancelSelectTextDraw() {
    return clickTextDraw(0xFFFF);
}

SampLocalTelemetry SampIOSSession::telemetry() const {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    return impl_->liveTelemetry;
}

std::vector<SampScoreboardPlayer> SampIOSSession::scoreboardPlayers() const {
    std::vector<SampScoreboardPlayer> list;
    std::lock_guard<std::mutex> lock(impl_->mutex);
    bool hasLocal = false;
    for (const auto& pair : impl_->playerDirectory) {
        SampScoreboardPlayer row{};
        row.id = pair.first;
        row.name = pair.second.name.empty() ? ("Player_" + std::to_string(pair.first)) : pair.second.name;
        row.score = pair.second.score;
        row.ping = pair.second.ping;
        row.color = pair.second.color;
        row.isLocal = (pair.first == impl_->current.localPlayerId);
        if (row.isLocal) hasLocal = true;
        list.push_back(std::move(row));
    }
    if (!hasLocal && impl_->current.localPlayerId != kInvalidPlayerId) {
        SampScoreboardPlayer me{};
        me.id = impl_->current.localPlayerId;
        me.name = impl_->localNickname.empty() ? "You" : impl_->localNickname;
        me.score = 0;
        me.ping = impl_->liveTelemetry.ping;
        me.color = 0x66CCFFFF;
        me.isLocal = true;
        list.push_back(std::move(me));
    }
    std::sort(list.begin(), list.end(), [](const SampScoreboardPlayer& a, const SampScoreboardPlayer& b) {
        return a.id < b.id;
    });
    return list;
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
