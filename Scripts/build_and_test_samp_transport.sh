#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOST="${1:-192.168.100.210}"
PORT="${2:-7777}"
NICK="${3:-RealLifeProbe}"
CXX="${CXX:-c++}"
OUT="${TMPDIR:-/tmp}/zonaapple-samp-probe-$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
INJ="$ROOT/NativeRuntimeIOS/Injected"
RAK="$ROOT/LegacyNativeCoreAndroid/jni/vendor/raknet"
FLAGS=(-std=c++17 -pthread -O2 -w -I"$INJ" -I"$INJ/Portability" -I"$RAK" -I"$RAK/SAMP")
SOURCES=(
  BitStream.cpp BitStream_NoTemplate.cpp CheckSum.cpp DataBlockEncryptor.cpp DataCompressor.cpp
  DS_ByteQueue.cpp DS_HuffmanEncodingTree.cpp FileOperations.cpp GetTime.cpp InternalPacketPool.cpp
  LinuxStrings.cpp NetworkTypes.cpp PluginInterface.cpp RakClient.cpp RakNetStatistics.cpp RakPeer.cpp RakSleep.cpp
  Rand.cpp ReliabilityLayer.cpp SHA1.cpp SimpleMutex.cpp SocketLayer.cpp StringCompressor.cpp StringTable.cpp
  SystemAddressList.cpp _findfirst.cpp rijndael.cpp
)
OBJS=()
for src in "${SOURCES[@]}"; do obj="$OUT/${src%.cpp}.o"; "$CXX" "${FLAGS[@]}" -c "$RAK/$src" -o "$obj"; OBJS+=("$obj"); done
for spec in "$INJ/Portability/RPCMap.cpp:RPCMap" "$INJ/Portability/SAMP/samp_auth.cpp:samp_auth" "$INJ/Portability/SAMP/samp_netencr.cpp:samp_netencr" "$INJ/SampIOSSession.cpp:SampIOSSession"; do
  src="${spec%%:*}"; name="${spec##*:}"; obj="$OUT/$name.o"; "$CXX" "${FLAGS[@]}" -c "$src" -o "$obj"; OBJS+=("$obj");
done
"$CXX" "${FLAGS[@]}" "$ROOT/Tools/SampTransportProbe.cpp" "${OBJS[@]}" -o "$OUT/probe"
exec "$OUT/probe" "$HOST" "$PORT" "$NICK"
