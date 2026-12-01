#pragma once
#include <cstdint>
#include <string>

namespace zonaapple {

struct GTAIOSInfo {
    bool isGTAHost = false;
    bool expectedBuild = false;
    bool filesystemBridgeReady = false;
    bool mappedCoreReady = false;
    bool remotePedBridgeReady = false;
    bool onFootSyncReady = false;
    bool gameplayBridgeReady = false;
    intptr_t aslrSlide = 0;
    std::string executablePath;
    std::string bundleVersion;
    std::string shortVersion;
    std::string diagnostic;
};

class GTAIOSBridge {
public:
    static GTAIOSBridge& shared();
    GTAIOSInfo inspect() const;
    void* resolveExport(const char* symbol) const;

private:
    GTAIOSBridge() = default;
};

} // namespace zonaapple
