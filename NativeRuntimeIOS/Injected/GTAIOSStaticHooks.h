#pragma once
#include <cstddef>
#include <cstdint>

namespace zonaapple {

struct StaticHookStatus {
    bool tableFound = false;
    uint32_t version = 0;
    uint32_t hookCount = 0;
    uintptr_t textCaveRva = 0;
    uintptr_t dataTableRva = 0;
};

// W^X-safe runtime hook dispatcher for ESign / non-jailbroken iOS.
// Reads the static RLHK trampoline table patched into gtasa's __TEXT cave by
// Scripts/macho_static_hooks.py and installs/removes callbacks by writing ONLY
// to gtasa's writable __DATA pointer table (zero mprotect, zero JIT).
class GTAIOSStaticHooks {
public:
    static GTAIOSStaticHooks& shared();

    StaticHookStatus inspect() const;
    bool install(const char* name, void* replacement, void** outOriginal) const;
    bool remove(const char* name) const;
    void* originalTrampoline(const char* name) const;

private:
    GTAIOSStaticHooks() = default;
    uintptr_t gtasaImageBase() const;
};

} // namespace zonaapple
