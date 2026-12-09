#import "OutfitSystemIOS.h"
#import "GTAIOSMappedEngine.h"
#import "ZonaApplePathRedirect.h"
#import <Foundation/Foundation.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <list>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>
#include <unistd.h>

namespace zonaapple {
namespace {

constexpr size_t kMaxCachedClumps   = 128;
constexpr size_t kMaxCachedTextures = 256;

constexpr uint32_t kRwChunkClump        = 0x00000010u;
constexpr uint32_t kRwChunkMaterial     = 0x00000007u;
constexpr uint32_t kRwChunkTexture      = 0x00000006u;
constexpr uint32_t kRwChunkString       = 0x00000002u;
constexpr uint32_t kRwVersionGTASA      = 0x1803FFFFu;
constexpr uint32_t kRpGeomModulateColor = 0x00000040u;

constexpr int kRwStreamMemory           = 3;
constexpr int kRwStreamRead             = 1;
constexpr int kRwRasterTypeTexture      = 4;

// RenderWare render state IDs (verified in GTA SA iOS 2.2.21 DefinedState)
constexpr uint32_t  kRwStateSrcBlend          = 10;
constexpr uint32_t  kRwStateDestBlend         = 11;
constexpr uint32_t  kRwStateVertexAlphaEnable = 12;
constexpr uint32_t  kRwStateCullMode          = 20;
constexpr uintptr_t kRwBlendSrcAlpha          = 5;
constexpr uintptr_t kRwBlendInvSrcAlpha       = 6;
constexpr uintptr_t kRwCullNone               = 1;
constexpr uintptr_t kRwCullBack               = 2;

// Verified ARM64 RenderWare 3.6 offsets (shared across Android ARM64 & iOS 2.2.21)
constexpr size_t kPedRwClumpOffset      = 0x20;
constexpr size_t kObjParentOffset       = 0x08; // RwObjectHasFrame::object.parent (RwFrame*)
constexpr size_t kClumpAtomicListOffset = 0x10; // RwLinkList { next, prev }
constexpr size_t kAtomicGeometryOffset  = 0x30; // RpGeometry*
constexpr size_t kAtomicInClumpLinkOff  = 0x60; // RwLLLink
constexpr size_t kAtomicRenderCBOffset  = 0x70; // RpAtomicCallBackRender
constexpr size_t kGeomFlagsOffset       = 0x10; // uint32_t flags
constexpr size_t kGeomMatPtrsOffset     = 0x28; // RpMaterial**
constexpr size_t kGeomMatCountOffset    = 0x30; // int32_t numMaterials
constexpr size_t kMatTextureOffset      = 0x00; // RwTexture*
constexpr size_t kMatColorOffset        = 0x08; // RwRGBA { r, g, b, a }
constexpr size_t kRwImageStrideOffset   = 0x10; // int32_t stride
constexpr size_t kRwImagePixelsOffset   = 0x18; // uint8_t* cpPixels
constexpr size_t kRwTexFilterOffset     = 0x60; // uint32_t filterAddressing (after raster+dict+lInDict+name[32]+mask[32])

struct RwRGBA { uint8_t r, g, b, a; };
struct RwMemoryIOS { uint8_t* start; uint32_t length; };
using AtomicRenderCBFn = void* (*)(void*);

inline bool isLikelyHeapPtr(const void* p) {
    const uintptr_t addr = reinterpret_cast<uintptr_t>(p);
    return addr >= 0x100000000ULL && (addr & 0x3ULL) == 0;
}

inline RwRGBA unpackRGBA(uint32_t rgba) {
    return {
        static_cast<uint8_t>((rgba >> 24) & 0xFFu),
        static_cast<uint8_t>((rgba >> 16) & 0xFFu),
        static_cast<uint8_t>((rgba >> 8)  & 0xFFu),
        static_cast<uint8_t>( rgba        & 0xFFu)
    };
}

const char* kToneNames[7] = { "", "whi", "lat", "ara", "chi", "pak", "bla" };

const uint32_t kGenericHeadToneTint[7] = {
    0xFFFFFFFFu, 0xFFF2E8FFu, 0xECC3A2FFu, 0xDCA882FFu, 0xF6D9BEFFu, 0xC48B62FFu, 0x8C5D41FFu
};

struct CatalogItem {
    uint16_t id = 0;
    std::string name;
    uint8_t colours = 1;
    uint16_t bodyId = 0;
    uint16_t legsId = 0;
    bool hidesLegs = false;
    bool hidesFeet = false;
    std::string texOverride;
    std::string modelOverride;
    std::string txdOverride;
    std::string faceName;
    uint8_t tone = 0;
};

struct GenderCatalog {
    std::unordered_map<uint16_t, CatalogItem> top;
    std::unordered_map<uint16_t, CatalogItem> undershirt;
    std::unordered_map<uint16_t, CatalogItem> legs;
    std::unordered_map<uint16_t, CatalogItem> feet;
    std::unordered_map<uint16_t, CatalogItem> glasses;
    std::unordered_map<uint16_t, CatalogItem> mask;
    std::unordered_map<uint16_t, CatalogItem> bag;
    std::unordered_map<uint16_t, CatalogItem> necklace;
    std::unordered_map<uint16_t, CatalogItem> body;
    std::unordered_map<uint16_t, CatalogItem> bodylegs;
    std::unordered_map<uint16_t, CatalogItem> hair;
    std::unordered_map<uint16_t, CatalogItem> head;
};

struct CachedClump {
    void* clump = nullptr;
    void* atomic = nullptr;
    void* origFrame = nullptr;
    bool isSkinned = false;
    std::vector<std::string> matTexNames;
    bool failed = false;
};

struct CachedTexture {
    void* tex = nullptr;
    bool failed = false;
};

bool gCatalogAttempted = false;
bool gCatalogLoaded = false;
std::string gOutfitRoot;
GenderCatalog gMaleCat;
GenderCatalog gFemaleCat;

std::list<std::string> gClumpLru;
std::unordered_map<std::string, std::pair<CachedClump, std::list<std::string>::iterator>> gClumpCache;

std::list<std::string> gTexLru;
std::unordered_map<std::string, std::pair<CachedTexture, std::list<std::string>::iterator>> gTexCache;

std::string toLowerStr(const std::string& s) {
    std::string out = s;
    for (char& c : out) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return out;
}

std::string trimStr(const std::string& s) {
    size_t a = 0;
    while (a < s.size() && std::isspace(static_cast<unsigned char>(s[a]))) ++a;
    size_t b = s.size();
    while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) --b;
    return s.substr(a, b - a);
}

bool fileExists(const std::string& path) {
    return access(path.c_str(), R_OK) == 0;
}

bool readWholeFile(const std::string& path, std::vector<uint8_t>& out) {
    FILE* f = fopen(path.c_str(), "rb");
    if (!f) {
        // Case-insensitive filename fallback for iOS APFS (e.g. mixed-case .tdb/.dff assets)
        const size_t slash = path.find_last_of('/');
        if (slash != std::string::npos && slash + 1 < path.size()) {
            NSString* dir = [NSString stringWithUTF8String:path.substr(0, slash).c_str()];
            NSString* want = [NSString stringWithUTF8String:path.substr(slash + 1).c_str()];
            if (dir.length > 0 && want.length > 0) {
                NSArray<NSString*>* items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil];
                for (NSString* item in items) {
                    if ([item caseInsensitiveCompare:want] == NSOrderedSame) {
                        NSString* resolved = [dir stringByAppendingPathComponent:item];
                        f = fopen(resolved.UTF8String, "rb");
                        break;
                    }
                }
            }
        }
    }
    if (!f) return false;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    if (sz <= 0 || sz > 32 * 1024 * 1024) { fclose(f); return false; }
    fseek(f, 0, SEEK_SET);
    out.resize(static_cast<size_t>(sz));
    size_t got = fread(out.data(), 1, static_cast<size_t>(sz), f);
    fclose(f);
    return got == static_cast<size_t>(sz);
}

std::string formatZeroPad2OrRaw(const char* prefix, uint16_t id, const char* suffix) {
    char buf[96]{};
    if (id < 100) std::snprintf(buf, sizeof(buf), "%s%02u%s", prefix, static_cast<unsigned>(id), suffix);
    else          std::snprintf(buf, sizeof(buf), "%s%u%s", prefix, static_cast<unsigned>(id), suffix);
    return std::string(buf);
}

std::string resolveHairTxdToTdbName(const std::string& txd) {
    std::string low = toLowerStr(txd);
    if (low.rfind("of_hair_boy_", 0) == 0) {
        int n = std::atoi(low.c_str() + 12);
        char buf[32]{};
        std::snprintf(buf, sizeof(buf), "of_hb%03d", n);
        return std::string(buf);
    }
    if (low.rfind("of_hair_girl_", 0) == 0) {
        int n = std::atoi(low.c_str() + 13);
        char buf[32]{};
        std::snprintf(buf, sizeof(buf), "of_hg%03d", n);
        return std::string(buf);
    }
    return low;
}

std::unordered_map<uint16_t, CatalogItem>* selectSectionMap(const std::string& section) {
    std::string low = toLowerStr(trimStr(section));
    size_t sp = low.find(' ');
    if (sp == std::string::npos) return nullptr;
    std::string gender = low.substr(0, sp);
    std::string slot   = trimStr(low.substr(sp + 1));

    GenderCatalog* gc = nullptr;
    if (gender == "male") gc = &gMaleCat;
    else if (gender == "female") gc = &gFemaleCat;
    else return nullptr;

    if (slot == "top")        return &gc->top;
    if (slot == "undershirt") return &gc->undershirt;
    if (slot == "legs")       return &gc->legs;
    if (slot == "feet")       return &gc->feet;
    if (slot == "glasses")    return &gc->glasses;
    if (slot == "mask")       return &gc->mask;
    if (slot == "bag")        return &gc->bag;
    if (slot == "necklace")   return &gc->necklace;
    if (slot == "body")       return &gc->body;
    if (slot == "bodylegs")   return &gc->bodylegs;
    if (slot == "hair")       return &gc->hair;
    if (slot == "head")       return &gc->head;
    return nullptr;
}

bool parseCatalogFile(const std::string& catPath) {
    FILE* f = fopen(catPath.c_str(), "rb");
    if (!f) return false;

    std::unordered_map<uint16_t, CatalogItem>* curMap = nullptr;
    bool curIsHairOrHead = false;
    char lineBuf[1024]{};
    size_t totalItems = 0;

    while (fgets(lineBuf, sizeof(lineBuf), f)) {
        char* p = lineBuf;
        if (static_cast<unsigned char>(p[0]) == 0xEF &&
            static_cast<unsigned char>(p[1]) == 0xBB &&
            static_cast<unsigned char>(p[2]) == 0xBF) p += 3;
        if (char* hash = std::strchr(p, '#')) *hash = '\0';
        std::string line = trimStr(p);
        if (line.empty()) continue;

        if (line.front() == '[' && line.back() == ']') {
            std::string sec = trimStr(line.substr(1, line.size() - 2));
            if (toLowerStr(sec) == "user") {
                curMap = nullptr;
                curIsHairOrHead = false;
                continue;
            }
            curMap = selectSectionMap(sec);
            std::string lowSec = toLowerStr(sec);
            curIsHairOrHead = (lowSec.find("hair") != std::string::npos ||
                               lowSec.find("head") != std::string::npos);
            continue;
        }
        if (!curMap) continue;

        std::vector<std::string> toks;
        size_t i = 0;
        while (i < line.size()) {
            while (i < line.size() && std::isspace(static_cast<unsigned char>(line[i]))) ++i;
            size_t start = i;
            while (i < line.size() && !std::isspace(static_cast<unsigned char>(line[i]))) ++i;
            if (i > start) toks.push_back(line.substr(start, i - start));
        }
        if (toks.empty()) continue;

        long idVal = std::strtol(toks[0].c_str(), nullptr, 10);
        if (idVal <= 0 || idVal > 65534) continue;

        CatalogItem item{};
        item.id = static_cast<uint16_t>(idVal);
        size_t kvStart = 1;
        if (toks.size() >= 2 && toks[1].find('=') == std::string::npos) {
            item.name = toks[1];
            kvStart = 2;
        }
        for (size_t k = kvStart; k < toks.size(); ++k) {
            size_t eq = toks[k].find('=');
            if (eq == std::string::npos) continue;
            std::string key = toLowerStr(toks[k].substr(0, eq));
            std::string val = toks[k].substr(eq + 1);
            if (key == "colours" || key == "colors") {
                int c = std::atoi(val.c_str());
                item.colours = static_cast<uint8_t>(std::max(1, std::min(26, c)));
            } else if (key == "body") {
                item.bodyId = static_cast<uint16_t>(std::max(0, std::atoi(val.c_str())));
            } else if (key == "legs") {
                item.legsId = static_cast<uint16_t>(std::max(0, std::atoi(val.c_str())));
            } else if (key == "hides") {
                std::string lowVal = toLowerStr(val);
                if (lowVal.find("legs") != std::string::npos) item.hidesLegs = true;
                if (lowVal.find("feet") != std::string::npos) item.hidesFeet = true;
            } else if (key == "tex") {
                item.texOverride = val;
            } else if (key == "model") {
                item.modelOverride = val;
            } else if (key == "txd") {
                item.txdOverride = val;
            } else if (key == "face") {
                item.faceName = val;
            } else if (key == "tone") {
                int t = std::atoi(val.c_str());
                item.tone = static_cast<uint8_t>((t >= 0 && t <= 6) ? t : 0);
            }
        }
        if (!curIsHairOrHead && item.name.empty()) continue;
        (*curMap)[item.id] = std::move(item);
        ++totalItems;
    }
    fclose(f);
    return totalItems > 0;
}

// ---------------------------------------------------------------------------
// DXT1 / DXT5 Software Decoder -> RGBA8888 -> RwTexture
// ---------------------------------------------------------------------------
inline void unpackRGB565(uint16_t c, uint8_t& r, uint8_t& g, uint8_t& b) {
    const uint8_t r5 = static_cast<uint8_t>((c >> 11) & 0x1Fu);
    const uint8_t g6 = static_cast<uint8_t>((c >> 5)  & 0x3Fu);
    const uint8_t b5 = static_cast<uint8_t>( c        & 0x1Fu);
    r = static_cast<uint8_t>((r5 << 3) | (r5 >> 2));
    g = static_cast<uint8_t>((g6 << 2) | (g6 >> 4));
    b = static_cast<uint8_t>((b5 << 3) | (b5 >> 2));
}

void decodeDXT1Block(const uint8_t* src, uint8_t* dstRgba, int dstStride, int maxW, int maxH, bool hasAlpha) {
    const uint16_t c0 = static_cast<uint16_t>(src[0] | (src[1] << 8));
    const uint16_t c1 = static_cast<uint16_t>(src[2] | (src[3] << 8));
    const uint32_t bits = static_cast<uint32_t>(src[4]) | (static_cast<uint32_t>(src[5]) << 8) |
                          (static_cast<uint32_t>(src[6]) << 16) | (static_cast<uint32_t>(src[7]) << 24);
    uint8_t pal[4][4]{};
    unpackRGB565(c0, pal[0][0], pal[0][1], pal[0][2]); pal[0][3] = 255;
    unpackRGB565(c1, pal[1][0], pal[1][1], pal[1][2]); pal[1][3] = 255;
    if (c0 > c1 || !hasAlpha) {
        pal[2][0] = static_cast<uint8_t>((2 * pal[0][0] + pal[1][0]) / 3);
        pal[2][1] = static_cast<uint8_t>((2 * pal[0][1] + pal[1][1]) / 3);
        pal[2][2] = static_cast<uint8_t>((2 * pal[0][2] + pal[1][2]) / 3);
        pal[2][3] = 255;
        pal[3][0] = static_cast<uint8_t>((pal[0][0] + 2 * pal[1][0]) / 3);
        pal[3][1] = static_cast<uint8_t>((pal[0][1] + 2 * pal[1][1]) / 3);
        pal[3][2] = static_cast<uint8_t>((pal[0][2] + 2 * pal[1][2]) / 3);
        pal[3][3] = 255;
    } else {
        pal[2][0] = static_cast<uint8_t>((pal[0][0] + pal[1][0]) / 2);
        pal[2][1] = static_cast<uint8_t>((pal[0][1] + pal[1][1]) / 2);
        pal[2][2] = static_cast<uint8_t>((pal[0][2] + pal[1][2]) / 2);
        pal[2][3] = 255;
        pal[3][0] = 0; pal[3][1] = 0; pal[3][2] = 0; pal[3][3] = 0;
    }
    for (int py = 0; py < 4 && py < maxH; ++py) {
        uint8_t* row = dstRgba + py * dstStride;
        for (int px = 0; px < 4 && px < maxW; ++px) {
            const uint32_t code = (bits >> (2 * (py * 4 + px))) & 3u;
            row[px * 4 + 0] = pal[code][0];
            row[px * 4 + 1] = pal[code][1];
            row[px * 4 + 2] = pal[code][2];
            row[px * 4 + 3] = pal[code][3];
        }
    }
}

void decodeDXT5Block(const uint8_t* src, uint8_t* dstRgba, int dstStride, int maxW, int maxH) {
    const uint8_t a0 = src[0], a1 = src[1];
    uint8_t apal[8]{};
    apal[0] = a0; apal[1] = a1;
    if (a0 > a1) {
        for (int i = 1; i <= 6; ++i) apal[i + 1] = static_cast<uint8_t>(((7 - i) * a0 + i * a1) / 7);
    } else {
        for (int i = 1; i <= 4; ++i) apal[i + 1] = static_cast<uint8_t>(((5 - i) * a0 + i * a1) / 5);
        apal[6] = 0; apal[7] = 255;
    }
    uint64_t abits = 0;
    for (int i = 0; i < 6; ++i) abits |= (static_cast<uint64_t>(src[2 + i]) << (8 * i));
    decodeDXT1Block(src + 8, dstRgba, dstStride, maxW, maxH, false);
    for (int py = 0; py < 4 && py < maxH; ++py) {
        uint8_t* row = dstRgba + py * dstStride;
        for (int px = 0; px < 4 && px < maxW; ++px) {
            const uint32_t acode = static_cast<uint32_t>((abits >> (3 * (py * 4 + px))) & 7u);
            row[px * 4 + 3] = apal[acode];
        }
    }
}

void* createRwTextureFromRGBA(const uint8_t* rgba, int width, int height, const char* texName) {
    if (!rgba || width <= 0 || height <= 0) return nullptr;
    auto& eng = GTAIOSMappedEngine::shared();
    void* img = eng.rwImageCreate(width, height, 32);
    if (!img) return nullptr;
    if (!eng.rwImageAllocatePixels(img)) {
        eng.rwImageDestroy(img);
        return nullptr;
    }
    const int32_t imgStride = *reinterpret_cast<const int32_t*>(static_cast<const uint8_t*>(img) + kRwImageStrideOffset);
    uint8_t* cpPixels = *reinterpret_cast<uint8_t* const*>(static_cast<const uint8_t*>(img) + kRwImagePixelsOffset);
    if (!cpPixels || imgStride < width * 4) {
        eng.rwImageDestroy(img);
        return nullptr;
    }
    const int rowBytes = width * 4;
    for (int y = 0; y < height; ++y) {
        std::memcpy(cpPixels + static_cast<size_t>(y) * static_cast<size_t>(imgStride),
                    rgba + static_cast<size_t>(y) * static_cast<size_t>(rowBytes),
                    static_cast<size_t>(rowBytes));
    }

    int rwW = width, rwH = height, rwD = 32, rwFlags = 0;
    eng.rwImageFindRasterFormat(img, kRwRasterTypeTexture, &rwW, &rwH, &rwD, &rwFlags);
    void* raster = eng.rwRasterCreate(rwW, rwH, rwD, rwFlags);
    if (!raster) {
        eng.rwImageDestroy(img);
        return nullptr;
    }
    eng.rwRasterSetFromImage(raster, img);
    eng.rwImageDestroy(img);

    void* tex = eng.rwTextureCreate(raster);
    if (!tex) {
        eng.rwRasterDestroy(raster);
        return nullptr;
    }
    if (texName && texName[0]) {
        eng.rwTextureSetName(tex, texName);
    }
    *reinterpret_cast<uint32_t*>(static_cast<uint8_t*>(tex) + kRwTexFilterOffset) = 0x00001102u;
    return tex;
}

bool decodeTdbToRGBA(const std::string& texName, std::vector<uint8_t>& outRgba, int& outW, int& outH) {
    std::string curName = texName;
    std::vector<uint8_t> data;
    for (int hop = 0; hop < 4; ++hop) {
        std::string path = gOutfitRoot + "tex/" + curName + ".tdb";
        if (!readWholeFile(path, data)) {
            std::string lowPath = gOutfitRoot + "tex/" + toLowerStr(curName) + ".tdb";
            if (lowPath == path || !readWholeFile(lowPath, data)) return false;
        }
        if (data.size() >= 9 && std::memcmp(data.data(), "TDBALIAS", 8) == 0) {
            std::string txt(reinterpret_cast<const char*>(data.data()), data.size());
            size_t nl = txt.find('\n');
            if (nl == std::string::npos) return false;
            curName = trimStr(txt.substr(nl + 1));
            if (curName.empty()) return false;
            continue;
        }
        break;
    }
    if (data.size() < 24) return false;

    const uint16_t glFmt  = static_cast<uint16_t>(data[2] | (data[3] << 8));
    const uint16_t width  = static_cast<uint16_t>(data[4] | (data[5] << 8));
    const uint16_t hRaw   = static_cast<uint16_t>(data[6] | (data[7] << 8));
    const uint16_t height = static_cast<uint16_t>(hRaw & 0x7FFFu);
    if (width == 0 || height == 0 || width > 2048 || height > 2048) return false;

    const bool isDxt5 = (glFmt == 0x83F3u);
    const bool isDxt1 = (glFmt == 0x83F0u || glFmt == 0x83F1u);
    if (!isDxt1 && !isDxt5) return false;

    const size_t bx = (width + 3u) / 4u;
    const size_t by = (height + 3u) / 4u;
    const size_t blockSize = isDxt5 ? 16u : 8u;
    if (data.size() < 16u + bx * by * blockSize) return false;

    std::vector<uint8_t> rgba(static_cast<size_t>(width) * static_cast<size_t>(height) * 4u);
    const uint8_t* src = data.data() + 16u;
    const int stride = static_cast<int>(width) * 4;
    for (size_t y = 0; y < by; ++y) {
        for (size_t x = 0; x < bx; ++x) {
            const int maxW = std::min(4, static_cast<int>(width)  - static_cast<int>(x * 4));
            const int maxH = std::min(4, static_cast<int>(height) - static_cast<int>(y * 4));
            uint8_t* dst = rgba.data() + (y * 4) * static_cast<size_t>(stride) + (x * 4) * 4u;
            if (isDxt5) decodeDXT5Block(src, dst, stride, maxW, maxH);
            else        decodeDXT1Block(src, dst, stride, maxW, maxH, (glFmt == 0x83F1u));
            src += blockSize;
        }
    }

    int w = width, h = height;
    if (w > 512 || h > 512) {
        const int nw = std::max(1, w / 2);
        const int nh = std::max(1, h / 2);
        std::vector<uint8_t> down(static_cast<size_t>(nw) * static_cast<size_t>(nh) * 4u);
        for (int y = 0; y < nh; ++y) {
            for (int x = 0; x < nw; ++x) {
                const int sx = std::min(x * 2, w - 1), sy = std::min(y * 2, h - 1);
                const int sx1 = std::min(sx + 1, w - 1), sy1 = std::min(sy + 1, h - 1);
                const uint8_t* p00 = &rgba[(sy * w + sx) * 4];
                const uint8_t* p10 = &rgba[(sy * w + sx1) * 4];
                const uint8_t* p01 = &rgba[(sy1 * w + sx) * 4];
                const uint8_t* p11 = &rgba[(sy1 * w + sx1) * 4];
                uint8_t* d = &down[(y * nw + x) * 4];
                for (int c = 0; c < 4; ++c) d[c] = static_cast<uint8_t>((p00[c] + p10[c] + p01[c] + p11[c]) >> 2);
            }
        }
        rgba.swap(down);
        w = nw; h = nh;
    }

    outRgba.swap(rgba);
    outW = w; outH = h;
    return true;
}

// ---------------------------------------------------------------------------
// Tattoo Compositor (reallife/outfit/tattoo/{tattoos.txt, tatmap_*.bin, *.ott})
// ---------------------------------------------------------------------------
struct TattooDef {
    uint16_t id = 0;
    char gender = 'B';
    uint8_t zone = 0;
    float u = 0.5f, v = 0.5f, scaleU = 0.2f, scaleV = 0.2f, rotation = 0.0f;
    std::string file;
};

#pragma pack(push, 1)
struct TatMapTri {
    uint8_t texType, side, zone, pad;
    uint16_t du0, dv0, du1, dv1, du2, dv2;
    int16_t su0, sv0, su1, sv1, su2, sv2;
};
#pragma pack(pop)

struct TattooSpec {
    uint8_t texType = 0;
    bool isFemale = false;
    const uint16_t* tattooIds = nullptr;
    const FaceMakeupLayerIOS* makeupLayers = nullptr;
};

void compositeOfmMakeupOnFace(std::vector<uint8_t>& dstRgba, int dstW, int dstH,
                              uint8_t layerIdx, const FaceMakeupLayerIOS& layer) {
    if (layer.itemId == 0 || layer.opacity == 0 || layerIdx >= OutfitProtocolIOS::kMakeupCount) return;
    static const char* kPfx[OutfitProtocolIOS::kMakeupCount] = {
        "of_lay_blush_", "of_lay_eyeshadow_", "of_lay_eyebrows_",
        "of_lay_eyecolor_", "of_lay_lipstick_", "of_lay_beard_"
    };
    char fname[64]{};
    std::snprintf(fname, sizeof(fname), "face/%s%02u.ofm", kPfx[layerIdx], static_cast<unsigned>(layer.itemId));
    std::vector<uint8_t> raw;
    if (!readWholeFile(gOutfitRoot + fname, raw)) return;
    if (raw.size() < 16 || std::memcmp(raw.data(), "OFM1", 4) != 0) return;

    uint16_t cropX = 0, cropY = 0, cropW = 0, cropH = 0;
    uint32_t fmt = 0;
    std::memcpy(&cropX, raw.data() + 4, 2);
    std::memcpy(&cropY, raw.data() + 6, 2);
    std::memcpy(&cropW, raw.data() + 8, 2);
    std::memcpy(&cropH, raw.data() + 10, 2);
    std::memcpy(&fmt,   raw.data() + 12, 4);
    if (cropW == 0 || cropH == 0 || cropW > 2048 || cropH > 2048) return;

    const size_t bpp = (fmt == 0) ? 3u : (fmt == 1) ? 2u : (fmt == 2) ? 4u : 0u;
    if (bpp == 0 || 16u + static_cast<size_t>(cropW) * static_cast<size_t>(cropH) * bpp > raw.size()) return;

    const uint8_t* src = raw.data() + 16u;
    const bool hasColor = (layer.colorRGBA != 0u);
    const uint32_t tr = hasColor ? ((layer.colorRGBA >> 24) & 0xFFu) : 255u;
    const uint32_t tg = hasColor ? ((layer.colorRGBA >> 16) & 0xFFu) : 255u;
    const uint32_t tb = hasColor ? ((layer.colorRGBA >> 8)  & 0xFFu) : 255u;
    const bool tintRgba = hasColor && (layer.colorRGBA != 0xFFFFFFFFu);
    const uint32_t op = layer.opacity;

    const float scaleX = static_cast<float>(dstW) / 1024.0f;
    const float scaleY = static_cast<float>(dstH) / 1024.0f;
    const int x0 = std::max(0, static_cast<int>(std::floor(cropX * scaleX)));
    const int y0 = std::max(0, static_cast<int>(std::floor(cropY * scaleY)));
    const int x1 = std::min(dstW, static_cast<int>(std::ceil((cropX + cropW) * scaleX)));
    const int y1 = std::min(dstH, static_cast<int>(std::ceil((cropY + cropH) * scaleY)));
    const float invScaleX = 1024.0f / static_cast<float>(dstW);
    const float invScaleY = 1024.0f / static_cast<float>(dstH);

    for (int py = y0; py < y1; ++py) {
        const int sy = static_cast<int>((static_cast<float>(py) + 0.5f) * invScaleY) - static_cast<int>(cropY);
        if (sy < 0 || sy >= static_cast<int>(cropH)) continue;
        for (int px = x0; px < x1; ++px) {
            const int sx = static_cast<int>((static_cast<float>(px) + 0.5f) * invScaleX) - static_cast<int>(cropX);
            if (sx < 0 || sx >= static_cast<int>(cropW)) continue;
            const uint8_t* sp = src + (static_cast<size_t>(sy) * cropW + static_cast<size_t>(sx)) * bpp;
            uint32_t sr = 0, sg = 0, sb = 0, sa = 0;
            if (fmt == 1) {
                // OFM1 fmt=1 is AL (byte 0 = alpha, byte 1 = luminance)
                sa = (sp[0] * op) / 255u;
                const uint32_t lum = sp[1];
                sr = (lum * tr) / 255u;
                sg = (lum * tg) / 255u;
                sb = (lum * tb) / 255u;
            } else if (fmt == 2) {
                sa = (sp[3] * op) / 255u;
                sr = tintRgba ? (sp[0] * tr) / 255u : sp[0];
                sg = tintRgba ? (sp[1] * tg) / 255u : sp[1];
                sb = tintRgba ? (sp[2] * tb) / 255u : sp[2];
            } else {
                sr = sp[0]; sg = sp[1]; sb = sp[2]; sa = op;
            }
            if (sa < 2u) continue;
            uint8_t* dp = &dstRgba[(static_cast<size_t>(py) * static_cast<size_t>(dstW) + static_cast<size_t>(px)) * 4u];
            const uint32_t invA = 255u - sa;
            dp[0] = static_cast<uint8_t>((sr * sa + dp[0] * invA) / 255u);
            dp[1] = static_cast<uint8_t>((sg * sa + dp[1] * invA) / 255u);
            dp[2] = static_cast<uint8_t>((sb * sa + dp[2] * invA) / 255u);
        }
    }
}

std::unordered_map<uint16_t, TattooDef> gTattooDefs;
bool gTattooDefsLoaded = false;
std::vector<TatMapTri> gTatMapM, gTatMapF;
bool gTatMapMLoaded = false, gTatMapFLoaded = false;

void ensureTattooDefsLoaded() {
    if (gTattooDefsLoaded) return;
    gTattooDefsLoaded = true;
    std::vector<uint8_t> raw;
    if (!readWholeFile(gOutfitRoot + "tattoo/tattoos.txt", raw)) return;
    std::istringstream iss(std::string(reinterpret_cast<const char*>(raw.data()), raw.size()));
    std::string line;
    while (std::getline(iss, line)) {
        if (line.empty() || line[0] == '#') continue;
        std::vector<std::string> cols;
        size_t start = 0;
        while (start <= line.size()) {
            size_t tab = line.find('\t', start);
            if (tab == std::string::npos) { cols.push_back(trimStr(line.substr(start))); break; }
            cols.push_back(trimStr(line.substr(start, tab - start)));
            start = tab + 1;
        }
        if (cols.size() < 9) continue;
        TattooDef td;
        td.id       = static_cast<uint16_t>(std::strtoul(cols[0].c_str(), nullptr, 10));
        td.gender   = cols[1].empty() ? 'B' : static_cast<char>(std::toupper(static_cast<unsigned char>(cols[1][0])));
        td.zone     = static_cast<uint8_t>(std::strtoul(cols[2].c_str(), nullptr, 10));
        td.u        = std::strtof(cols[3].c_str(), nullptr);
        td.v        = std::strtof(cols[4].c_str(), nullptr);
        td.scaleU   = std::strtof(cols[5].c_str(), nullptr);
        td.scaleV   = std::strtof(cols[6].c_str(), nullptr);
        td.rotation = std::strtof(cols[7].c_str(), nullptr);
        td.file     = cols[8];
        if (td.id > 0 && !td.file.empty() && std::fabs(td.scaleU) > 1e-4f && std::fabs(td.scaleV) > 1e-4f) {
            if (td.file.size() < 4 || toLowerStr(td.file.substr(td.file.size() - 4)) != ".ott") td.file += ".ott";
            gTattooDefs[td.id] = std::move(td);
        }
    }
}

const std::vector<TatMapTri>& getTatMap(bool isFemale) {
    bool& loaded = isFemale ? gTatMapFLoaded : gTatMapMLoaded;
    auto& tris   = isFemale ? gTatMapF : gTatMapM;
    if (!loaded) {
        loaded = true;
        std::vector<uint8_t> raw;
        if (readWholeFile(gOutfitRoot + (isFemale ? "tattoo/tatmap_f.bin" : "tattoo/tatmap_m.bin"), raw) &&
            raw.size() >= 12 && std::memcmp(raw.data(), "TMAP", 4) == 0) {
            uint32_t ver = 0, count = 0;
            std::memcpy(&ver, raw.data() + 4, 4);
            std::memcpy(&count, raw.data() + 8, 4);
            if (ver == 1 && count > 0 && 12u + static_cast<size_t>(count) * sizeof(TatMapTri) <= raw.size()) {
                tris.resize(count);
                std::memcpy(tris.data(), raw.data() + 12, static_cast<size_t>(count) * sizeof(TatMapTri));
            }
        }
    }
    return tris;
}

bool decodeOttRgba(const std::string& fileName, std::vector<uint8_t>& outRgba,
                   uint16_t& fullW, uint16_t& fullH,
                   uint16_t& cropX, uint16_t& cropY,
                   uint16_t& cropW, uint16_t& cropH) {
    std::vector<uint8_t> raw;
    if (!readWholeFile(gOutfitRoot + "tattoo/" + fileName, raw)) return false;
    if (raw.size() < 18 || std::memcmp(raw.data(), "OTT1", 4) != 0) return false;
    uint16_t ver = 0;
    std::memcpy(&ver, raw.data() + 4, 2);
    std::memcpy(&fullW, raw.data() + 6, 2);
    std::memcpy(&fullH, raw.data() + 8, 2);
    std::memcpy(&cropX, raw.data() + 10, 2);
    std::memcpy(&cropY, raw.data() + 12, 2);
    std::memcpy(&cropW, raw.data() + 14, 2);
    std::memcpy(&cropH, raw.data() + 16, 2);
    if (ver != 1 || fullW == 0 || fullH == 0 || cropW == 0 || cropH == 0) return false;
    const size_t bx = (cropW + 3u) / 4u, by = (cropH + 3u) / 4u;
    if (18u + bx * by * 16u > raw.size()) return false;
    outRgba.assign(static_cast<size_t>(cropW) * static_cast<size_t>(cropH) * 4u, 0);
    const uint8_t* src = raw.data() + 18u;
    const int stride = static_cast<int>(cropW) * 4;
    for (size_t y = 0; y < by; ++y) {
        for (size_t x = 0; x < bx; ++x) {
            const int maxW = std::min(4, static_cast<int>(cropW) - static_cast<int>(x * 4));
            const int maxH = std::min(4, static_cast<int>(cropH) - static_cast<int>(y * 4));
            uint8_t* dst = outRgba.data() + (y * 4) * static_cast<size_t>(stride) + (x * 4) * 4u;
            decodeDXT5Block(src, dst, stride, maxW, maxH);
            src += 16;
        }
    }
    return true;
}

bool tattooAffectsTexType(uint8_t texType, uint8_t zone) {
    if (texType == 0) return (zone == 0 || zone == 4 || zone == 6);
    if (texType == 1) return (zone == 0 || zone == 8 || zone == 10);
    if (texType == 2) return (zone == 8 || zone == 10);
    if (texType == 3) return (zone == 2);
    return false;
}

void compositeTattooOnSkin(std::vector<uint8_t>& dstRgba, int dstW, int dstH,
                           uint8_t texType, bool isFemale, const TattooDef& td) {
    const auto& tris = getTatMap(isFemale);
    if (tris.empty()) return;
    std::vector<uint8_t> ottRgba;
    uint16_t fullW = 0, fullH = 0, cropX = 0, cropY = 0, cropW = 0, cropH = 0;
    if (!decodeOttRgba(td.file, ottRgba, fullW, fullH, cropX, cropY, cropW, cropH)) return;

    const float rad = td.rotation * (3.14159265f / 180.0f);
    const float cosR = std::cos(rad), sinR = std::sin(rad);
    const float invScaleU = 1.0f / td.scaleU, invScaleV = 1.0f / td.scaleV;
    const float minCropU = static_cast<float>(cropX) / static_cast<float>(fullW);
    const float maxCropU = static_cast<float>(cropX + cropW) / static_cast<float>(fullW);
    const float minCropV = static_cast<float>(cropY) / static_cast<float>(fullH);
    const float maxCropV = static_cast<float>(cropY + cropH) / static_cast<float>(fullH);
    const float fW1 = static_cast<float>(dstW - 1), fH1 = static_cast<float>(dstH - 1);

    for (const auto& t : tris) {
        if (t.texType != texType || t.zone != td.zone) continue;
        const float x0 = (t.du0 / 65535.0f) * fW1, y0 = (t.dv0 / 65535.0f) * fH1;
        const float x1 = (t.du1 / 65535.0f) * fW1, y1 = (t.dv1 / 65535.0f) * fH1;
        const float x2 = (t.du2 / 65535.0f) * fW1, y2 = (t.dv2 / 65535.0f) * fH1;
        const float denom = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2);
        if (std::fabs(denom) < 1e-4f) continue;
        const float invDenom = 1.0f / denom;
        const float su0 = t.su0 / 16384.0f, sv0 = t.sv0 / 16384.0f;
        const float su1 = t.su1 / 16384.0f, sv1 = t.sv1 / 16384.0f;
        const float su2 = t.su2 / 16384.0f, sv2 = t.sv2 / 16384.0f;
        const int minX = std::max(0, static_cast<int>(std::floor(std::min({ x0, x1, x2 }))));
        const int maxX = std::min(dstW - 1, static_cast<int>(std::ceil(std::max({ x0, x1, x2 }))));
        const int minY = std::max(0, static_cast<int>(std::floor(std::min({ y0, y1, y2 }))));
        const int maxY = std::min(dstH - 1, static_cast<int>(std::ceil(std::max({ y0, y1, y2 }))));

        for (int py = minY; py <= maxY; ++py) {
            const float fy = static_cast<float>(py) + 0.5f;
            for (int px = minX; px <= maxX; ++px) {
                const float fx = static_cast<float>(px) + 0.5f;
                const float w0 = ((y1 - y2) * (fx - x2) + (x2 - x1) * (fy - y2)) * invDenom;
                const float w1 = ((y2 - y0) * (fx - x2) + (x0 - x2) * (fy - y2)) * invDenom;
                const float w2 = 1.0f - w0 - w1;
                if (w0 < -1e-4f || w1 < -1e-4f || w2 < -1e-4f) continue;
                const float su = w0 * su0 + w1 * su1 + w2 * su2;
                const float sv = w0 * sv0 + w1 * sv1 + w2 * sv2;
                float dx = su - td.u;
                while (dx > 0.5f) dx -= 1.0f;
                while (dx < -0.5f) dx += 1.0f;
                const float dy = sv - td.v;
                const float rx = dx * cosR + dy * sinR;
                const float ry = -dx * sinR + dy * cosR;
                const float tu = 0.5f + rx * invScaleU;
                const float tv = 0.5f - ry * invScaleV;
                if (tu < minCropU || tu >= maxCropU || tv < minCropV || tv >= maxCropV) continue;
                const int tx = std::max(0, std::min(static_cast<int>(cropW) - 1, static_cast<int>(tu * fullW - cropX)));
                const int ty = std::max(0, std::min(static_cast<int>(cropH) - 1, static_cast<int>(tv * fullH - cropY)));
                const uint8_t* sp = &ottRgba[(static_cast<size_t>(ty) * cropW + static_cast<size_t>(tx)) * 4u];
                const uint32_t a = sp[3];
                if (a < 4u) continue;
                uint8_t* dp = &dstRgba[(static_cast<size_t>(py) * static_cast<size_t>(dstW) + static_cast<size_t>(px)) * 4u];
                const uint32_t invA = 255u - a;
                dp[0] = static_cast<uint8_t>((sp[0] * a + dp[0] * invA) / 255u);
                dp[1] = static_cast<uint8_t>((sp[1] * a + dp[1] * invA) / 255u);
                dp[2] = static_cast<uint8_t>((sp[2] * a + dp[2] * invA) / 255u);
            }
        }
    }
}

void* getCachedTdbTexture(const std::string& texName) {
    if (texName.empty()) return nullptr;
    std::string key = toLowerStr(texName);
    auto it = gTexCache.find(key);
    if (it != gTexCache.end()) {
        gTexLru.splice(gTexLru.begin(), gTexLru, it->second.second);
        return it->second.first.tex;
    }
    while (gTexCache.size() >= kMaxCachedTextures && !gTexLru.empty()) {
        std::string victim = gTexLru.back();
        gTexLru.pop_back();
        auto vit = gTexCache.find(victim);
        if (vit != gTexCache.end()) {
            if (vit->second.first.tex) GTAIOSMappedEngine::shared().rwTextureDestroy(vit->second.first.tex);
            gTexCache.erase(vit);
        }
    }
    std::vector<uint8_t> rgba;
    int w = 0, h = 0;
    void* tex = decodeTdbToRGBA(texName, rgba, w, h) ? createRwTextureFromRGBA(rgba.data(), w, h, texName.c_str()) : nullptr;
    gTexLru.push_front(key);
    gTexCache[key] = { CachedTexture{ tex, tex == nullptr }, gTexLru.begin() };
    return tex;
}

void* getCachedTattooedTexture(const std::string& baseName, const TattooSpec* spec) {
    if (baseName.empty()) return nullptr;
    if (!spec) return getCachedTdbTexture(baseName);
    std::vector<const TattooDef*> activeTats;
    if (spec->tattooIds) {
        ensureTattooDefsLoaded();
        for (uint8_t i = 0; i < OutfitProtocolIOS::kTattooCount; ++i) {
            const uint16_t tid = spec->tattooIds[i];
            if (!tid) continue;
            auto it = gTattooDefs.find(tid);
            if (it != gTattooDefs.end() && tattooAffectsTexType(spec->texType, it->second.zone)) {
                activeTats.push_back(&it->second);
            }
        }
    }
    bool hasMakeup = false;
    if (spec->texType == 3 && spec->makeupLayers) {
        for (uint8_t m = 0; m < OutfitProtocolIOS::kMakeupCount; ++m) {
            if (spec->makeupLayers[m].itemId != 0 && spec->makeupLayers[m].opacity > 0) {
                hasMakeup = true;
                break;
            }
        }
    }
    if (activeTats.empty() && !hasMakeup) return getCachedTdbTexture(baseName);

    std::string key = "tat|" + toLowerStr(baseName) + "|" + (spec->isFemale ? "f" : "m") + "|" + std::to_string(spec->texType);
    for (const auto* td : activeTats) key += "_" + std::to_string(td->id);
    if (hasMakeup) {
        key += "|mk";
        for (uint8_t m = 0; m < OutfitProtocolIOS::kMakeupCount; ++m) {
            const auto& ml = spec->makeupLayers[m];
            if (ml.itemId != 0 && ml.opacity > 0) {
                char mbuf[32]{};
                std::snprintf(mbuf, sizeof(mbuf), "_%u:%u:%x:%u",
                              static_cast<unsigned>(m), static_cast<unsigned>(ml.itemId),
                              ml.colorRGBA, static_cast<unsigned>(ml.opacity));
                key += mbuf;
            }
        }
    }
    auto it = gTexCache.find(key);
    if (it != gTexCache.end()) {
        gTexLru.splice(gTexLru.begin(), gTexLru, it->second.second);
        return it->second.first.tex;
    }
    while (gTexCache.size() >= kMaxCachedTextures && !gTexLru.empty()) {
        std::string victim = gTexLru.back();
        gTexLru.pop_back();
        auto vit = gTexCache.find(victim);
        if (vit != gTexCache.end()) {
            if (vit->second.first.tex) GTAIOSMappedEngine::shared().rwTextureDestroy(vit->second.first.tex);
            gTexCache.erase(vit);
        }
    }
    std::vector<uint8_t> rgba;
    int w = 0, h = 0;
    void* tex = nullptr;
    if (decodeTdbToRGBA(baseName, rgba, w, h)) {
        if (hasMakeup) {
            for (uint8_t m = 0; m < OutfitProtocolIOS::kMakeupCount; ++m) {
                compositeOfmMakeupOnFace(rgba, w, h, m, spec->makeupLayers[m]);
            }
        }
        for (const auto* td : activeTats) compositeTattooOnSkin(rgba, w, h, spec->texType, spec->isFemale, *td);
        tex = createRwTextureFromRGBA(rgba.data(), w, h, baseName.c_str());
    }
    gTexLru.push_front(key);
    gTexCache[key] = { CachedTexture{ tex, tex == nullptr }, gTexLru.begin() };
    return tex;
}

// ---------------------------------------------------------------------------
// DFF Clump Loader + Embedded Material Texture Name Scanner
// ---------------------------------------------------------------------------
void extractMaterialTexNamesFromDff(const std::vector<uint8_t>& data, std::vector<std::string>& outNames) {
    outNames.clear();
    const size_t n = data.size();
    auto readU32 = [&](size_t off) -> uint32_t {
        uint32_t v = 0; std::memcpy(&v, data.data() + off, 4); return v;
    };
    size_t i = 0;
    while (i + 12 <= n) {
        const uint32_t cid = readU32(i), csz = readU32(i + 4), cver = readU32(i + 8);
        if (cver == kRwVersionGTASA && csz <= n - i - 12) {
            if (cid == kRwChunkMaterial) {
                std::string foundTex;
                const size_t mEnd = i + 12 + csz;
                size_t j = i + 12;
                while (j + 12 <= mEnd) {
                    const uint32_t mcid = readU32(j), mcsz = readU32(j + 4), mcver = readU32(j + 8);
                    if (mcver != kRwVersionGTASA || mcsz > mEnd - j - 12) break;
                    if (mcid == kRwChunkTexture) {
                        const size_t tEnd = j + 12 + mcsz;
                        size_t k = j + 12;
                        while (k + 12 <= tEnd) {
                            const uint32_t tcid = readU32(k), tcsz = readU32(k + 4), tcver = readU32(k + 8);
                            if (tcver != kRwVersionGTASA || tcsz > tEnd - k - 12) break;
                            if (tcid == kRwChunkString && tcsz > 0 && tcsz <= 64) {
                                const size_t slen = strnlen(reinterpret_cast<const char*>(data.data() + k + 12), tcsz);
                                foundTex.assign(reinterpret_cast<const char*>(data.data() + k + 12), slen);
                                break;
                            }
                            k += 12 + tcsz;
                        }
                        break;
                    }
                    j += 12 + mcsz;
                }
                outNames.push_back(foundTex);
                i = mEnd;
                continue;
            }
            if (cid == 0x10u || cid == 0x1Au || cid == 0x0Fu || cid == 0x08u) i += 12;
            else i += 12 + csz;
        } else {
            ++i;
        }
    }
}

void* firstAtomicInClump(void* clump) {
    if (!isLikelyHeapPtr(clump)) return nullptr;
    auto* listHead = static_cast<uint8_t*>(clump) + kClumpAtomicListOffset;
    uint8_t* link = *reinterpret_cast<uint8_t**>(listHead);
    if (!link || link == listHead || !isLikelyHeapPtr(link)) return nullptr;
    uint8_t* atomic = link - kAtomicInClumpLinkOff;
    return isLikelyHeapPtr(atomic) ? atomic : nullptr;
}

CachedClump* getCachedClump(const std::string& relPath) {
    std::string key = toLowerStr(relPath);
    auto it = gClumpCache.find(key);
    if (it != gClumpCache.end()) {
        gClumpLru.splice(gClumpLru.begin(), gClumpLru, it->second.second);
        return it->second.first.failed ? nullptr : &it->second.first;
    }

    auto& eng = GTAIOSMappedEngine::shared();
    while (gClumpCache.size() >= kMaxCachedClumps && !gClumpLru.empty()) {
        std::string victim = gClumpLru.back();
        gClumpLru.pop_back();
        auto vit = gClumpCache.find(victim);
        if (vit != gClumpCache.end()) {
            auto& entry = vit->second.first;
            if (entry.atomic && entry.origFrame) eng.rpAtomicSetFrame(entry.atomic, entry.origFrame);
            if (entry.clump) eng.rpClumpDestroy(entry.clump);
            gClumpCache.erase(vit);
        }
    }

    CachedClump entry{};
    std::vector<uint8_t> dffBytes;
    if (!readWholeFile(gOutfitRoot + relPath, dffBytes) &&
        !readWholeFile(gOutfitRoot + toLowerStr(relPath), dffBytes)) {
        entry.failed = true;
        gClumpLru.push_front(key);
        gClumpCache[key] = { std::move(entry), gClumpLru.begin() };
        return nullptr;
    }

    extractMaterialTexNamesFromDff(dffBytes, entry.matTexNames);

    RwMemoryIOS mem{ dffBytes.data(), static_cast<uint32_t>(dffBytes.size()) };
    if (void* stream = eng.rwStreamOpen(kRwStreamMemory, kRwStreamRead, &mem)) {
        if (eng.rwStreamFindChunk(stream, kRwChunkClump, nullptr, nullptr)) {
            entry.clump = eng.rpClumpStreamRead(stream);
        }
        eng.rwStreamClose(stream, &mem);
    }

    if (entry.clump) {
        entry.atomic = firstAtomicInClump(entry.clump);
        if (entry.atomic) {
            entry.origFrame = *reinterpret_cast<void* const*>(static_cast<const uint8_t*>(entry.atomic) + kObjParentOffset);
            void* geom = *reinterpret_cast<void* const*>(static_cast<const uint8_t*>(entry.atomic) + kAtomicGeometryOffset);
            entry.isSkinned = (geom && eng.rpGeometryHasSkin(geom));
        }
    }

    if (!entry.clump || !entry.atomic) {
        if (entry.clump) eng.rpClumpDestroy(entry.clump);
        entry.clump = nullptr;
        entry.atomic = nullptr;
        entry.failed = true;
    }

    gClumpLru.push_front(key);
    auto& inserted = gClumpCache[key];
    inserted = { std::move(entry), gClumpLru.begin() };
    return inserted.first.failed ? nullptr : &inserted.first;
}

bool renderLayer(const std::string& relDffPath,
                 const std::string& primaryTexName,
                 void* hierarchy,
                 void* pedFrame,
                 bool alphaBlend,
                 bool doubleSided,
                 uint32_t tintRGBA = 0xFFFFFFFFu,
                 const TattooSpec* tatSpec = nullptr) {
    CachedClump* cc = getCachedClump(relDffPath);
    if (!cc || !cc->atomic) return false;
    auto renderCB = *reinterpret_cast<AtomicRenderCBFn const*>(static_cast<const uint8_t*>(cc->atomic) + kAtomicRenderCBOffset);
    if (!renderCB) return false;

    auto& eng = GTAIOSMappedEngine::shared();
    if (cc->isSkinned) {
        eng.rpSkinAtomicSetHAnimHierarchy(cc->atomic, hierarchy);
    }
    eng.rpAtomicSetFrame(cc->atomic, pedFrame);

    struct SavedLayerMat {
        uint8_t* mat = nullptr;
        void* origTex = nullptr;
        RwRGBA origCol{ 255, 255, 255, 255 };
    };
    std::vector<SavedLayerMat> savedMats;
    uint8_t* savedGeom = nullptr;
    uint32_t origGeomFlags = 0;

    uint8_t* geom = *reinterpret_cast<uint8_t* const*>(static_cast<const uint8_t*>(cc->atomic) + kAtomicGeometryOffset);
    if (isLikelyHeapPtr(geom)) {
        uint8_t** matPtrs = *reinterpret_cast<uint8_t***>(geom + kGeomMatPtrsOffset);
        const int32_t numMats = *reinterpret_cast<const int32_t*>(geom + kGeomMatCountOffset);
        const bool applyTint = (tintRGBA != 0xFFFFFFFFu && tintRGBA != 0u);
        const RwRGBA tintCol = unpackRGBA(tintRGBA);
        if (isLikelyHeapPtr(matPtrs) && numMats > 0 && numMats <= 256) {
            savedGeom = geom;
            origGeomFlags = *reinterpret_cast<uint32_t*>(geom + kGeomFlagsOffset);
            savedMats.reserve(static_cast<size_t>(numMats));
            for (int32_t idx = 0; idx < numMats; ++idx) {
                uint8_t* mat = matPtrs[idx];
                if (!isLikelyHeapPtr(mat)) continue;
                void** matTexPtr = reinterpret_cast<void**>(mat + kMatTextureOffset);
                RwRGBA* colPtr = reinterpret_cast<RwRGBA*>(mat + kMatColorOffset);
                savedMats.push_back({ mat, *matTexPtr, *colPtr });

                std::string chosenName;
                if (idx == 0 && !primaryTexName.empty()) {
                    chosenName = primaryTexName;
                } else if (static_cast<size_t>(idx) < cc->matTexNames.size() && !cc->matTexNames[idx].empty()) {
                    chosenName = cc->matTexNames[idx];
                } else if (!primaryTexName.empty()) {
                    chosenName = primaryTexName;
                }

                void* tex = nullptr;
                if (!chosenName.empty()) {
                    tex = (tatSpec && idx == 0) ? getCachedTattooedTexture(chosenName, tatSpec) : getCachedTdbTexture(chosenName);
                }
                if (!tex && static_cast<size_t>(idx) < cc->matTexNames.size() &&
                    !cc->matTexNames[idx].empty() && chosenName != cc->matTexNames[idx]) {
                    const std::string& emb = cc->matTexNames[idx];
                    tex = (tatSpec && idx == 0) ? getCachedTattooedTexture(emb, tatSpec) : getCachedTdbTexture(emb);
                }
                if (tex) {
                    *matTexPtr = tex;
                }
                if (applyTint && idx == 0) {
                    *colPtr = tintCol;
                    *reinterpret_cast<uint32_t*>(geom + kGeomFlagsOffset) = origGeomFlags | kRpGeomModulateColor;
                } else {
                    *colPtr = { 255, 255, 255, 255 };
                }
            }
        }
    }

    if (doubleSided) eng.rwRenderStateSet(kRwStateCullMode, reinterpret_cast<void*>(kRwCullNone));
    if (alphaBlend) {
        eng.rwRenderStateSet(kRwStateVertexAlphaEnable, reinterpret_cast<void*>(static_cast<uintptr_t>(1)));
        eng.rwRenderStateSet(kRwStateSrcBlend,          reinterpret_cast<void*>(kRwBlendSrcAlpha));
        eng.rwRenderStateSet(kRwStateDestBlend,         reinterpret_cast<void*>(kRwBlendInvSrcAlpha));
    }

    renderCB(cc->atomic);

    if (alphaBlend) {
        eng.rwRenderStateSet(kRwStateVertexAlphaEnable, reinterpret_cast<void*>(static_cast<uintptr_t>(0)));
    }
    if (doubleSided) eng.rwRenderStateSet(kRwStateCullMode, reinterpret_cast<void*>(kRwCullBack));

    // Restore original material textures/colors/flags so cached clumps never retain
    // non-refcounted pointers into gTexCache (preventing RwTexture double-free / UAF
    // on LRU eviction or clearCaches).
    for (const auto& sm : savedMats) {
        *reinterpret_cast<void**>(sm.mat + kMatTextureOffset) = sm.origTex;
        *reinterpret_cast<RwRGBA*>(sm.mat + kMatColorOffset) = sm.origCol;
    }
    if (savedGeom) {
        *reinterpret_cast<uint32_t*>(savedGeom + kGeomFlagsOffset) = origGeomFlags;
    }
    if (cc->isSkinned) {
        eng.rpSkinAtomicSetHAnimHierarchy(cc->atomic, nullptr);
    }
    if (cc->origFrame) eng.rpAtomicSetFrame(cc->atomic, cc->origFrame);
    return true;
}

const CatalogItem* findItem(const std::unordered_map<uint16_t, CatalogItem>& m, uint16_t id) {
    if (id == 0) return nullptr;
    auto it = m.find(id);
    return (it == m.end()) ? nullptr : &it->second;
}

std::string makeVariantTexName(const CatalogItem& item, uint8_t colorIdx) {
    const std::string& base = item.texOverride.empty() ? item.name : item.texOverride;
    if (base.empty()) return "";
    const uint8_t maxC = item.colours > 0 ? item.colours : 1;
    uint8_t idx = static_cast<uint8_t>(colorIdx % maxC);
    if (idx >= 26) idx = 0;
    return base + "_" + static_cast<char>('a' + idx);
}

std::string resolveBodyDff(const GenderCatalog& cat, bool isFemale, uint16_t bodyId) {
    if (bodyId == 0) bodyId = 1;
    if (const CatalogItem* bi = findItem(cat.body, bodyId)) {
        if (!bi->name.empty()) return std::string(isFemale ? "fbody/" : "body/") + bi->name + ".dff";
    }
    std::string rel = formatZeroPad2OrRaw(isFemale ? "fbody/of_fbodyt_" : "body/of_bodyt_", bodyId, ".dff");
    if (fileExists(gOutfitRoot + rel)) return rel;
    return isFemale ? "fbody/of_fbodyt_01.dff" : "body/of_bodyt_01.dff";
}

std::string resolveLegsBodyDff(const GenderCatalog& cat, bool isFemale, uint16_t legsId) {
    if (legsId == 0) legsId = 1;
    if (const CatalogItem* li = findItem(cat.bodylegs, legsId)) {
        if (!li->name.empty()) return std::string(isFemale ? "fbody/" : "body/") + li->name + ".dff";
    }
    std::string rel = formatZeroPad2OrRaw(isFemale ? "fbody/of_fbodyl_" : "body/of_bodyl_", legsId, ".dff");
    if (fileExists(gOutfitRoot + rel)) return rel;
    return isFemale ? "fbody/of_fbodyl_01.dff" : "body/of_bodyl_01.dff";
}

} // namespace

OutfitSystemIOS& OutfitSystemIOS::shared() {
    static OutfitSystemIOS instance;
    return instance;
}

bool OutfitSystemIOS::ensureCatalogLoaded() {
    if (gCatalogAttempted) return gCatalogLoaded;
    gCatalogAttempted = true;

    std::vector<std::string> candidates;
    if (NSURL* gd = ZonaApplePathRedirect.gameDataDirectory) {
        if (gd.path.length > 0) {
            std::string base = gd.path.UTF8String;
            if (!base.empty() && base.back() != '/') base.push_back('/');
            candidates.push_back(base + "reallife/outfit/");
            candidates.push_back(base + "outfit/");
        }
    }
    if (NSString* bp = NSBundle.mainBundle.bundlePath) {
        if (bp.length > 0) {
            std::string b = bp.UTF8String;
            if (!b.empty() && b.back() != '/') b.push_back('/');
            candidates.push_back(b + "RLAssets/reallife/outfit/");
            candidates.push_back(b + "reallife/outfit/");
        }
    }

    for (const auto& root : candidates) {
        std::string catPath = root + "outfit_catalog.txt";
        if (fileExists(catPath)) {
            gOutfitRoot = root;
            gCatalogLoaded = parseCatalogFile(catPath);
            if (gCatalogLoaded) return true;
        }
    }
    return false;
}

bool OutfitSystemIOS::isAvailable() {
    return ensureCatalogLoaded();
}

bool OutfitSystemIOS::renderOutfitOnPed(void* ped, const PlayerOutfitStateIOS& outfit) {
    if (!isLikelyHeapPtr(ped) || !outfit.isActive()) return false;
    if (!ensureCatalogLoaded()) return false;

    void* clump = *reinterpret_cast<void* const*>(static_cast<const uint8_t*>(ped) + kPedRwClumpOffset);
    if (!isLikelyHeapPtr(clump)) return false;

    auto& eng = GTAIOSMappedEngine::shared();
    void* hierarchy = eng.rpClumpGetSkinHierarchy(clump);
    void* pedFrame  = *reinterpret_cast<void* const*>(static_cast<const uint8_t*>(clump) + kObjParentOffset);
    if (!isLikelyHeapPtr(hierarchy) || !isLikelyHeapPtr(pedFrame)) return false;

    const bool isFemale = (outfit.genderMode == OutfitProtocolIOS::kGenderFemale);
    const GenderCatalog& cat = isFemale ? gFemaleCat : gMaleCat;

    uint16_t headId = outfit.slots[OutfitProtocolIOS::kSlotHead].itemId;
    if (headId == 0) headId = isFemale ? 47 : 4;
    const CatalogItem* headItem  = findItem(cat.head, headId);
    const CatalogItem* hairItem  = findItem(cat.hair, outfit.slots[OutfitProtocolIOS::kSlotHair].itemId);
    const CatalogItem* topItem   = findItem(cat.top, outfit.slots[OutfitProtocolIOS::kSlotTop].itemId);
    const CatalogItem* underItem = findItem(cat.undershirt, outfit.slots[OutfitProtocolIOS::kSlotUndershirt].itemId);
    const CatalogItem* legsItem  = findItem(cat.legs, outfit.slots[OutfitProtocolIOS::kSlotLegs].itemId);
    const CatalogItem* feetItem  = findItem(cat.feet, outfit.slots[OutfitProtocolIOS::kSlotFeet].itemId);
    const CatalogItem* glassItem = findItem(cat.glasses, outfit.slots[OutfitProtocolIOS::kSlotGlasses].itemId);
    const CatalogItem* maskItem  = findItem(cat.mask, outfit.slots[OutfitProtocolIOS::kSlotMask].itemId);
    if (!maskItem && !isFemale) maskItem = findItem(gFemaleCat.mask, outfit.slots[OutfitProtocolIOS::kSlotMask].itemId);
    const CatalogItem* bagItem   = findItem(cat.bag, outfit.slots[OutfitProtocolIOS::kSlotBag].itemId);
    const CatalogItem* neckItem  = findItem(cat.necklace, outfit.slots[OutfitProtocolIOS::kSlotNecklace].itemId);

    uint8_t tone = outfit.skinTone;
    if (tone == 0 && headItem && headItem->tone >= 1 && headItem->tone <= 6) tone = headItem->tone;
    if (tone > 6) tone = 0;

    std::string upSkinTex, loSkinTex, ftSkinTex;
    if (tone >= 1 && tone <= 6) {
        const char* pfx = isFemale ? "of_fskin_" : "of_mskin_";
        upSkinTex = std::string(pfx) + "up_" + kToneNames[tone];
        loSkinTex = std::string(pfx) + "lo_" + kToneNames[tone];
        ftSkinTex = std::string(pfx) + "ft_" + kToneNames[tone];
    }

    const bool hasTat    = outfit.hasAnyTattoo();
    const bool hasMakeup = outfit.hasAnyMakeup();
    const TattooSpec tatHead{ 3, isFemale, hasTat ? outfit.tattoos : nullptr, hasMakeup ? outfit.makeup : nullptr };
    const TattooSpec tatUp  { 0, isFemale, outfit.tattoos, nullptr };
    const TattooSpec tatLo  { 1, isFemale, outfit.tattoos, nullptr };
    const TattooSpec tatFt  { 2, isFemale, outfit.tattoos, nullptr };

    bool renderedAny = false;

    // 1. Head
    {
        std::string headDff = formatZeroPad2OrRaw(isFemale ? "fhead/of_fhead_" : "head/of_head_", headId, ".dff");
        if (!fileExists(gOutfitRoot + headDff)) headDff = isFemale ? "fhead/of_fhead_47.dff" : "head/of_head_04.dff";
        std::string headTex;
        uint32_t headTint = 0xFFFFFFFFu;
        if (headItem && !headItem->txdOverride.empty()) {
            headTex = isFemale ? "of_fbody_head" : "of_body_head";
            if (outfit.skinTone >= 1 && outfit.skinTone <= 6) headTint = kGenericHeadToneTint[outfit.skinTone];
        }
        renderedAny |= renderLayer(headDff, headTex, hierarchy, pedFrame, false, false, headTint, (hasTat || hasMakeup) ? &tatHead : nullptr);
    }

    // 2. Upper Body
    {
        uint16_t bodyCut = 1;
        if (topItem && topItem->bodyId > 0) bodyCut = topItem->bodyId;
        else if (underItem && underItem->bodyId > 0) bodyCut = underItem->bodyId;
        renderedAny |= renderLayer(resolveBodyDff(cat, isFemale, bodyCut), upSkinTex, hierarchy, pedFrame, false, false, 0xFFFFFFFFu, hasTat ? &tatUp : nullptr);
    }

    // 3. Lower Body
    if (!(legsItem && legsItem->hidesLegs && legsItem->legsId == 0)) {
        const uint16_t legsCut = (legsItem && legsItem->legsId > 0) ? legsItem->legsId : 1;
        renderedAny |= renderLayer(resolveLegsBodyDff(cat, isFemale, legsCut), loSkinTex, hierarchy, pedFrame, false, false, 0xFFFFFFFFu, hasTat ? &tatLo : nullptr);
    }

    // 4. Bare Feet
    if (!(feetItem && feetItem->hidesFeet)) {
        renderedAny |= renderLayer(isFemale ? "fbody/of_fbodyf_01.dff" : "body/of_bodyf_01.dff", ftSkinTex, hierarchy, pedFrame, false, false, 0xFFFFFFFFu, hasTat ? &tatFt : nullptr);
    }

    // 5-9. Clothing & Accessories
    if (underItem) {
        const std::string& mdl = underItem->modelOverride.empty() ? underItem->name : underItem->modelOverride;
        renderedAny |= renderLayer("undershirt/" + mdl + ".dff", makeVariantTexName(*underItem, outfit.slots[OutfitProtocolIOS::kSlotUndershirt].colorIdx), hierarchy, pedFrame, false, true);
    }
    if (topItem) {
        const std::string& mdl = topItem->modelOverride.empty() ? topItem->name : topItem->modelOverride;
        renderedAny |= renderLayer("top/" + mdl + ".dff", makeVariantTexName(*topItem, outfit.slots[OutfitProtocolIOS::kSlotTop].colorIdx), hierarchy, pedFrame, false, true);
    }
    if (legsItem) {
        const std::string& mdl = legsItem->modelOverride.empty() ? legsItem->name : legsItem->modelOverride;
        renderedAny |= renderLayer("legs/" + mdl + ".dff", makeVariantTexName(*legsItem, outfit.slots[OutfitProtocolIOS::kSlotLegs].colorIdx), hierarchy, pedFrame, false, true);
    }
    if (feetItem) {
        const std::string& mdl = feetItem->modelOverride.empty() ? feetItem->name : feetItem->modelOverride;
        renderedAny |= renderLayer("feet/" + mdl + ".dff", makeVariantTexName(*feetItem, outfit.slots[OutfitProtocolIOS::kSlotFeet].colorIdx), hierarchy, pedFrame, false, false);
    }
    if (neckItem) {
        const std::string& mdl = neckItem->modelOverride.empty() ? neckItem->name : neckItem->modelOverride;
        renderedAny |= renderLayer("necklace/" + mdl + ".dff", makeVariantTexName(*neckItem, outfit.slots[OutfitProtocolIOS::kSlotNecklace].colorIdx), hierarchy, pedFrame, true, true);
    }
    if (bagItem) {
        const std::string& mdl = bagItem->modelOverride.empty() ? bagItem->name : bagItem->modelOverride;
        renderedAny |= renderLayer("bag/" + mdl + ".dff", makeVariantTexName(*bagItem, outfit.slots[OutfitProtocolIOS::kSlotBag].colorIdx), hierarchy, pedFrame, false, true);
    }
    if (glassItem) {
        const std::string& mdl = glassItem->modelOverride.empty() ? glassItem->name : glassItem->modelOverride;
        renderedAny |= renderLayer("glasses/" + mdl + ".dff", makeVariantTexName(*glassItem, outfit.slots[OutfitProtocolIOS::kSlotGlasses].colorIdx), hierarchy, pedFrame, true, true);
    }
    if (maskItem) {
        const std::string& mdl = maskItem->modelOverride.empty() ? maskItem->name : maskItem->modelOverride;
        renderedAny |= renderLayer("mask/" + mdl + ".dff", makeVariantTexName(*maskItem, outfit.slots[OutfitProtocolIOS::kSlotMask].colorIdx), hierarchy, pedFrame, true, true);
    }

    // 10. Hair
    if (hairItem) {
        std::string hairDff = formatZeroPad2OrRaw(isFemale ? "hair/of_hair_girl_" : "hair/of_hair_boy_", hairItem->id, ".dff");
        std::string hairTex = hairItem->txdOverride.empty() ? "" : resolveHairTxdToTdbName(hairItem->txdOverride);
        renderedAny |= renderLayer(hairDff, hairTex, hierarchy, pedFrame, true, true, outfit.hairColorRGBA);
    }

    return renderedAny;
}

void OutfitSystemIOS::clearCaches() {
    auto& eng = GTAIOSMappedEngine::shared();
    for (auto& kv : gClumpCache) {
        auto& entry = kv.second.first;
        if (entry.atomic && entry.origFrame) eng.rpAtomicSetFrame(entry.atomic, entry.origFrame);
        if (entry.clump) eng.rpClumpDestroy(entry.clump);
    }
    gClumpCache.clear();
    gClumpLru.clear();

    for (auto& kv : gTexCache) {
        if (kv.second.first.tex) eng.rwTextureDestroy(kv.second.first.tex);
    }
    gTexCache.clear();
    gTexLru.clear();
}

void OutfitSystemIOS::reloadCatalogs() {
    clearCaches();
    gMaleCat = GenderCatalog{};
    gFemaleCat = GenderCatalog{};
    gTattooDefs.clear();
    gTattooDefsLoaded = false;
    gCatalogAttempted = false;
    gCatalogLoaded = false;
}

} // namespace zonaapple
