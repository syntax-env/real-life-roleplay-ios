#include "ZonaAppleEngineContract.h"

#if __has_include(<TargetConditionals.h>)
#include <TargetConditionals.h>
#else
#define TARGET_OS_IOS 0
#endif

#include <dlfcn.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>

using EngineReadyFn = int32_t (*)(void);
using EngineLaunchFn = int32_t (*)(const ZonaAppleEngineLaunchOptions *options);

static EngineReadyFn za_engine_ready() {
    return reinterpret_cast<EngineReadyFn>(dlsym(RTLD_DEFAULT, "zonaapple_engine_is_ready"));
}

static EngineLaunchFn za_engine_launch() {
    return reinterpret_cast<EngineLaunchFn>(dlsym(RTLD_DEFAULT, "zonaapple_engine_launch"));
}

static bool za_non_empty(const char *value) {
    return value != nullptr && value[0] != '\0';
}

extern "C" int32_t zonaapple_runtime_is_ready(void) {
#if !TARGET_OS_IOS
    return 0;
#else
    const auto ready = za_engine_ready();
    const auto launch = za_engine_launch();
    if (ready == nullptr || launch == nullptr) return 0;
    return ready() == 1 ? 1 : 0;
#endif
}

extern "C" int32_t zonaapple_runtime_launch_v2(
    const char *host,
    uint16_t port,
    const char *nickname,
    const char *data_path,
    const char *api_base_url
) {
#if !TARGET_OS_IOS
    return -100;
#else
    const auto launch = za_engine_launch();
    if (zonaapple_runtime_is_ready() != 1 || launch == nullptr) return -10;
    if (!za_non_empty(host) || port == 0 || !za_non_empty(nickname) || !za_non_empty(data_path)) return -11;

    struct stat data_stat {};
    if (stat(data_path, &data_stat) != 0 || !S_ISDIR(data_stat.st_mode)) return -12;

    ZonaAppleEngineLaunchOptions options {};
    options.abi_version = ZONAAPPLE_ENGINE_ABI_VERSION;
    options.host = host;
    options.port = port;
    options.nickname = nickname;
    options.data_path = data_path;
    options.api_base_url = api_base_url;
    options.launcher_bundle_id = "com.reallife.game";
    return launch(&options);
#endif
}
