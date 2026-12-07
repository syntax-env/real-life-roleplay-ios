#import "OmpCefClient.h"
#import "RealLifeCefOverlay.h"

#import <CommonCrypto/CommonCryptor.h>
#import <CommonCrypto/CommonDigest.h>
#include <arpa/inet.h>
#include <cerrno>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include <zlib.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "OmpCefCrypto.h"
#include "OmpCefKcp.h"
#include "GTAIOSMappedEngine.h"

namespace {

using namespace zonaapple::ompcef;

constexpr uint8_t kTypeRequestJoin = 0;
constexpr uint8_t kTypeHandshakeChallenge = 1;
constexpr uint8_t kTypeHandshakeFinalize = 2;
constexpr uint8_t kTypeJoinResponse = 3;
constexpr uint8_t kTypeServerConfig = 4;
constexpr uint8_t kTypeRequestFiles = 5;
constexpr uint8_t kTypeFileData = 6;
constexpr uint8_t kTypeDownloadComplete = 7;
constexpr uint8_t kTypePressKey = 8;
constexpr uint8_t kTypeEmitEvent = 9;
constexpr uint8_t kTypeEmitBrowserEvent = 10;
constexpr uint8_t kTypeClientEmitEvent = 11;

constexpr uint8_t kArgString = 0;
constexpr uint8_t kArgInt = 1;
constexpr uint8_t kArgFloat = 2;
constexpr uint8_t kArgBool = 3;

constexpr uint32_t kMaxCookieBytes = 64;
constexpr uint32_t kMaxPublicKeyBytes = 32;
constexpr uint32_t kMaxResourceKeyBytes = 64;
constexpr uint32_t kMaxFileChunkBytes = 64 * 1024;
constexpr uint32_t kClientVersion = (1u << 24) | (4u << 16) | (2u << 8) | 0u; // 1.4.2.0

constexpr int kMaxJoinAttempts = 16;
constexpr uint64_t kJoinInitialDelayMs = 150;
constexpr uint64_t kJoinRetryMs = 600;
constexpr int kCefPortOffset = 2;

struct OmpArg {
    uint8_t type = kArgString;
    std::string strVal;
    int32_t intVal = 0;
    float floatVal = 0.0f;
    bool boolVal = false;

    static OmpArg makeStr(std::string s) { OmpArg a; a.type = kArgString; a.strVal = std::move(s); return a; }
    static OmpArg makeInt(int32_t v) { OmpArg a; a.type = kArgInt; a.intVal = v; return a; }
    static OmpArg makeFloat(float v) { OmpArg a; a.type = kArgFloat; a.floatVal = v; return a; }
    static OmpArg makeBool(bool v) { OmpArg a; a.type = kArgBool; a.boolVal = v; return a; }
};

struct OmpPkt {
    uint8_t type = 0;
    int32_t playerId = 0;
    uint32_t clientVersion = 0;
    std::vector<uint8_t> cookie;
    std::vector<uint8_t> publicKey;
    bool accepted = false;
    uint32_t kcpConvId = 0;
    std::string manifestJson;
    uint8_t rejectReason = 0;
    uint32_t serverVersion = 0;
    std::string message;
    std::vector<uint8_t> masterResourceKey;
    bool resourcesLoaderUi = true;
    std::string resourceName;
    std::string relativePath;
    std::string fileHash;
    int32_t chunkIndex = 0;
    int32_t totalChunks = 0;
    std::vector<uint8_t> data;
    int32_t browserId = 0;
    std::string eventName;
    std::vector<OmpArg> args;
};

// Little-endian wire writers
static void writeU8(std::vector<uint8_t>& out, uint8_t v) { out.push_back(v); }
static void writeU16(std::vector<uint8_t>& out, uint16_t v) {
    out.push_back(static_cast<uint8_t>(v & 0xFF));
    out.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
}
static void writeU32(std::vector<uint8_t>& out, uint32_t v) {
    out.push_back(static_cast<uint8_t>(v & 0xFF));
    out.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
    out.push_back(static_cast<uint8_t>((v >> 16) & 0xFF));
    out.push_back(static_cast<uint8_t>((v >> 24) & 0xFF));
}
static void writeI32(std::vector<uint8_t>& out, int32_t v) {
    writeU32(out, static_cast<uint32_t>(v));
}
static void writeF32(std::vector<uint8_t>& out, float v) {
    uint32_t bits = 0;
    std::memcpy(&bits, &v, 4);
    writeU32(out, bits);
}
static void writeStr(std::vector<uint8_t>& out, const std::string& s) {
    size_t n = std::min<size_t>(s.size(), 4096);
    writeU16(out, static_cast<uint16_t>(n));
    if (n > 0) out.insert(out.end(), s.data(), s.data() + n);
}
static void writeBytes(std::vector<uint8_t>& out, const std::vector<uint8_t>& b) {
    writeU32(out, static_cast<uint32_t>(b.size()));
    if (!b.empty()) out.insert(out.end(), b.begin(), b.end());
}

// Little-endian wire reader
struct WireReader {
    const uint8_t* ptr = nullptr;
    size_t len = 0;
    size_t pos = 0;

    bool has(size_t n) const { return pos <= len && (len - pos) >= n; }
    bool u8(uint8_t& v) { if (!has(1)) return false; v = ptr[pos++]; return true; }
    bool u16(uint16_t& v) {
        if (!has(2)) return false;
        v = static_cast<uint16_t>(ptr[pos]) | (static_cast<uint16_t>(ptr[pos + 1]) << 8);
        pos += 2;
        return true;
    }
    bool u32(uint32_t& v) {
        if (!has(4)) return false;
        v = static_cast<uint32_t>(ptr[pos]) |
            (static_cast<uint32_t>(ptr[pos + 1]) << 8) |
            (static_cast<uint32_t>(ptr[pos + 2]) << 16) |
            (static_cast<uint32_t>(ptr[pos + 3]) << 24);
        pos += 4;
        return true;
    }
    bool i32(int32_t& v) { uint32_t u = 0; if (!u32(u)) return false; v = static_cast<int32_t>(u); return true; }
    bool f32(float& v) { uint32_t u = 0; if (!u32(u)) return false; std::memcpy(&v, &u, 4); return true; }
    bool str(std::string& out) {
        uint16_t n = 0;
        if (!u16(n) || !has(n)) return false;
        out.assign(reinterpret_cast<const char*>(ptr + pos), n);
        pos += n;
        return true;
    }
    bool bytes(std::vector<uint8_t>& out, uint32_t maxLen) {
        uint32_t n = 0;
        if (!u32(n) || n > maxLen || !has(n)) return false;
        out.assign(ptr + pos, ptr + pos + n);
        pos += n;
        return true;
    }
};

static std::vector<uint8_t> encodeRequestJoin(int32_t playerId, uint32_t clientVer) {
    std::vector<uint8_t> out;
    writeU8(out, kTypeRequestJoin);
    writeI32(out, playerId);
    writeU32(out, clientVer);
    return out;
}

static std::vector<uint8_t> encodeHandshakeFinalize(const std::vector<uint8_t>& cookie,
                                                    const uint8_t clientPk[32]) {
    std::vector<uint8_t> out;
    writeU8(out, kTypeHandshakeFinalize);
    writeBytes(out, cookie);
    std::vector<uint8_t> pk(clientPk, clientPk + 32);
    writeBytes(out, pk);
    return out;
}

static std::vector<uint8_t> encodeRequestFiles(const std::vector<std::pair<std::string, std::string>>& files) {
    std::vector<uint8_t> out;
    writeU8(out, kTypeRequestFiles);
    writeU16(out, static_cast<uint16_t>(files.size()));
    for (const auto& f : files) {
        writeStr(out, f.first);
        writeStr(out, f.second);
    }
    return out;
}

static std::vector<uint8_t> encodeDownloadComplete() {
    return {kTypeDownloadComplete};
}

static std::vector<uint8_t> encodeClientEmitEvent(int32_t browserId,
                                                  const std::string& name,
                                                  const std::vector<OmpArg>& args) {
    std::vector<uint8_t> out;
    writeU8(out, kTypeClientEmitEvent);
    writeI32(out, browserId);
    writeStr(out, name);
    writeU8(out, static_cast<uint8_t>(std::min<size_t>(args.size(), 255)));
    for (size_t i = 0; i < args.size() && i < 255; ++i) {
        const auto& a = args[i];
        writeU8(out, a.type);
        switch (a.type) {
            case kArgString: writeStr(out, a.strVal); break;
            case kArgInt:    writeI32(out, a.intVal); break;
            case kArgFloat:  writeF32(out, a.floatVal); break;
            case kArgBool:   writeU8(out, a.boolVal ? 1 : 0); break;
            default: break;
        }
    }
    return out;
}

static bool decodePacket(const uint8_t* data, size_t len, OmpPkt& p) {
    if (!data || len < 1) return false;
    WireReader r{data, len, 0};
    if (!r.u8(p.type)) return false;

    switch (p.type) {
        case kTypeHandshakeChallenge:
        case kTypeHandshakeFinalize:
            return r.bytes(p.cookie, kMaxCookieBytes) &&
                   r.bytes(p.publicKey, kMaxPublicKeyBytes);
        case kTypeJoinResponse: {
            uint8_t acc = 0;
            if (!r.u8(acc) || !r.u32(p.kcpConvId) || !r.str(p.manifestJson)) return false;
            p.accepted = (acc != 0);
            if (r.has(1)) {
                r.u8(p.rejectReason);
                if (r.has(4)) r.u32(p.serverVersion);
                if (r.has(4)) r.u32(p.clientVersion);
                if (r.has(2)) r.str(p.message);
            }
            return true;
        }
        case kTypeServerConfig: {
            uint8_t loader = 0;
            if (!r.bytes(p.masterResourceKey, kMaxResourceKeyBytes) || !r.u8(loader)) return false;
            p.resourcesLoaderUi = (loader != 0);
            return true;
        }
        case kTypeFileData:
            return r.str(p.resourceName) &&
                   r.str(p.relativePath) &&
                   r.str(p.fileHash) &&
                   r.i32(p.chunkIndex) &&
                   r.i32(p.totalChunks) &&
                   r.bytes(p.data, kMaxFileChunkBytes);
        case kTypeDownloadComplete:
        case kTypePressKey:
            return true;
        case kTypeEmitEvent:
        case kTypeEmitBrowserEvent:
        case kTypeClientEmitEvent: {
            uint8_t count = 0;
            if (!r.i32(p.browserId) || !r.str(p.eventName) || !r.u8(count)) return false;
            p.args.clear();
            p.args.reserve(count);
            for (uint8_t i = 0; i < count; ++i) {
                uint8_t t = 0;
                if (!r.u8(t)) return false;
                switch (t) {
                    case kArgString: {
                        std::string s;
                        if (!r.str(s)) return false;
                        p.args.push_back(OmpArg::makeStr(std::move(s)));
                        break;
                    }
                    case kArgInt: {
                        int32_t v = 0;
                        if (!r.i32(v)) return false;
                        p.args.push_back(OmpArg::makeInt(v));
                        break;
                    }
                    case kArgFloat: {
                        float v = 0.0f;
                        if (!r.f32(v)) return false;
                        p.args.push_back(OmpArg::makeFloat(v));
                        break;
                    }
                    case kArgBool: {
                        uint8_t v = 0;
                        if (!r.u8(v)) return false;
                        p.args.push_back(OmpArg::makeBool(v != 0));
                        break;
                    }
                    default:
                        return false;
                }
            }
            return true;
        }
        default:
            return false;
    }
}

static bool isServerCommand(const std::string& name) {
    static const std::unordered_set<std::string> kCmds = {
        "CreateBrowser", "CreateWorldBrowser", "CreateWorld2DBrowser",
        "SetWorld2DBrowserPos", "SetBrowserVisible", "SetBrowserLayer",
        "DestroyBrowser", "ReloadBrowser", "FocusBrowser", "LoadUrl",
        "EnableDevTools", "AttachBrowserToObject", "DetachBrowserFromObject",
        "MuteBrowser", "SetAudioMode", "SetAudioSettings",
        "ToggleHudComponent", "ToggleSpawnScreen", "ClearChat",
        "ToggleChatInput", "SetKeyCapture", "EnableKey",
        "ExitGame", "SetEscapeMenuMode", "SetPlayerListMode"
    };
    return kCmds.find(name) != kCmds.end();
}

static std::string sha256Hex(const uint8_t* data, size_t len) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data, static_cast<CC_LONG>(len), digest);
    char hex[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) {
        std::snprintf(hex + i * 2, 3, "%02x", digest[i]);
    }
    hex[CC_SHA256_DIGEST_LENGTH * 2] = '\0';
    return std::string(hex);
}

static bool equalsIgnoreCase(const std::string& a, const std::string& b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); ++i) {
        char ca = a[i]; if (ca >= 'A' && ca <= 'Z') ca = static_cast<char>(ca + 32);
        char cb = b[i]; if (cb >= 'A' && cb <= 'Z') cb = static_cast<char>(cb + 32);
        if (ca != cb) return false;
    }
    return true;
}

static bool aesCbcDecrypt(const uint8_t* ct, size_t ctLen,
                          const uint8_t* key, size_t keyLen,
                          const uint8_t iv[16],
                          std::vector<uint8_t>& outPlain) {
    if (!ct || ctLen == 0 || !key || (keyLen != 16 && keyLen != 24 && keyLen != 32)) return false;
    outPlain.resize(ctLen + kCCBlockSizeAES128);
    size_t moved = 0;
    CCCryptorStatus st = CCCrypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding,
                                 key, keyLen, iv, ct, ctLen,
                                 outPlain.data(), outPlain.size(), &moved);
    if (st != kCCSuccess) {
        outPlain.clear();
        return false;
    }
    outPlain.resize(moved);
    return true;
}

static bool decodeResourceEntry(const std::vector<uint8_t>& input,
                                const std::vector<uint8_t>& masterKey,
                                std::vector<uint8_t>& out) {
    if (input.size() >= 6 &&
        input[0] == 'O' && input[1] == 'C' && input[2] == 'E' && input[3] == 'F' && input[4] == '2') {
        uint8_t flags = input[5];
        if ((flags & 1u) == 0) {
            out.assign(input.begin() + 6, input.end());
            return true;
        }
        if (input.size() < 6 + 16) return false;
        return aesCbcDecrypt(input.data() + 22, input.size() - 22,
                             masterKey.data(), masterKey.size(),
                             input.data() + 6, out);
    }
    if (input.size() < 16) return false;
    return aesCbcDecrypt(input.data() + 16, input.size() - 16,
                         masterKey.data(), masterKey.size(),
                         input.data(), out);
}

static inline uint16_t zipU16(const uint8_t* p) {
    return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

static inline uint32_t zipU32(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

static bool unpackZipCentralDirectory(const uint8_t* pak, size_t len,
                                      std::unordered_map<std::string, std::vector<uint8_t>>& entries) {
    if (!pak || len < 22) return false;
    size_t scanStart = (len > 22 + 65536) ? (len - 22 - 65536) : 0;
    size_t eocd = len;
    for (size_t i = len - 22;; --i) {
        if (pak[i] == 0x50 && pak[i + 1] == 0x4B && pak[i + 2] == 0x05 && pak[i + 3] == 0x06) {
            eocd = i;
            break;
        }
        if (i == scanStart) break;
    }
    if (eocd == len) return false;

    uint16_t cdCount = zipU16(pak + eocd + 10);
    uint32_t cdOffset = zipU32(pak + eocd + 16);
    if (cdOffset >= len) return false;

    size_t p = cdOffset;
    for (uint16_t n = 0; n < cdCount; ++n) {
        if (p + 46 > len) return false;
        if (!(pak[p] == 0x50 && pak[p + 1] == 0x4B && pak[p + 2] == 0x01 && pak[p + 3] == 0x02)) return false;
        uint16_t method = zipU16(pak + p + 10);
        uint32_t compSize = zipU32(pak + p + 20);
        uint32_t uncompSize = zipU32(pak + p + 24);
        uint16_t nameLen = zipU16(pak + p + 28);
        uint16_t extraLen = zipU16(pak + p + 30);
        uint16_t commentLen = zipU16(pak + p + 32);
        uint32_t localOffset = zipU32(pak + p + 42);
        if (p + 46 + nameLen + extraLen + commentLen > len) return false;

        std::string name(reinterpret_cast<const char*>(pak + p + 46), nameLen);
        p += 46 + nameLen + extraLen + commentLen;
        if (!name.empty() && name.back() == '/') continue;

        if (localOffset + 30 > len) return false;
        if (!(pak[localOffset] == 0x50 && pak[localOffset + 1] == 0x4B &&
              pak[localOffset + 2] == 0x03 && pak[localOffset + 3] == 0x04)) return false;
        uint16_t lNameLen = zipU16(pak + localOffset + 26);
        uint16_t lExtraLen = zipU16(pak + localOffset + 28);
        size_t dataStart = static_cast<size_t>(localOffset) + 30 + lNameLen + lExtraLen;
        if (dataStart + compSize > len) return false;

        if (method == 0) {
            entries[name] = std::vector<uint8_t>(pak + dataStart, pak + dataStart + compSize);
        } else if (method == 8) {
            if (uncompSize > 64u * 1024u * 1024u) return false;
            std::vector<uint8_t> inflated(uncompSize);
            z_stream zs{};
            zs.next_in = const_cast<Bytef*>(pak + dataStart);
            zs.avail_in = compSize;
            zs.next_out = inflated.data();
            zs.avail_out = uncompSize;
            if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) return false;
            int rc = inflate(&zs, Z_FINISH);
            inflateEnd(&zs);
            if (rc != Z_STREAM_END || zs.total_out != uncompSize) return false;
            entries[name] = std::move(inflated);
        } else {
            return false;
        }
    }
    return true;
}

static NSString *argsToJsonString(const std::vector<OmpArg>& args) {
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:args.size()];
    for (const auto& a : args) {
        switch (a.type) {
            case kArgString: {
                NSString *s = [[NSString alloc] initWithBytes:a.strVal.data() length:a.strVal.size() encoding:NSUTF8StringEncoding];
                [arr addObject:(s ?: @"")];
                break;
            }
            case kArgInt:   [arr addObject:@(a.intVal)]; break;
            case kArgFloat: [arr addObject:@(a.floatVal)]; break;
            case kArgBool:  [arr addObject:@(a.boolVal)]; break;
            default:        [arr addObject:@""]; break;
        }
    }
    NSData *d = [NSJSONSerialization dataWithJSONObject:arr options:0 error:nil];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"[]";
}

static uint64_t nowMs() {
    using namespace std::chrono;
    return static_cast<uint64_t>(duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count());
}

struct ManifestItem {
    std::string resource;
    std::string path;
    uint64_t size = 0;
    std::string hash;
};

struct AssemblingFile {
    ManifestItem meta;
    std::vector<std::vector<uint8_t>> chunks;
    std::vector<bool> present;
    int32_t totalChunks = 0;
    uint64_t receivedBytes = 0;
};

struct OmpSessionState {
    std::mutex mutex;
    int sock = -1;
    sockaddr_in remoteAddr{};
    std::atomic<bool> running{false};
    std::thread recvThread;
    std::thread updateThread;

    int32_t playerId = 0;
    uint32_t clientVersion = kClientVersion;
    bool versionAdapted = false;
    std::string remoteHost;
    uint16_t cefPort = 0;
    int state = 0; // 0 idle, 1 sending join, 2 awaiting join response, 3 connected
    int joinAttempts = 0;
    uint64_t nextJoinAtMs = 0;
    uint32_t udpSentCount = 0;
    uint32_t udpRecvCount = 0;
    uint16_t lastFromPort = 0;
    int lastSendErrno = 0;
    int lastRecvErrno = 0;
    int finalizeAttempts = 0;

    std::vector<uint8_t> cookie;
    uint8_t clientPk[32] = {0};
    uint8_t clientSk[32] = {0};
    uint8_t rxKey[32] = {0};
    uint8_t txKey[32] = {0};
    bool hasSessionKeys = false;
    std::unique_ptr<Kcp> kcp;

    // Resource manager state
    std::string cacheDir;
    std::vector<uint8_t> masterKey;
    std::unordered_map<std::string, ManifestItem> manifest;
    std::unordered_map<std::string, ManifestItem> expectedFiles;
    std::unordered_map<std::string, AssemblingFile> assembling;
    std::unordered_set<std::string> completed;
    bool downloadStarted = false;

    // VFS (separate lock so WKURLSchemeHandler never contends with network I/O)
    std::mutex vfsMutex;
    std::unordered_map<std::string, std::unordered_map<std::string, std::vector<uint8_t>>> vfs;

    // OmpApp state
    bool resourcesReady = false;
    uint16_t localPort = 0;
    std::unordered_set<int32_t> activeBrowsers;
    std::vector<OmpPkt> pendingCreates;
    std::unordered_map<int32_t, int32_t> pendingLayers;
    std::vector<OmpPkt> pendingEmits;
};

static int createBoundNonBlockingUdpSocket(int *outErrno, uint16_t preferredPort = 0, uint16_t *outBoundPort = nullptr) {
    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0) {
        if (outErrno) *outErrno = errno;
        return -1;
    }
    int reuse = 1;
    setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
#if defined(SO_REUSEPORT)
    setsockopt(sock, SOL_SOCKET, SO_REUSEPORT, &reuse, sizeof(reuse));
#endif
    int rcvBuf = 512 * 1024;
    setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf));
    int flags = fcntl(sock, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(sock, F_SETFL, flags | O_NONBLOCK);
    }

    // Bind explicitly to preferredPort (or ephemeral local port 0) BEFORE starting recvThread.
    sockaddr_in localAddr{};
    localAddr.sin_family = AF_INET;
    localAddr.sin_addr.s_addr = htonl(INADDR_ANY);
    localAddr.sin_port = htons(preferredPort);
#if defined(__APPLE__)
    localAddr.sin_len = sizeof(sockaddr_in);
#endif
    if (bind(sock, reinterpret_cast<const sockaddr *>(&localAddr), sizeof(localAddr)) != 0) {
        if (preferredPort != 0) {
            localAddr.sin_port = htons(0);
            if (bind(sock, reinterpret_cast<const sockaddr *>(&localAddr), sizeof(localAddr)) != 0) {
                if (outErrno) *outErrno = errno;
                close(sock);
                return -1;
            }
        } else {
            if (outErrno) *outErrno = errno;
            close(sock);
            return -1;
        }
    }
    if (outBoundPort) {
        sockaddr_in bound{};
        socklen_t blen = sizeof(bound);
        if (getsockname(sock, reinterpret_cast<sockaddr *>(&bound), &blen) == 0) {
            *outBoundPort = ntohs(bound.sin_port);
        }
    }
    return sock;
}

} // namespace

@interface OmpCefClient () {
    OmpSessionState _s;
}
@end

@implementation OmpCefClient

+ (instancetype)shared {
    static OmpCefClient *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [OmpCefClient new];
        [[NSNotificationCenter defaultCenter] addObserver:instance
                                                 selector:@selector(handleAppDidBecomeActive)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
    });
    return instance;
}

- (void)rebindSocketOnResumeLocked {
    if (!_s.running) return;
    int oldSock = _s.sock;
    uint16_t boundPort = 0;
    int berr = 0;
    // Close defunct iOS backgrounded UDP socket first so we can re-bind the exact same
    // localPort that Cef.dll already mapped to our authenticated KCP session.
    if (oldSock >= 0) {
        _s.sock = -1;
        close(oldSock);
    }
    int fresh = createBoundNonBlockingUdpSocket(&berr, _s.localPort, &boundPort);
    if (fresh >= 0) {
        _s.sock = fresh;
        if (boundPort != 0) _s.localPort = boundPort;
    }
    _s.lastSendErrno = 0;
    _s.lastRecvErrno = 0;
}

- (void)handleAppDidBecomeActive {
    std::lock_guard<std::mutex> lock(_s.mutex);
    if (!_s.running) return;
    // iOS marks UDP sockets SO_DEFUNCT when suspended in background; re-bind the same
    // local port so server-to-client KCP packets (including /reload) keep arriving.
    [self rebindSocketOnResumeLocked];
    if (_s.state == 3 && _s.kcp) {
        _s.kcp->flush();
    }
}

- (void)emitStatus:(NSString *)msg {
    void (^cb)(NSString *) = self.onStatusMessage;
    if (cb && msg.length > 0) cb(msg);
}

- (void)sendRawLocked:(const uint8_t *)data len:(size_t)len {
    if (_s.sock < 0 || !data || len == 0) return;
    ssize_t rc = sendto(_s.sock, data, len, 0,
                        reinterpret_cast<const sockaddr *>(&_s.remoteAddr),
                        sizeof(_s.remoteAddr));
    if (rc > 0) {
        _s.udpSentCount++;
    } else {
        _s.lastSendErrno = errno;
    }
}

- (void)sendKcpLocked:(const std::vector<uint8_t>&)plain {
    if (!_s.running || _s.state != 3 || !_s.kcp || !_s.hasSessionKeys) return;
    uint8_t nonce[24];
    randomBytes(nonce, sizeof(nonce));
    auto enc = secretboxEncrypt(plain.data(), plain.size(), nonce, _s.txKey);
    std::vector<uint8_t> boxed(24 + enc.size());
    std::memcpy(boxed.data(), nonce, 24);
    std::memcpy(boxed.data() + 24, enc.data(), enc.size());
    _s.kcp->send(boxed.data(), boxed.size());
    _s.kcp->flush();
}

- (void)startWithHost:(NSString *)host gamePort:(uint16_t)gamePort playerId:(int32_t)playerId {
    [self stop];
    if (!host.length) return;

    const uint16_t cefPort = static_cast<uint16_t>(gamePort + kCefPortOffset);

    struct addrinfo hints{};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    struct addrinfo *res = nullptr;
    char portStr[16];
    std::snprintf(portStr, sizeof(portStr), "%u", cefPort);
    if (getaddrinfo(host.UTF8String, portStr, &hints, &res) != 0 || !res) {
        [self emitStatus:[NSString stringWithFormat:@"Aurora CEF: could not resolve %@:%u", host, cefPort]];
        return;
    }

    sockaddr_in remote{};
    std::memcpy(&remote, res->ai_addr, sizeof(sockaddr_in));
    freeaddrinfo(res);
#if defined(__APPLE__)
    remote.sin_len = sizeof(sockaddr_in);
#endif

    int berr = 0;
    uint16_t boundPort = 0;
    int sock = createBoundNonBlockingUdpSocket(&berr, 0, &boundPort);
    if (sock < 0) {
        [self emitStatus:[NSString stringWithFormat:@"Aurora CEF: UDP socket failed (errno=%d).", berr]];
        return;
    }

    NSURL *appSup = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    NSString *sub = [NSString stringWithFormat:@"ZonaApple/cef_omp/%@_%u", host, gamePort];
    NSURL *cacheURL = [appSup URLByAppendingPathComponent:sub isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:cacheURL withIntermediateDirectories:YES attributes:nil error:nil];

    {
        std::lock_guard<std::mutex> lock(_s.mutex);
        _s.sock = sock;
        _s.localPort = boundPort;
        _s.remoteAddr = remote;
        _s.remoteHost = host.UTF8String ?: "";
        _s.cefPort = cefPort;
        _s.playerId = playerId;
        _s.clientVersion = kClientVersion;
        _s.versionAdapted = false;
        _s.state = 1;
        _s.joinAttempts = 0;
        _s.finalizeAttempts = 0;
        _s.nextJoinAtMs = nowMs() + kJoinInitialDelayMs;
        _s.udpSentCount = 0;
        _s.udpRecvCount = 0;
        _s.lastFromPort = 0;
        _s.lastSendErrno = 0;
        _s.lastRecvErrno = 0;
        _s.hasSessionKeys = false;
        _s.kcp.reset();
        _s.cacheDir = cacheURL.path.UTF8String ?: "";
        _s.masterKey.clear();
        _s.manifest.clear();
        _s.expectedFiles.clear();
        _s.assembling.clear();
        _s.completed.clear();
        _s.downloadStarted = false;
        _s.resourcesReady = false;
        _s.activeBrowsers.clear();
        _s.pendingCreates.clear();
        _s.pendingLayers.clear();
        _s.pendingEmits.clear();
        _s.running = true;
    }

    // Wire RealLifeCefOverlay JS events -> OmpCefClient KCP channel
    __weak OmpCefClient *weakSelf = self;
    [[RealLifeCefOverlay shared] setVfsProvider:^NSData *(NSString *resource, NSString *internalPath) {
        return [weakSelf vfsDataForResource:resource internalPath:internalPath];
    }];
    [[RealLifeCefOverlay shared] setEventHandler:^(NSInteger browserId, NSString *eventName, NSArray *args) {
        [weakSelf sendClientEventForBrowser:browserId eventName:eventName args:args];
    }];

    _s.recvThread = std::thread([self]() { [self recvLoop]; });
    _s.updateThread = std::thread([self]() { [self updateLoop]; });
}

- (void)stop {
    int sockToClose = -1;
    {
        std::lock_guard<std::mutex> lock(_s.mutex);
        _s.running = false;
        sockToClose = _s.sock;
        _s.sock = -1;
        _s.kcp.reset();
        _s.state = 0;
        _s.activeBrowsers.clear();
        _s.pendingCreates.clear();
        _s.pendingLayers.clear();
        _s.pendingEmits.clear();
        _s.resourcesReady = false;
    }
    if (sockToClose >= 0) close(sockToClose);
    if (_s.recvThread.joinable()) _s.recvThread.join();
    if (_s.updateThread.joinable()) _s.updateThread.join();
    [[RealLifeCefOverlay shared] destroyAllBrowsers];
}

- (void)sendClientEventForBrowser:(NSInteger)browserId eventName:(NSString *)eventName args:(NSArray *)args {
    if (!eventName.length) return;
    std::vector<OmpArg> wireArgs;
    for (id v in (args ?: @[])) {
        if (!v || v == [NSNull null]) {
            wireArgs.push_back(OmpArg::makeStr(""));
        } else if ([v isKindOfClass:NSNumber.class]) {
            // Distinguish CFBoolean from numeric NSNumber!
            if (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID()) {
                wireArgs.push_back(OmpArg::makeBool([(NSNumber *)v boolValue]));
            } else {
                double d = [(NSNumber *)v doubleValue];
                if (std::floor(d) == d && std::fabs(d) < 2000000000.0) {
                    wireArgs.push_back(OmpArg::makeInt(static_cast<int32_t>(d)));
                } else {
                    wireArgs.push_back(OmpArg::makeFloat(static_cast<float>(d)));
                }
            }
        } else if ([v isKindOfClass:NSString.class]) {
            const char *utf8 = [(NSString *)v UTF8String];
            wireArgs.push_back(OmpArg::makeStr(utf8 ? utf8 : ""));
        } else {
            NSData *jd = [NSJSONSerialization dataWithJSONObject:v options:0 error:nil];
            if (jd) {
                wireArgs.push_back(OmpArg::makeStr(std::string(static_cast<const char *>(jd.bytes), jd.length)));
            } else {
                wireArgs.push_back(OmpArg::makeStr(""));
            }
        }
    }
    auto plain = encodeClientEmitEvent(static_cast<int32_t>(browserId),
                                       eventName.UTF8String ?: "",
                                       wireArgs);
    std::lock_guard<std::mutex> lock(_s.mutex);
    [self sendKcpLocked:plain];
}

- (nullable NSData *)vfsDataForResource:(NSString *)resource internalPath:(NSString *)internalPath {
    if (!resource.length || !internalPath.length) return nil;
    std::string res = resource.UTF8String ?: "";
    std::string path = internalPath.UTF8String ?: "";
    while (!path.empty() && path.front() == '/') path.erase(path.begin());

    std::lock_guard<std::mutex> lock(_s.vfsMutex);
    auto rit = _s.vfs.find(res);
    if (rit == _s.vfs.end()) {
        for (auto& kv : _s.vfs) {
            if (equalsIgnoreCase(kv.first, res)) { rit = _s.vfs.find(kv.first); break; }
        }
    }
    if (rit == _s.vfs.end()) return nil;
    auto fit = rit->second.find(path);
    if (fit == rit->second.end()) {
        for (auto& kv : rit->second) {
            if (equalsIgnoreCase(kv.first, path)) { fit = rit->second.find(kv.first); break; }
        }
    }
    if (fit == rit->second.end()) return nil;
    return [NSData dataWithBytes:fit->second.data() length:fit->second.size()];
}

- (void)rotateSocketLocked {
    int err = 0;
    uint16_t boundPort = 0;
    int newSock = createBoundNonBlockingUdpSocket(&err, 0, &boundPort);
    if (newSock < 0) {
        _s.lastSendErrno = err;
        return;
    }
    int oldSock = _s.sock;
    _s.sock = newSock;
    if (boundPort != 0) _s.localPort = boundPort;
    if (oldSock >= 0) close(oldSock);
}

- (void)updateLoop {
    while (true) {
        @autoreleasepool {
            std::lock_guard<std::mutex> lock(_s.mutex);
            if (!_s.running) return;
            uint64_t now = nowMs();
            if (_s.state == 1) {
                if (now >= _s.nextJoinAtMs) {
                    _s.joinAttempts++;
                    if (_s.joinAttempts > kMaxJoinAttempts) {
                        _s.running = false;
                        // Standard SA-MP 0.3.7 servers do not run Aurora CEF on gamePort+2;
                        // only report an error if we received a reply or hit a socket error.
                        if (true) { // always report: a silent stall hides why the server kicks us
                            NSString *diag = [NSString stringWithFormat:
                                @"Aurora CEF: handshake stalled with %s:%u (pid=%d, state=%d, tx=%u, rx=%u, fromPort=%u, err=%d/%d).",
                                _s.remoteHost.c_str(), _s.cefPort, _s.playerId, _s.state,
                                _s.udpSentCount, _s.udpRecvCount, _s.lastFromPort, _s.lastSendErrno, _s.lastRecvErrno];
                            [self emitStatus:diag];
                        }
                        return;
                    }
                    // Critical Cef.dll behavior: once RequestJoin #1 registers (IP, port) -> state=1,
                    // Cef.dll silently drops all further RequestJoin packets from that SAME port!
                    // Rotating to a fresh ephemeral local port forces Cef.dll to reset the endpoint
                    // and send a fresh HandshakeChallenge.
                    if (_s.joinAttempts >= 2) {
                        [self rotateSocketLocked];
                    }
                    auto req = encodeRequestJoin(_s.playerId, _s.clientVersion);
                    [self sendRawLocked:req.data() len:req.size()];
                    _s.nextJoinAtMs = now + kJoinRetryMs;
                }
            } else if (_s.state == 2) {
                if (now >= _s.nextJoinAtMs) {
                    _s.finalizeAttempts++;
                    if (_s.finalizeAttempts <= 3 && _s.hasSessionKeys && !_s.cookie.empty()) {
                        auto fin = encodeHandshakeFinalize(_s.cookie, _s.clientPk);
                        [self sendRawLocked:fin.data() len:fin.size()];
                        _s.nextJoinAtMs = now + kJoinRetryMs;
                    } else {
                        // Fall back to a fresh RequestJoin on a new ephemeral port
                        _s.state = 1;
                        _s.finalizeAttempts = 0;
                        _s.hasSessionKeys = false;
                        _s.nextJoinAtMs = now;
                    }
                }
            } else if (_s.state == 3 && _s.kcp) {
                _s.kcp->update(static_cast<uint32_t>(now));
                [self drainKcpLocked];
            }
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
}

- (void)recvLoop {
    std::vector<uint8_t> buf(65535);
    while (true) {
        int sock = -1;
        {
            std::lock_guard<std::mutex> lock(_s.mutex);
            if (!_s.running || _s.sock < 0) return;
            sock = _s.sock;
        }
        struct pollfd pfd{};
        pfd.fd = sock;
        pfd.events = POLLIN;
        int prc = poll(&pfd, 1, 25);
        if (prc <= 0) continue;
        if (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) {
            continue;
        }

        // Drain all queued UDP datagrams non-blockingly on this socket
        while (true) {
            sockaddr_in from{};
            socklen_t fromLen = sizeof(from);
            ssize_t n = recvfrom(sock, buf.data(), buf.size(), 0,
                                 reinterpret_cast<sockaddr *>(&from), &fromLen);
            if (n <= 0) {
                int rerr = errno;
                if (rerr != EAGAIN && rerr != EWOULDBLOCK && rerr != EINTR && rerr != EBADF) {
                    std::lock_guard<std::mutex> lock(_s.mutex);
                    _s.lastRecvErrno = rerr;
                }
                break;
            }
            if (from.sin_family != AF_INET) continue;

            @autoreleasepool {
                std::lock_guard<std::mutex> lock(_s.mutex);
                if (!_s.running) return;
                _s.udpRecvCount++;
                _s.lastFromPort = ntohs(from.sin_port);
                [self handleUdpLocked:buf.data() len:static_cast<size_t>(n)];
            }
        }
    }
}

- (void)handleUdpLocked:(const uint8_t *)data len:(size_t)len {
    if (_s.state == 3 && _s.kcp) {
        _s.kcp->input(data, len);
        [self drainKcpLocked];
        return;
    }

    OmpPkt p;
    if (!decodePacket(data, len, p)) return;

    if (p.type == kTypeHandshakeChallenge && (_s.state == 1 || _s.state == 2)) {
        if (p.publicKey.size() != kMaxPublicKeyBytes) {
            _s.running = false;
            [self emitStatus:@"Aurora CEF: invalid server public key size."];
            return;
        }
        _s.state = 2;
        _s.finalizeAttempts = 0;
        _s.nextJoinAtMs = nowMs() + kJoinRetryMs;
        _s.cookie = p.cookie;
        generateKeypair(_s.clientPk, _s.clientSk);
        if (!kxClientSessionKeys(_s.rxKey, _s.txKey, _s.clientPk, _s.clientSk, p.publicKey.data())) {
            std::memset(_s.clientSk, 0, sizeof(_s.clientSk));
            _s.running = false;
            [self emitStatus:@"Aurora CEF: X25519 key exchange failed."];
            return;
        }
        std::memset(_s.clientSk, 0, sizeof(_s.clientSk));
        _s.hasSessionKeys = true;
        auto fin = encodeHandshakeFinalize(_s.cookie, _s.clientPk);
        [self sendRawLocked:fin.data() len:fin.size()];
    } else if (p.type == kTypeJoinResponse && (_s.state == 2 || _s.state == 1)) {
        if (!p.accepted) {
            if (p.serverVersion != 0 && p.serverVersion != _s.clientVersion && !_s.versionAdapted) {
                _s.clientVersion = p.serverVersion;
                _s.versionAdapted = true;
                _s.state = 1;
                _s.hasSessionKeys = false;
                _s.nextJoinAtMs = nowMs();
                return;
            }
            _s.running = false;
            NSString *reason = [NSString stringWithUTF8String:p.message.c_str()] ?: @"";
            [self emitStatus:[NSString stringWithFormat:@"Aurora CEF rejected: %@ (reason %u)", reason, p.rejectReason]];
            return;
        }
        if (!_s.hasSessionKeys) {
            _s.running = false;
            return;
        }
        _s.kcp = std::make_unique<Kcp>(p.kcpConvId, [self](const uint8_t *d, size_t l) {
            [self sendRawLocked:d len:l];
        });
        _s.kcp->setNodelay(true, 10, 2, false);
        _s.kcp->setWindowSize(128, 128);
        _s.state = 3;
        [self parseManifestLocked:p.manifestJson];
        [self emitStatus:[NSString stringWithFormat:@"Aurora CEF connected (%zu UI resource(s)).", _s.manifest.size()]];
    }
}

- (void)drainKcpLocked {
    if (!_s.kcp) return;
    std::vector<uint8_t> msg;
    while (_s.kcp->recv(msg)) {
        if (msg.size() < 24 + 16) continue;
        std::vector<uint8_t> plain;
        if (!secretboxDecrypt(plain, msg.data() + 24, msg.size() - 24, msg.data(), _s.rxKey)) {
            continue;
        }
        OmpPkt p;
        if (!decodePacket(plain.data(), plain.size(), p)) continue;
        switch (p.type) {
            case kTypeServerConfig:
                [self handleServerConfigLocked:p];
                break;
            case kTypeFileData:
                [self handleFileDataLocked:p];
                break;
            case kTypeEmitEvent:
            case kTypeEmitBrowserEvent:
                [self handleEmitLocked:p];
                break;
            default:
                break;
        }
    }
}

- (void)parseManifestLocked:(const std::string&)manifestJson {
    _s.manifest.clear();
    _s.expectedFiles.clear();
    _s.assembling.clear();
    _s.completed.clear();
    if (manifestJson.empty()) return;

    NSData *d = [NSData dataWithBytes:manifestJson.data() length:manifestJson.size()];
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![obj isKindOfClass:NSDictionary.class]) return;
    NSDictionary *dict = (NSDictionary *)obj;
    for (id key in dict) {
        if (![key isKindOfClass:NSString.class]) continue;
        id arrObj = dict[key];
        if (![arrObj isKindOfClass:NSArray.class]) continue;
        std::string res = [(NSString *)key UTF8String] ?: "";
        for (id item in (NSArray *)arrObj) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *entry = (NSDictionary *)item;
            NSString *path = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : nil;
            NSString *hash = [entry[@"hash"] isKindOfClass:NSString.class] ? entry[@"hash"] : nil;
            uint64_t size = [entry[@"size"] respondsToSelector:@selector(unsignedLongLongValue)]
                                ? [entry[@"size"] unsignedLongLongValue] : 0;
            if (!path.length || !hash.length || size == 0 || [path containsString:@".."]) continue;
            ManifestItem mi;
            mi.resource = res;
            mi.path = path.UTF8String ?: "";
            mi.size = size;
            mi.hash = hash.UTF8String ?: "";
            _s.manifest[mi.resource + "/" + mi.path] = std::move(mi);
        }
    }
}

- (BOOL)loadPakIntoVfsLocked:(const std::string&)resource pakBytes:(const uint8_t *)bytes len:(size_t)len {
    if (_s.masterKey.empty()) return NO;
    std::unordered_map<std::string, std::vector<uint8_t>> rawEntries;
    if (!unpackZipCentralDirectory(bytes, len, rawEntries)) return NO;

    std::unordered_map<std::string, std::vector<uint8_t>> decoded;
    for (const auto& kv : rawEntries) {
        std::vector<uint8_t> plain;
        if (decodeResourceEntry(kv.second, _s.masterKey, plain)) {
            decoded[kv.first] = std::move(plain);
        }
    }
    if (decoded.empty()) return NO;
    {
        std::lock_guard<std::mutex> vlock(_s.vfsMutex);
        _s.vfs[resource] = std::move(decoded);
    }
    return YES;
}

- (void)handleServerConfigLocked:(const OmpPkt&)p {
    _s.masterKey = p.masterResourceKey;
    _s.expectedFiles.clear();

    std::vector<std::pair<std::string, std::string>> toRequest;
    for (const auto& kv : _s.manifest) {
        const auto& mi = kv.second;
        std::string fullPath = _s.cacheDir + "/" + mi.path;
        bool ok = false;
        NSData *cached = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:fullPath.c_str()]];
        if (cached.length == mi.size) {
            std::string localHash = sha256Hex(static_cast<const uint8_t *>(cached.bytes), cached.length);
            if (equalsIgnoreCase(localHash, mi.hash) &&
                [self loadPakIntoVfsLocked:mi.resource
                                  pakBytes:static_cast<const uint8_t *>(cached.bytes)
                                       len:cached.length]) {
                ok = true;
                _s.completed.insert(kv.first);
            }
        }
        if (!ok) {
            _s.expectedFiles[kv.first] = mi;
            toRequest.emplace_back(mi.resource, mi.path);
        }
    }

    if (toRequest.empty()) {
        [self finishResourcesAndFlushLocked];
    } else {
        _s.downloadStarted = true;
        [self sendKcpLocked:encodeClientEmitEvent(0, "DownloadStart", {})];
        [self sendKcpLocked:encodeRequestFiles(toRequest)];
        [self emitStatus:[NSString stringWithFormat:@"Aurora CEF: downloading %zu UI pack(s)...", toRequest.size()]];
    }
}

- (void)handleFileDataLocked:(const OmpPkt&)p {
    std::string key = p.resourceName + "/" + p.relativePath;
    auto expIt = _s.expectedFiles.find(key);
    if (expIt == _s.expectedFiles.end()) return;
    const ManifestItem& expected = expIt->second;
    if (p.totalChunks <= 0 || p.chunkIndex < 0 || p.chunkIndex >= p.totalChunks || p.data.empty()) return;

    auto& af = _s.assembling[key];
    if (af.totalChunks == 0) {
        af.meta = expected;
        af.totalChunks = p.totalChunks;
        af.chunks.resize(static_cast<size_t>(p.totalChunks));
        af.present.assign(static_cast<size_t>(p.totalChunks), false);
    }
    if (af.totalChunks != p.totalChunks) return;

    if (!af.present[static_cast<size_t>(p.chunkIndex)]) {
        if (p.data.size() > expected.size - af.receivedBytes) {
            _s.assembling.erase(key);
            return;
        }
        af.chunks[static_cast<size_t>(p.chunkIndex)] = p.data;
        af.present[static_cast<size_t>(p.chunkIndex)] = true;
        af.receivedBytes += p.data.size();
    }

    for (bool ok : af.present) {
        if (!ok) return;
    }

    std::vector<uint8_t> complete;
    complete.reserve(static_cast<size_t>(expected.size));
    for (const auto& c : af.chunks) {
        complete.insert(complete.end(), c.begin(), c.end());
    }
    _s.assembling.erase(key);

    if (complete.size() != expected.size ||
        !equalsIgnoreCase(sha256Hex(complete.data(), complete.size()), expected.hash)) {
        return;
    }

    NSString *dest = [NSString stringWithUTF8String:(_s.cacheDir + "/" + expected.path).c_str()];
    [[NSFileManager defaultManager] createDirectoryAtPath:dest.stringByDeletingLastPathComponent
                              withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSData dataWithBytesNoCopy:complete.data() length:complete.size() freeWhenDone:NO] writeToFile:dest atomically:YES];

    [self loadPakIntoVfsLocked:p.resourceName pakBytes:complete.data() len:complete.size()];
    _s.completed.insert(key);
    _s.expectedFiles.erase(key);

    if (_s.completed.size() >= _s.manifest.size()) {
        [self finishResourcesAndFlushLocked];
    }
}

- (void)finishResourcesAndFlushLocked {
    if (_s.downloadStarted) {
        [self sendKcpLocked:encodeClientEmitEvent(0, "DownloadFinish", {})];
        _s.downloadStarted = false;
    }
    [self sendKcpLocked:encodeDownloadComplete()];
    _s.resourcesReady = true;

    auto creates = std::move(_s.pendingCreates);
    auto layers = std::move(_s.pendingLayers);
    auto emits = std::move(_s.pendingEmits);
    _s.pendingCreates.clear();
    _s.pendingLayers.clear();
    _s.pendingEmits.clear();

    [self emitStatus:@"Aurora CEF ready."];

    for (const auto& c : creates) {
        [self executeServerCommandLocked:c];
        int32_t bid = (!c.args.empty() && c.args[0].type == kArgInt) ? c.args[0].intVal : c.browserId;
        auto lit = layers.find(bid);
        if (lit != layers.end()) {
            [[RealLifeCefOverlay shared] setBrowserLayer:bid layer:lit->second];
        }
    }
    for (const auto& e : emits) {
        [self executeServerCommandLocked:e];
    }
}

- (void)handleEmitLocked:(const OmpPkt&)p {
    if (!_s.resourcesReady && isServerCommand(p.eventName)) {
        int32_t cmdBid = (!p.args.empty() && p.args[0].type == kArgInt) ? p.args[0].intVal : p.browserId;
        if (p.eventName == "CreateBrowser") {
            _s.pendingCreates.push_back(p);
            return;
        }
        if (p.eventName == "SetBrowserLayer" && p.args.size() >= 2 && p.args[1].type == kArgInt) {
            _s.pendingLayers[cmdBid] = p.args[1].intVal;
            return;
        }
        if (p.eventName == "DestroyBrowser") {
            _s.pendingCreates.erase(
                std::remove_if(_s.pendingCreates.begin(), _s.pendingCreates.end(), [cmdBid](const OmpPkt& c) {
                    int32_t id = (!c.args.empty() && c.args[0].type == kArgInt) ? c.args[0].intVal : c.browserId;
                    return id == cmdBid;
                }),
                _s.pendingCreates.end());
            _s.pendingLayers.erase(cmdBid);
            return;
        }
        _s.pendingEmits.push_back(p);
        return;
    }
    [self executeServerCommandLocked:p];
}

- (void)sendBrowserCreateResultLocked:(int32_t)browserId success:(bool)ok code:(int32_t)code reason:(const char *)reason {
    std::vector<OmpArg> reply = {
        OmpArg::makeBool(ok),
        OmpArg::makeInt(code),
        OmpArg::makeStr(reason ? reason : "")
    };
    [self sendKcpLocked:encodeClientEmitEvent(browserId, "BrowserCreateResult", reply)];
}

- (void)executeServerCommandLocked:(const OmpPkt&)rawPkt {
    OmpPkt p = rawPkt;
    if (isServerCommand(p.eventName) && !p.args.empty() && p.args[0].type == kArgInt) {
        p.browserId = p.args[0].intVal;
        p.args.erase(p.args.begin());
    }
    const int32_t bid = p.browserId;
    const std::string& name = p.eventName;

    auto argStr = [&](size_t i) -> std::string {
        return (i < p.args.size() && p.args[i].type == kArgString) ? p.args[i].strVal : "";
    };
    auto argBool = [&](size_t i, bool def) -> bool {
        return (i < p.args.size() && p.args[i].type == kArgBool) ? p.args[i].boolVal : def;
    };
    auto argInt = [&](size_t i, int32_t def) -> int32_t {
        return (i < p.args.size() && p.args[i].type == kArgInt) ? p.args[i].intVal : def;
    };

    if (name == "CreateBrowser") {
        std::string url = argStr(0);
        bool focused = argBool(1, false);
        if (_s.activeBrowsers.count(bid)) {
            [self sendBrowserCreateResultLocked:bid success:false code:2 reason:"ID already in use"];
            return;
        }
        _s.activeBrowsers.insert(bid);
        NSString *nsUrl = [NSString stringWithUTF8String:url.c_str()] ?: @"";
        [[RealLifeCefOverlay shared] createBrowser:bid url:nsUrl focused:focused hidden:NO inWindow:nil];
        [self sendBrowserCreateResultLocked:bid success:true code:0 reason:"Successfully created"];
    } else if (name == "CreateWorldBrowser" || name == "CreateWorld2DBrowser") {
        [self sendBrowserCreateResultLocked:bid success:false code:1 reason:"World browsers are not supported on iOS"];
    } else if (name == "DestroyBrowser") {
        _s.activeBrowsers.erase(bid);
        [[RealLifeCefOverlay shared] destroyBrowser:bid];
    } else if (name == "SetBrowserVisible") {
        bool visible = argBool(0, true);
        [[RealLifeCefOverlay shared] setBrowserHidden:bid hidden:!visible];
    } else if (name == "SetBrowserLayer") {
        [[RealLifeCefOverlay shared] setBrowserLayer:bid layer:argInt(0, 0)];
    } else if (name == "FocusBrowser") {
        [[RealLifeCefOverlay shared] setBrowserFocused:bid focused:argBool(0, false)];
    } else if (name == "LoadUrl") {
        NSString *nsUrl = [NSString stringWithUTF8String:argStr(0).c_str()] ?: @"";
        [[RealLifeCefOverlay shared] loadUrl:bid url:nsUrl];
    } else if (name == "ReloadBrowser") {
        [[RealLifeCefOverlay shared] reloadBrowser:bid];
    } else if (name == "ToggleHudComponent") {
        // Ignore DISPLAY_HUD off on iOS (matches Android OmpApp.java):
        // opcode 0x0826 0 hides GTA:SA Mobile's touch joystick & buttons.
        int32_t comp = argInt(0, 0);
        bool show = argBool(1, true);
        if (comp == 8) {
            dispatch_async(dispatch_get_main_queue(), ^{
                zonaapple::GTAIOSMappedEngine::shared().setDisplayRadar(show);
            });
        }
    } else if (!isServerCommand(name)) {
        // User JS event (window.cef.on(name, ...))
        NSString *nsEvent = [NSString stringWithUTF8String:name.c_str()] ?: @"";
        NSString *nsArgs = argsToJsonString(p.args);
        [[RealLifeCefOverlay shared] emitToBrowser:bid eventName:nsEvent argsJson:nsArgs];
    }
}

@end

extern "C" void RLStartOmpCef(const char *host, uint16_t gamePort, int32_t playerId) {
    @autoreleasepool {
        NSString *nsHost = host ? [NSString stringWithUTF8String:host] : @"";
        if (nsHost.length > 0) {
            [[OmpCefClient shared] startWithHost:nsHost gamePort:gamePort playerId:playerId];
        }
    }
}

extern "C" void RLStopOmpCef(void) {
    @autoreleasepool {
        [[OmpCefClient shared] stop];
    }
}
