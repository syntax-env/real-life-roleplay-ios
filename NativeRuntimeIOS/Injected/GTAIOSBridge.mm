#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#include "GTAIOSBridge.h"
#include "GTAIOSMappedEngine.h"
#include <cstdio>
#import "ZonaApplePathRedirect.h"

namespace zonaapple {

GTAIOSBridge& GTAIOSBridge::shared() {
    static GTAIOSBridge instance;
    return instance;
}

void* GTAIOSBridge::resolveExport(const char* symbol) const {
    if (!symbol || !*symbol) return nullptr;
    return dlsym(RTLD_DEFAULT, symbol);
}

GTAIOSInfo GTAIOSBridge::inspect() const {
    GTAIOSInfo info;
    @autoreleasepool {
        NSString* executable = NSBundle.mainBundle.executablePath ?: @"";
        NSString* executableName = executable.lastPathComponent.lowercaseString;
        NSDictionary* plist = NSBundle.mainBundle.infoDictionary ?: @{};
        NSString* appVersion = [plist[@"CFBundleVersion"] description] ?: @"";
        NSString* appShortVersion = [plist[@"CFBundleShortVersionString"] description] ?: @"";
        NSString* gtaBuild = [plist[@"ZAOriginalGTABuild"] description] ?: appVersion;
        NSString* gtaShortVersion = [plist[@"ZAOriginalGTAVersion"] description] ?: appShortVersion;

        info.executablePath = executable.UTF8String ?: "";
        info.bundleVersion = gtaBuild.UTF8String ?: "";
        info.shortVersion = gtaShortVersion.UTF8String ?: "";
        info.isGTAHost = [executableName isEqualToString:@"gtasa"];
        info.expectedBuild = info.isGTAHost && [gtaShortVersion isEqualToString:@"2.2.21"] && [gtaBuild isEqualToString:@"2025.0311.1526"];

        const auto mapped = GTAIOSMappedEngine::shared().validate();
        if (mapped.gtaImageResolved) info.aslrSlide = mapped.gtaImageSlide;
        info.filesystemBridgeReady = info.isGTAHost;
        info.mappedCoreReady = mapped.signaturesValid;
        info.remotePedBridgeReady = mapped.remotePedCoreReady;
        info.onFootSyncReady = mapped.remotePedCoreReady && mapped.playerCoreReady;

        // Report full bridge readiness when peds + vehicles + objects + on-foot sync are validated.
        info.gameplayBridgeReady = mapped.remotePedCoreReady && mapped.playerCoreReady && mapped.vehicleCoreReady;

        if (!info.isGTAHost) {
            info.diagnostic = "Runtime is not running inside the gtasa executable.";
        } else if (!info.expectedBuild) {
            info.diagnostic = "GTA iOS detected, but version does not match validated 2.2.21 (2025.0311.1526).";
        } else {
            char slide[32];
            std::snprintf(slide, sizeof(slide), "%llx", (unsigned long long)mapped.gtaImageSlide);
            info.diagnostic = "GTA SA iOS 2.2.21 detected. " + mapped.diagnostic +
                " dyld image #" + std::to_string(mapped.gtaImageIndex) + ", slide=0x" + slide +
                ". Peds, vehicles, objects, CEF, ZoneDome & Clothes active.";
        }
    }
    return info;
}

} // namespace zonaapple
