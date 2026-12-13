#import "SampVoiceIOS.h"

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <vector>

#if defined(RL_HAS_OPUS)
#include <opus/opus.h>
#endif

namespace zonaapple {

namespace {

constexpr uint32_t kFrequency = 48000;
constexpr uint32_t kVoiceRateMs = 100;
constexpr int kFrameSamples = (kFrequency / 1000) * kVoiceRateMs; // 4800 samples (100 ms)
constexpr uint32_t kMaxVoicePacketSize = 1400;
constexpr int64_t kKeepAliveIntervalMs = 2000;

enum SVControlType : uint16_t {
    kCtrlServerInfo             = 0,
    kCtrlPluginInit             = 1,
    kCtrlMuteEnable             = 2,
    kCtrlMuteDisable            = 3,
    kCtrlStartRecord            = 4,
    kCtrlStopRecord             = 5,
    kCtrlAddKey                 = 6,
    kCtrlRemoveKey              = 7,
    kCtrlRemoveAllKeys          = 8,
    kCtrlCreateGStream          = 9,
    kCtrlCreateLPStream         = 10,
    kCtrlCreateLStreamAtVehicle = 11,
    kCtrlCreateLStreamAtPlayer  = 12,
    kCtrlCreateLStreamAtObject  = 13,
    kCtrlUpdateLStreamDistance  = 14,
    kCtrlUpdateLPStreamPosition = 15,
    kCtrlDeleteStream           = 16,
    kCtrlPressKey               = 17,
    kCtrlReleaseKey             = 18,
};

enum SVVoiceType : uint32_t {
    kVoiceKeepAlive   = 0,
    kVoiceAudioPacket = 1,
};

#pragma pack(push, 1)
struct SVControlHeader {
    uint16_t packet;
    uint16_t length;
};

struct SVServerInfo {
    uint32_t serverKey;
    uint16_t serverPort;
};

struct SVPluginInit {
    uint32_t bitrate;
    uint8_t  mute;
};

struct SVVoiceHeader {
    uint32_t hash;
    uint32_t svrkey;
    uint32_t packet;
    uint32_t stream;
    uint16_t sender;
    uint16_t length;
    uint32_t packid;
};
#pragma pack(pop)

static_assert(sizeof(SVVoiceHeader) == 24, "SVVoiceHeader must be 24 bytes");

static uint32_t calcCrc32c(const uint8_t* data, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    while (len--) {
        crc ^= *data++;
        for (int k = 0; k < 8; ++k) {
            crc = (crc & 1u) ? ((crc >> 1) ^ 0x82f63b78u) : (crc >> 1);
        }
    }
    return ~crc;
}

static uint32_t computeVoiceHash(const SVVoiceHeader& hdr) {
    const uint8_t* body = reinterpret_cast<const uint8_t*>(&hdr) + sizeof(hdr.hash);
    return calcCrc32c(body, sizeof(hdr) - sizeof(hdr.hash));
}

static int64_t nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

struct SpeakerDecoder {
#if defined(RL_HAS_OPUS)
    OpusDecoder* decoder = nullptr;
#endif
    uint32_t expectedPackId = 0;
    bool initialized = false;
};

struct VoiceStreamInfo {
    bool isLocal = false;
    bool isLocalAtPlayer = false;
    uint32_t targetId = 0;
    float distance = 30.0f;
    float x = 0.0f, y = 0.0f, z = 0.0f;
    bool hasPosition = false;
    uint32_t color = 0;
    std::string name;
};

static std::string extractStreamName(const uint8_t* data, size_t offset, size_t totalLen) {
    if (!data || offset >= totalLen) return {};
    const char* start = reinterpret_cast<const char*>(data + offset);
    const size_t maxLen = totalLen - offset;
    size_t len = 0;
    while (len < maxLen && start[len] != '\0') ++len;
    return std::string(start, len);
}

} // namespace

struct SampVoiceIOS::Impl {
    std::mutex mutex;
    SendControlFn sendControl;
    StatusFn statusCb;

    std::string serverHost;
    uint32_t serverKey = 0;
    uint16_t voicePort = 0;
    uint32_t bitrate = 24000;

    std::atomic<bool> running{false};
    std::atomic<bool> connected{false};
    std::atomic<bool> serverMuted{false};
    std::atomic<bool> talking{false};
    std::atomic<bool> serverRecording{false};

    int udpSock = -1;
    std::thread voiceThread;
    uint32_t outPackId = 0;
    std::vector<uint8_t> activeKeys;
    uint8_t pressedKey = 0x42; // 'B' default

#if defined(RL_HAS_OPUS)
    OpusEncoder* encoder = nullptr;
#endif
    std::unordered_map<uint32_t, SpeakerDecoder> decoders;
    std::unordered_map<uint32_t, VoiceStreamInfo> streams;
    std::unordered_map<uint16_t, int64_t> activeSpeakerLastMs;
    std::unordered_map<uint16_t, std::unordered_map<uint32_t, int64_t>> activeSpeakerStreams;
    float listenerX = 0.0f, listenerY = 0.0f, listenerZ = 0.0f;

    // Audio playback & mic capture (AVAudioEngine — managed strictly on audioQueue, never main thread)
    dispatch_queue_t audioQueue = nil;
    bool audioSessionConfigured = false;
    std::atomic<bool> playEngineRunning{false};
    std::mutex playbackNodeMutex;

    AVAudioEngine* playEngine = nil;
    AVAudioPlayerNode* playerNode = nil;
    AVAudioFormat* pcmFloat48k = nil;

    AVAudioEngine* recEngine = nil;
    AVAudioConverter* recConverter = nil;
    AVAudioFormat* pcmInt16_48k = nil;
    std::vector<int16_t> captureAccum;
    std::mutex captureMutex;

    Impl() {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
        audioQueue = dispatch_queue_create("com.reallife.sampvoice.audio", attr);
    }

    void emitStatus(const std::string& msg) {
        StatusFn cb;
        {
            std::lock_guard<std::mutex> lock(mutex);
            cb = statusCb;
        }
        if (cb) cb(msg);
    }

    // Must be called ONLY on audioQueue (never on main thread, never while holding impl_->mutex).
    void ensureAudioSessionOnAudioQueue() {
        AVAudioSession* session = [AVAudioSession sharedInstance];
        if (audioSessionConfigured && [session.category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) {
            return;
        }
        NSError* err = nil;
        [session setCategory:AVAudioSessionCategoryPlayAndRecord
                 withOptions:(AVAudioSessionCategoryOptionDefaultToSpeaker |
                              AVAudioSessionCategoryOptionMixWithOthers |
                              AVAudioSessionCategoryOptionAllowBluetooth)
                       error:&err];
        [session setPreferredSampleRate:48000.0 error:nil];
        [session setActive:YES error:&err];
        audioSessionConfigured = (err == nil);
    }

    void ensurePlaybackEngine() {
        if (playEngineRunning.load(std::memory_order_acquire)) return;
        dispatch_async(audioQueue, ^{
            if (!running) return;
            if (playEngine && playerNode && playEngine.isRunning) {
                playEngineRunning.store(true, std::memory_order_release);
                return;
            }
            ensureAudioSessionOnAudioQueue();
            AVAudioFormat* fmt = nil;
            {
                std::lock_guard<std::mutex> pl(playbackNodeMutex);
                if (!pcmFloat48k) {
                    pcmFloat48k = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                                   sampleRate:48000.0
                                                                     channels:1
                                                                  interleaved:NO];
                }
                fmt = pcmFloat48k;
            }
            if (!playEngine) {
                AVAudioEngine* eng = [AVAudioEngine new];
                AVAudioPlayerNode* node = [AVAudioPlayerNode new];
                [eng attachNode:node];
                [eng connect:node to:eng.mainMixerNode format:fmt];
                playEngine = eng;
                std::lock_guard<std::mutex> pl(playbackNodeMutex);
                playerNode = node;
            }
            NSError* err = nil;
            if (!playEngine.isRunning) {
                [playEngine startAndReturnError:&err];
            }
            if (playEngine.isRunning) {
                AVAudioPlayerNode* node = nil;
                {
                    std::lock_guard<std::mutex> pl(playbackNodeMutex);
                    node = playerNode;
                }
                if (node && !node.isPlaying) {
                    [node play];
                }
                playEngineRunning.store(true, std::memory_order_release);
            }
        });
    }

    void scheduleDecodedPcm(const int16_t* samples, int count, float gain = 1.0f) {
        if (!samples || count <= 0 || gain <= 0.005f) return;
        ensurePlaybackEngine();
        if (!playEngineRunning.load(std::memory_order_acquire)) return;
        AVAudioPlayerNode* node = nil;
        AVAudioFormat* fmt = nil;
        {
            std::lock_guard<std::mutex> pl(playbackNodeMutex);
            if (!playerNode || !pcmFloat48k) return;
            node = playerNode;
            fmt = pcmFloat48k;
        }
        AVAudioPCMBuffer* buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt
                                                              frameCapacity:(AVAudioFrameCount)count];
        if (!buf) return;
        buf.frameLength = (AVAudioFrameCount)count;
        float* dst = buf.floatChannelData[0];
        if (!dst) return;
        const float scale = (1.0f / 32768.0f) * std::max(0.0f, std::min(1.0f, gain));
        for (int i = 0; i < count; ++i) {
            dst[i] = static_cast<float>(samples[i]) * scale;
        }
        [node scheduleBuffer:buf completionHandler:nil];
        if (!node.isPlaying) {
            [node play];
        }
    }

    void startMicCapture() {
        AVAudioSession* session = [AVAudioSession sharedInstance];
        AVAudioSessionRecordPermission perm = session.recordPermission;
        if (perm == AVAudioSessionRecordPermissionGranted) {
            dispatch_async(audioQueue, ^{
                startMicCaptureOnAudioQueue();
            });
            return;
        }
        if (perm == AVAudioSessionRecordPermissionDenied) {
            emitStatus("SampVoice: Microphone permission denied in iOS Settings.");
            talking = false;
            return;
        }
        [session requestRecordPermission:^(BOOL granted) {
            if (!granted) {
                emitStatus("SampVoice: Microphone permission denied in iOS Settings.");
                talking = false;
                return;
            }
            dispatch_async(audioQueue, ^{
                startMicCaptureOnAudioQueue();
            });
        }];
    }

    // Must be called ONLY on audioQueue (never on main thread, never holding impl_->mutex).
    void startMicCaptureOnAudioQueue() {
        if (!running || !connected || (!talking && !serverRecording)) return;
        if (recEngine && recEngine.isRunning) return;

        ensureAudioSessionOnAudioQueue();
        if (!pcmInt16_48k) {
            pcmInt16_48k = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
                                                            sampleRate:48000.0
                                                              channels:1
                                                           interleaved:YES];
        }
        AVAudioEngine* eng = [AVAudioEngine new];
        AVAudioInputNode* input = eng.inputNode;
        AVAudioFormat* hwFmt = [input outputFormatForBus:0];
        if (!hwFmt || hwFmt.sampleRate <= 0 || hwFmt.channelCount == 0) {
            return;
        }
        AVAudioConverter* conv = [[AVAudioConverter alloc] initFromFormat:hwFmt toFormat:pcmInt16_48k];
        AVAudioFormat* outFmt = pcmInt16_48k;
        {
            std::lock_guard<std::mutex> cl(captureMutex);
            captureAccum.clear();
        }

        Impl* self = this;
        [input installTapOnBus:0 bufferSize:2048 format:hwFmt block:^(AVAudioPCMBuffer* buffer, AVAudioTime* when) {
            (void)when;
            if (!self->running || !self->connected || (!self->talking && !self->serverRecording)) return;
            if (self->serverMuted) return;
            self->onMicBuffer(buffer, conv, outFmt);
        }];

        NSError* err = nil;
        if (![eng startAndReturnError:&err]) {
            [input removeTapOnBus:0];
            return;
        }
        recEngine = eng;
        recConverter = conv;
    }

    void stopMicCapture() {
        dispatch_async(audioQueue, ^{
            if (recEngine) {
                [recEngine.inputNode removeTapOnBus:0];
                [recEngine stop];
                recEngine = nil;
            }
            recConverter = nil;
            {
                std::lock_guard<std::mutex> cl(captureMutex);
                captureAccum.clear();
            }
            {
                std::lock_guard<std::mutex> lock(mutex);
                outPackId = 0;
            }
        });
    }

    void onMicBuffer(AVAudioPCMBuffer* inBuf, AVAudioConverter* conv, AVAudioFormat* outFmt) {
        if (!inBuf || inBuf.frameLength == 0 || !conv || !outFmt) return;
        const double ratio = 48000.0 / inBuf.format.sampleRate;
        const AVAudioFrameCount outCap = (AVAudioFrameCount)std::ceil(inBuf.frameLength * ratio) + 64;
        AVAudioPCMBuffer* outBuf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:outFmt
                                                                 frameCapacity:outCap];
        if (!outBuf) return;

        __block BOOL supplied = NO;
        NSError* convErr = nil;
        [conv convertToBuffer:outBuf error:&convErr withInputFromBlock:^AVAudioBuffer*(AVAudioPacketCount inNumberOfPackets, AVAudioConverterInputStatus* outStatus) {
            (void)inNumberOfPackets;
            if (supplied) {
                *outStatus = AVAudioConverterInputStatus_NoDataNow;
                return nil;
            }
            supplied = YES;
            *outStatus = AVAudioConverterInputStatus_HaveData;
            return inBuf;
        }];
        if (convErr || outBuf.frameLength == 0 || !outBuf.int16ChannelData) return;

        const int16_t* pcm = outBuf.int16ChannelData[0];
        const size_t n = outBuf.frameLength;
        std::vector<std::vector<int16_t>> readyFrames;
        {
            std::lock_guard<std::mutex> cl(captureMutex);
            captureAccum.insert(captureAccum.end(), pcm, pcm + n);
            while (captureAccum.size() >= (size_t)kFrameSamples) {
                readyFrames.emplace_back(captureAccum.begin(), captureAccum.begin() + kFrameSamples);
                captureAccum.erase(captureAccum.begin(), captureAccum.begin() + kFrameSamples);
            }
        }
        for (const auto& frame : readyFrames) {
            encodeAndSendFrame(frame.data());
        }
    }

    void encodeAndSendFrame(const int16_t* pcm4800) {
#if defined(RL_HAS_OPUS)
        uint8_t packetBuf[kMaxVoicePacketSize];
        int encodedLen = 0;
        int sock = -1;
        uint32_t key = 0;
        uint32_t packId = 0;
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (!running || !connected || !encoder || udpSock < 0) return;
            encodedLen = opus_encode(encoder, pcm4800, kFrameSamples,
                                     packetBuf + sizeof(SVVoiceHeader),
                                     static_cast<opus_int32>(kMaxVoicePacketSize - sizeof(SVVoiceHeader)));
            if (encodedLen <= 0) return;
            sock = udpSock;
            key = serverKey;
            packId = outPackId++;
        }
        SVVoiceHeader hdr{};
        hdr.svrkey = key;
        hdr.packet = kVoiceAudioPacket;
        hdr.stream = 0;
        hdr.sender = 0;
        hdr.length = static_cast<uint16_t>(encodedLen);
        hdr.packid = packId;
        hdr.hash = computeVoiceHash(hdr);
        std::memcpy(packetBuf, &hdr, sizeof(hdr));
        send(sock, packetBuf, sizeof(hdr) + static_cast<size_t>(encodedLen), 0);
#else
        (void)pcm4800;
#endif
    }

    void handleIncomingVoicePacket(const SVVoiceHeader& hdr, const uint8_t* opusData, uint16_t opusLen) {
#if defined(RL_HAS_OPUS)
        if (opusLen == 0) return;
        const uint32_t channelKey = (static_cast<uint32_t>(hdr.sender) << 16) ^ hdr.stream;
        int16_t pcmOut[kFrameSamples];
        int decoded = 0;
        float gain = 1.0f;
        {
            std::lock_guard<std::mutex> lock(mutex);
            const int64_t now = nowMs();
            activeSpeakerLastMs[hdr.sender] = now;
            activeSpeakerStreams[hdr.sender][hdr.stream] = now;
            auto sit = streams.find(hdr.stream);
            if (sit != streams.end() && sit->second.isLocal && sit->second.hasPosition) {
                const float dx = sit->second.x - listenerX;
                const float dy = sit->second.y - listenerY;
                const float dz = sit->second.z - listenerZ;
                const float dist = std::sqrt(dx * dx + dy * dy + dz * dz);
                const float maxD = std::max(1.0f, sit->second.distance);
                gain = std::max(0.0f, std::min(1.0f, 1.0f - (dist / maxD)));
            }
            auto& spk = decoders[channelKey];
            if (!spk.decoder) {
                int err = 0;
                spk.decoder = opus_decoder_create(kFrequency, 1, &err);
                if (!spk.decoder || err != OPUS_OK) return;
            }
            if (!spk.initialized || hdr.packid == 0) {
                opus_decoder_ctl(spk.decoder, OPUS_RESET_STATE);
                spk.initialized = true;
                spk.expectedPackId = hdr.packid;
            } else if (hdr.packid < spk.expectedPackId) {
                return;
            }
            const int fec = (hdr.packid > spk.expectedPackId) ? 1 : 0;
            decoded = opus_decode(spk.decoder, opusData, opusLen, pcmOut, kFrameSamples, fec);
            spk.expectedPackId = hdr.packid + 1;
        }
        if (decoded > 0) {
            scheduleDecodedPcm(pcmOut, decoded, gain);
        }
#else
        (void)hdr; (void)opusData; (void)opusLen;
#endif
    }

    void voiceLoop() {
        SVVoiceHeader keepAlive{};
        {
            std::lock_guard<std::mutex> lock(mutex);
            keepAlive.svrkey = serverKey;
            keepAlive.packet = kVoiceKeepAlive;
            keepAlive.hash = computeVoiceHash(keepAlive);
        }
        int64_t lastKeepAlive = 0;
        uint8_t recvBuf[2048];

        while (running) {
            int sock = -1;
            {
                std::lock_guard<std::mutex> lock(mutex);
                sock = udpSock;
            }
            if (sock < 0) break;

            const int64_t now = nowMs();
            if (now - lastKeepAlive >= kKeepAliveIntervalMs) {
                send(sock, &keepAlive, sizeof(keepAlive), 0);
                lastKeepAlive = now;
            }

            struct pollfd pfd{};
            pfd.fd = sock;
            pfd.events = POLLIN;
            const int pr = poll(&pfd, 1, 100);
            if (pr <= 0) continue;

            const ssize_t n = recv(sock, recvBuf, sizeof(recvBuf), 0);
            if (n < static_cast<ssize_t>(sizeof(SVVoiceHeader))) continue;

            SVVoiceHeader hdr{};
            std::memcpy(&hdr, recvBuf, sizeof(hdr));
            if (hdr.hash != computeVoiceHash(hdr)) continue;
            if (static_cast<size_t>(n) != sizeof(SVVoiceHeader) + hdr.length) continue;
            if (hdr.packet == kVoiceKeepAlive) continue;
            if (!connected) continue;

            handleIncomingVoicePacket(hdr, recvBuf + sizeof(SVVoiceHeader), hdr.length);
        }
    }

    void destroyCodecsLocked() {
#if defined(RL_HAS_OPUS)
        if (encoder) {
            opus_encoder_destroy(encoder);
            encoder = nullptr;
        }
        for (auto& kv : decoders) {
            if (kv.second.decoder) opus_decoder_destroy(kv.second.decoder);
        }
#endif
        decoders.clear();
        streams.clear();
        activeSpeakerLastMs.clear();
        activeSpeakerStreams.clear();
    }

    void stopAll(bool waitAudioQueue = false) {
        running = false;
        connected = false;
        talking = false;
        serverRecording = false;
        serverMuted = false;
        playEngineRunning.store(false, std::memory_order_release);

        int sockToClose = -1;
        {
            std::lock_guard<std::mutex> lock(mutex);
            sockToClose = udpSock;
            udpSock = -1;
            activeKeys.clear();
            outPackId = 0;
        }
        if (sockToClose >= 0) close(sockToClose);
        if (voiceThread.joinable()) voiceThread.join();

        void (^teardownAudio)(void) = ^{
            if (recEngine) {
                [recEngine.inputNode removeTapOnBus:0];
                [recEngine stop];
                recEngine = nil;
            }
            recConverter = nil;
            {
                std::lock_guard<std::mutex> cl(captureMutex);
                captureAccum.clear();
            }
            AVAudioPlayerNode* nodeToStop = nil;
            {
                std::lock_guard<std::mutex> pl(playbackNodeMutex);
                nodeToStop = playerNode;
                playerNode = nil;
            }
            if (nodeToStop) { [nodeToStop stop]; }
            if (playEngine) { [playEngine stop]; }
            playEngine = nil;
        };
        if (waitAudioQueue) {
            dispatch_sync(audioQueue, teardownAudio);
        } else {
            dispatch_async(audioQueue, teardownAudio);
        }

        std::lock_guard<std::mutex> lock(mutex);
        destroyCodecsLocked();
    }
};

SampVoiceIOS& SampVoiceIOS::shared() {
    static SampVoiceIOS instance;
    return instance;
}

SampVoiceIOS::SampVoiceIOS() : impl_(new Impl()) {}
SampVoiceIOS::~SampVoiceIOS() { impl_->stopAll(true); delete impl_; }

void SampVoiceIOS::setSendControlCallback(SendControlFn fn) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->sendControl = std::move(fn);
}

void SampVoiceIOS::setStatusCallback(StatusFn fn) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->statusCb = std::move(fn);
}

void SampVoiceIOS::onRaknetConnect(const std::string& host, uint16_t gamePort) {
    (void)gamePort;
    impl_->stopAll();
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->serverHost = host;
    impl_->pressedKey = 0x42;
}

void SampVoiceIOS::onRaknetDisconnect() {
    impl_->stopAll();
}

void SampVoiceIOS::onControlPacket(const uint8_t* payload, size_t length) {
    if (!payload || length < sizeof(SVControlHeader)) return;
    SVControlHeader ch{};
    std::memcpy(&ch, payload, sizeof(ch));
    if (sizeof(ch) + ch.length > length) return;
    const uint8_t* data = payload + sizeof(ch);

    switch (ch.packet) {
        case kCtrlServerInfo: {
            if (ch.length < sizeof(SVServerInfo)) return;
            SVServerInfo info{};
            std::memcpy(&info, data, sizeof(info));

            impl_->stopAll();
            std::string host;
            {
                std::lock_guard<std::mutex> lock(impl_->mutex);
                host = impl_->serverHost;
            }
            if (host.empty() || info.serverPort == 0) return;

            struct addrinfo hints{}, *res = nullptr;
            hints.ai_family = AF_INET;
            hints.ai_socktype = SOCK_DGRAM;
            char portStr[16];
            std::snprintf(portStr, sizeof(portStr), "%u", info.serverPort);
            if (getaddrinfo(host.c_str(), portStr, &hints, &res) != 0 || !res) return;

            int sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
            if (sock < 0) { freeaddrinfo(res); return; }
            int rcvBuf = 512 * 1024;
            setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf));
            if (connect(sock, res->ai_addr, res->ai_addrlen) != 0) {
                close(sock);
                freeaddrinfo(res);
                return;
            }
            freeaddrinfo(res);

            {
                std::lock_guard<std::mutex> lock(impl_->mutex);
                impl_->udpSock = sock;
                impl_->serverKey = info.serverKey;
                impl_->voicePort = info.serverPort;
                impl_->outPackId = 0;
                impl_->running = true;
            }
            impl_->voiceThread = std::thread([this]() { impl_->voiceLoop(); });
            break;
        }
        case kCtrlPluginInit: {
            if (ch.length < sizeof(SVPluginInit)) return;
            SVPluginInit init{};
            std::memcpy(&init, data, sizeof(init));
            {
                std::lock_guard<std::mutex> lock(impl_->mutex);
                impl_->bitrate = init.bitrate > 0 ? init.bitrate : 24000;
                impl_->serverMuted = (init.mute != 0);
#if defined(RL_HAS_OPUS)
                if (impl_->encoder) { opus_encoder_destroy(impl_->encoder); impl_->encoder = nullptr; }
                int err = 0;
                impl_->encoder = opus_encoder_create(kFrequency, 1, OPUS_APPLICATION_VOIP, &err);
                if (impl_->encoder && err == OPUS_OK) {
                    opus_encoder_ctl(impl_->encoder, OPUS_SET_BITRATE(impl_->bitrate));
                    opus_encoder_ctl(impl_->encoder, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
                    opus_encoder_ctl(impl_->encoder, OPUS_SET_COMPLEXITY(8));
                    opus_encoder_ctl(impl_->encoder, OPUS_SET_FORCE_CHANNELS(1));
                    opus_encoder_ctl(impl_->encoder, OPUS_SET_INBAND_FEC(1));
                    opus_encoder_ctl(impl_->encoder, OPUS_SET_PACKET_LOSS_PERC(10));
                }
#endif
                impl_->connected = true;
            }
            impl_->ensurePlaybackEngine();
#if defined(RL_HAS_OPUS)
            impl_->emitStatus("SampVoice connected (Opus 48 kHz active).");
#else
            impl_->emitStatus("SampVoice connected (control channel only; libopus not linked).");
#endif
            break;
        }
        case kCtrlMuteEnable:
            impl_->serverMuted = true;
            break;
        case kCtrlMuteDisable:
            impl_->serverMuted = false;
            break;
        case kCtrlStartRecord:
            impl_->serverRecording = true;
            impl_->startMicCapture();
            break;
        case kCtrlStopRecord:
            impl_->serverRecording = false;
            if (!impl_->talking) impl_->stopMicCapture();
            break;
        case kCtrlAddKey:
            if (ch.length >= 1) {
                std::lock_guard<std::mutex> lock(impl_->mutex);
                const uint8_t key = data[0];
                if (std::find(impl_->activeKeys.begin(), impl_->activeKeys.end(), key) == impl_->activeKeys.end()) {
                    impl_->activeKeys.push_back(key);
                }
                impl_->pressedKey = impl_->activeKeys.front();
            }
            break;
        case kCtrlRemoveKey:
            if (ch.length >= 1) {
                std::lock_guard<std::mutex> lock(impl_->mutex);
                const uint8_t key = data[0];
                impl_->activeKeys.erase(std::remove(impl_->activeKeys.begin(), impl_->activeKeys.end(), key),
                                        impl_->activeKeys.end());
                if (!impl_->activeKeys.empty()) impl_->pressedKey = impl_->activeKeys.front();
            }
            break;
        case kCtrlRemoveAllKeys: {
            std::lock_guard<std::mutex> lock(impl_->mutex);
            impl_->activeKeys.clear();
            break;
        }
        case kCtrlCreateGStream:
            if (ch.length >= 4) {
                uint32_t sid = 0; std::memcpy(&sid, data, 4);
                uint32_t color = 0;
                if (ch.length >= 8) std::memcpy(&color, data + 4, 4);
                std::string name = (ch.length > 8) ? extractStreamName(data, 8, ch.length) : std::string{};
                std::lock_guard<std::mutex> lock(impl_->mutex);
                VoiceStreamInfo si{};
                si.isLocal = false;
                si.color = color;
                si.name = std::move(name);
                impl_->streams[sid] = std::move(si);
            }
            break;
        case kCtrlCreateLPStream:
            if (ch.length >= 20) {
                uint32_t sid = 0; float dist = 30.0f, px = 0, py = 0, pz = 0;
                uint32_t color = 0;
                std::memcpy(&sid, data, 4);
                std::memcpy(&dist, data + 4, 4);
                std::memcpy(&px, data + 8, 4);
                std::memcpy(&py, data + 12, 4);
                std::memcpy(&pz, data + 16, 4);
                if (ch.length >= 24) std::memcpy(&color, data + 20, 4);
                std::string name = (ch.length > 24) ? extractStreamName(data, 24, ch.length) : std::string{};
                std::lock_guard<std::mutex> lock(impl_->mutex);
                VoiceStreamInfo si{};
                si.isLocal = true;
                si.distance = dist;
                si.x = px; si.y = py; si.z = pz;
                si.hasPosition = true;
                si.color = color;
                si.name = std::move(name);
                impl_->streams[sid] = std::move(si);
            }
            break;
        case kCtrlCreateLStreamAtVehicle:
        case kCtrlCreateLStreamAtPlayer:
        case kCtrlCreateLStreamAtObject:
            if (ch.length >= 8) {
                uint32_t sid = 0; float dist = 30.0f;
                uint32_t target = 0;
                uint32_t color = 0;
                std::memcpy(&sid, data, 4);
                std::memcpy(&dist, data + 4, 4);
                if (ch.length >= 12) std::memcpy(&target, data + 8, 4);
                if (ch.length >= 16) std::memcpy(&color, data + 12, 4);
                std::string name = (ch.length > 16) ? extractStreamName(data, 16, ch.length) : std::string{};
                std::lock_guard<std::mutex> lock(impl_->mutex);
                VoiceStreamInfo si{};
                si.isLocal = true;
                si.isLocalAtPlayer = (ch.packet == kCtrlCreateLStreamAtPlayer);
                si.targetId = target;
                si.distance = dist;
                si.hasPosition = false;
                si.color = color;
                si.name = std::move(name);
                impl_->streams[sid] = std::move(si);
            }
            break;
        case kCtrlUpdateLStreamDistance:
            if (ch.length >= 8) {
                uint32_t sid = 0; float dist = 30.0f;
                std::memcpy(&sid, data, 4); std::memcpy(&dist, data + 4, 4);
                std::lock_guard<std::mutex> lock(impl_->mutex);
                auto it = impl_->streams.find(sid);
                if (it != impl_->streams.end()) it->second.distance = dist;
            }
            break;
        case kCtrlUpdateLPStreamPosition:
            if (ch.length >= 16) {
                uint32_t sid = 0; float px = 0, py = 0, pz = 0;
                std::memcpy(&sid, data, 4);
                std::memcpy(&px, data + 4, 4);
                std::memcpy(&py, data + 8, 4);
                std::memcpy(&pz, data + 12, 4);
                std::lock_guard<std::mutex> lock(impl_->mutex);
                auto it = impl_->streams.find(sid);
                if (it != impl_->streams.end()) {
                    it->second.x = px; it->second.y = py; it->second.z = pz; it->second.hasPosition = true;
                }
            }
            break;
        case kCtrlDeleteStream:
            if (ch.length >= 4) {
                uint32_t sid = 0; std::memcpy(&sid, data, 4);
                std::lock_guard<std::mutex> lock(impl_->mutex);
                impl_->streams.erase(sid);
                for (auto& kv : impl_->activeSpeakerStreams) {
                    kv.second.erase(sid);
                }
            }
            break;
        default:
            break;
    }
}

void SampVoiceIOS::setTalking(bool talking) {
    if (!impl_->connected) {
        impl_->talking = false;
        return;
    }
    const bool prev = impl_->talking.exchange(talking);
    if (prev == talking) return;

    SendControlFn sendFn;
    uint8_t keyId = 0x42;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        sendFn = impl_->sendControl;
        keyId = impl_->pressedKey;
    }
    if (sendFn) {
        sendFn(talking ? kCtrlPressKey : kCtrlReleaseKey, &keyId, 1);
    }
    if (talking) {
        impl_->startMicCapture();
    } else if (!impl_->serverRecording) {
        impl_->stopMicCapture();
    }
}

bool SampVoiceIOS::isTalking() const { return impl_->talking; }
bool SampVoiceIOS::isConnected() const { return impl_->connected; }
bool SampVoiceIOS::isServerMuted() const { return impl_->serverMuted; }

void SampVoiceIOS::updateListenerPosition(float x, float y, float z) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->listenerX = x;
    impl_->listenerY = y;
    impl_->listenerZ = z;
}

std::vector<uint16_t> SampVoiceIOS::activeSpeakers() const {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    const int64_t now = nowMs();
    std::vector<uint16_t> out;
    for (const auto& kv : impl_->activeSpeakerLastMs) {
        if (now - kv.second <= 600) out.push_back(kv.first);
    }
    return out;
}

std::vector<ActiveSpeakerInfo> SampVoiceIOS::activeSpeakerInfos() const {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    const int64_t now = nowMs();
    std::vector<ActiveSpeakerInfo> out;
    for (const auto& spkKv : impl_->activeSpeakerStreams) {
        ActiveSpeakerInfo entry{};
        entry.playerId = spkKv.first;
        for (const auto& stKv : spkKv.second) {
            if (now - stKv.second > 600) continue;
            VoiceStreamTag tag{};
            tag.streamId = stKv.first;
            auto sit = impl_->streams.find(stKv.first);
            if (sit != impl_->streams.end()) {
                tag.color = sit->second.color;
                tag.name = sit->second.name;
                tag.isLocal = sit->second.isLocal;
                tag.isLocalAtPlayer = sit->second.isLocalAtPlayer;
                tag.targetId = sit->second.targetId;
                tag.distance = sit->second.distance;
            }
            entry.streams.push_back(std::move(tag));
        }
        if (!entry.streams.empty()) {
            out.push_back(std::move(entry));
        }
    }
    std::sort(out.begin(), out.end(), [](const ActiveSpeakerInfo& a, const ActiveSpeakerInfo& b) {
        return a.playerId < b.playerId;
    });
    return out;
}

} // namespace zonaapple
