#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ZonaAppleEngineLaunchOptions {
    uint32_t abi_version;
    const char *host;
    uint16_t port;
    const char *nickname;
    const char *data_path;
    const char *api_base_url;
    const char *launcher_bundle_id;
} ZonaAppleEngineLaunchOptions;

/// ABI do contrato entre o Launcher Zona Apple e um engine GTA SA + SA-MP nativo iOS.
#define ZONAAPPLE_ENGINE_ABI_VERSION 2u

/// Deve retornar 1 somente quando o engine iOS arm64 e todas as dependências estão prontas.
int32_t zonaapple_engine_is_ready(void);

/// Deve iniciar/renderizar o jogo dentro do processo do app e retornar 0 em sucesso.
int32_t zonaapple_engine_launch(const ZonaAppleEngineLaunchOptions *options);

#ifdef __cplusplus
}
#endif
