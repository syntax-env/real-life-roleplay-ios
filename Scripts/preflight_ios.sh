#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

fail(){ printf 'ERRO: %s\n' "$*" >&2; exit 1; }
warn(){ printf 'AVISO: %s\n' "$*" >&2; }
ok(){ printf 'OK: %s\n' "$*"; }

[[ "$(uname -s)" == "Darwin" ]] || fail "o build de iOS exige macOS com Xcode. Use a VPS Linux apenas para API/data."
command -v xcodebuild >/dev/null || fail "xcodebuild não encontrado. Instale/seleciona o Xcode completo."
xcodebuild -version
[[ -f ZonaApple.xcodeproj/project.pbxproj ]] || fail "ZonaApple.xcodeproj não encontrado"
[[ -f ZonaApple/NativeRuntime/ZonaAppleRuntime.mm ]] || fail "adapter do runtime iOS ausente"
[[ -f ZonaApple/NativeRuntime/ZonaAppleEngineContract.h ]] || fail "contrato do engine iOS ausente"

grep -q 'PRODUCT_BUNDLE_IDENTIFIER = com.reallife.game' ZonaApple.xcodeproj/project.pbxproj || fail "incorrect bundle id"
grep -q '192.168.100.210' ZonaApple/Services/SettingsStore.swift || fail "incorrect default IP"
grep -q 'defaultServerPort = 7777' ZonaApple/Services/SettingsStore.swift || fail "incorrect default port"

if find ZonaApple -type f -name '*.so' -print -quit | grep -q .; then
  fail "há .so Android dentro do target iOS; remova essas bibliotecas"
fi

if grep -RIl --include='*.a' --include='*.framework' --include='*.dylib' 'Android' ZonaApple 2>/dev/null | grep -q .; then
  warn "revise bibliotecas nativas adicionadas manualmente para confirmar plataforma iOS"
fi

ok "preflight concluído"

if [[ -n "${GTA_APP_PATH:-}" && -f "${GTA_APP_PATH}/gtasa" ]]; then
  python3 Tools/verify_gta_ios_map.py "${GTA_APP_PATH}/gtasa" || fail "perfil do engine GTA iOS não corresponde à build mapeada"
  echo "[OK] núcleo mapeado do GTA iOS 2.2.21 validado"
fi
