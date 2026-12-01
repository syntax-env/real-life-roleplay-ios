#pragma once
#include <stdint.h>

// Compatibilidade de include para integrações antigas.
// O contrato oficial atual está em ZonaApple/NativeRuntime/ZonaAppleEngineContract.h.
#include "../ZonaApple/NativeRuntime/ZonaAppleEngineContract.h"

#ifdef __cplusplus
extern "C" {
#endif

// Adapter compilado no launcher. Retorna 1 somente quando o engine real está pronto.
int32_t zonaapple_runtime_is_ready(void);

// ABI v2 do adapter: host, porta, nickname, data e URL da API.
int32_t zonaapple_runtime_launch_v2(
    const char *host,
    uint16_t port,
    const char *nickname,
    const char *data_path,
    const char *api_base_url
);

#ifdef __cplusplus
}
#endif
