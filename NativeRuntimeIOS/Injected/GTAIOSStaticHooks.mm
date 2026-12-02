#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#include <cstring>
#include "GTAIOSStaticHooks.h"

namespace zonaapple {
namespace {

constexpr uintptr_t kDefaultTextCaveRVA = 0x00496890;
constexpr uint32_t  kRlhkVersion        = 1;

struct RlhkHeader {
    char     magic[4];
    uint32_t version;
    uint32_t count;
    uint32_t dataTableRva;
    uint32_t reserved;
};
static_assert(sizeof(RlhkHeader) == 20, "RlhkHeader must be 20 bytes");

struct RlhkEntry {
    uint32_t nameHash;
    uint32_t targetRva;
    uint32_t origTrampRva;
    uint32_t dataSlotRva;
};
static_assert(sizeof(RlhkEntry) == 16, "RlhkEntry must be 16 bytes");

uint32_t fnv1a32(const char* text) {
    uint32_t h = 0x811C9DC5u;
    if (!text) return h;
    for (const unsigned char* p = reinterpret_cast<const unsigned char*>(text); *p; ++p) {
        h ^= *p;
        h *= 0x01000193u;
    }
    return h;
}

} // namespace

GTAIOSStaticHooks& GTAIOSStaticHooks::shared() {
    static GTAIOSStaticHooks instance;
    return instance;
}

uintptr_t GTAIOSStaticHooks::gtasaImageBase() const {
    const uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; ++i) {
        const char* name = _dyld_get_image_name(i);
        if (!name) continue;
        const char* slash = std::strrchr(name, '/');
        const char* leaf = slash ? slash + 1 : name;
        if (std::strcmp(leaf, "gtasa") == 0) {
            return reinterpret_cast<uintptr_t>(_dyld_get_image_header(i));
        }
    }
    return count ? reinterpret_cast<uintptr_t>(_dyld_get_image_header(0)) : 0;
}

StaticHookStatus GTAIOSStaticHooks::inspect() const {
    StaticHookStatus st{};
    const uintptr_t base = gtasaImageBase();
    if (!base) return st;

    const auto* hdr = reinterpret_cast<const RlhkHeader*>(base + kDefaultTextCaveRVA);
    if (std::memcmp(hdr->magic, "RLHK", 4) != 0 || hdr->version != kRlhkVersion || hdr->count > 200) {
        return st;
    }
    st.tableFound = true;
    st.version = hdr->version;
    st.hookCount = hdr->count;
    st.textCaveRva = kDefaultTextCaveRVA;
    st.dataTableRva = hdr->dataTableRva;
    return st;
}

bool GTAIOSStaticHooks::install(const char* name, void* replacement, void** outOriginal) const {
    if (!name || !*name || !replacement) return false;
    const uintptr_t base = gtasaImageBase();
    if (!base) return false;

    const auto* hdr = reinterpret_cast<const RlhkHeader*>(base + kDefaultTextCaveRVA);
    if (std::memcmp(hdr->magic, "RLHK", 4) != 0 || hdr->version != kRlhkVersion || hdr->count > 200) {
        return false;
    }

    const uint32_t targetHash = fnv1a32(name);
    const auto* entries = reinterpret_cast<const RlhkEntry*>(
        base + kDefaultTextCaveRVA + sizeof(RlhkHeader));

    for (uint32_t i = 0; i < hdr->count; ++i) {
        if (entries[i].nameHash == targetHash) {
            if (outOriginal) {
                *outOriginal = reinterpret_cast<void*>(base + entries[i].origTrampRva);
            }
            // Write ONLY to writable __DATA slot (100% W^X legal on non-jailbroken ESign iOS).
            auto* slot = reinterpret_cast<void**>(base + entries[i].dataSlotRva);
            __atomic_store_n(slot, replacement, __ATOMIC_RELEASE);
            return true;
        }
    }
    return false;
}

bool GTAIOSStaticHooks::remove(const char* name) const {
    if (!name || !*name) return false;
    const uintptr_t base = gtasaImageBase();
    if (!base) return false;

    const auto* hdr = reinterpret_cast<const RlhkHeader*>(base + kDefaultTextCaveRVA);
    if (std::memcmp(hdr->magic, "RLHK", 4) != 0 || hdr->version != kRlhkVersion || hdr->count > 200) {
        return false;
    }

    const uint32_t targetHash = fnv1a32(name);
    const auto* entries = reinterpret_cast<const RlhkEntry*>(
        base + kDefaultTextCaveRVA + sizeof(RlhkHeader));

    for (uint32_t i = 0; i < hdr->count; ++i) {
        if (entries[i].nameHash == targetHash) {
            auto* slot = reinterpret_cast<void**>(base + entries[i].dataSlotRva);
            __atomic_store_n(slot, nullptr, __ATOMIC_RELEASE);
            return true;
        }
    }
    return false;
}

void* GTAIOSStaticHooks::originalTrampoline(const char* name) const {
    if (!name || !*name) return nullptr;
    const uintptr_t base = gtasaImageBase();
    if (!base) return nullptr;

    const auto* hdr = reinterpret_cast<const RlhkHeader*>(base + kDefaultTextCaveRVA);
    if (std::memcmp(hdr->magic, "RLHK", 4) != 0 || hdr->version != kRlhkVersion || hdr->count > 200) {
        return nullptr;
    }

    const uint32_t targetHash = fnv1a32(name);
    const auto* entries = reinterpret_cast<const RlhkEntry*>(
        base + kDefaultTextCaveRVA + sizeof(RlhkHeader));

    for (uint32_t i = 0; i < hdr->count; ++i) {
        if (entries[i].nameHash == targetHash) {
            return reinterpret_cast<void*>(base + entries[i].origTrampRva);
        }
    }
    return nullptr;
}

} // namespace zonaapple
