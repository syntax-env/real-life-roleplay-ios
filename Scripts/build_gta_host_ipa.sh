#!/usr/bin/env bash
set -euo pipefail

# Builds Zona Apple as a GTA-SA-iOS-hosted IPA.
# The GTA app is NEVER downloaded or shipped by this repository: provide your own extracted .app.
# Example:
#   GTA_APP_PATH=/path/to/gtasa.app \
#   SIGNING_IDENTITY='Apple Development: Name (TEAMID)' \
#   MOBILEPROVISION=/path/to/ZonaApple.mobileprovision \
#   ./Scripts/build_gta_host_ipa.sh
#
# Ad-hoc (only for environments that accept ad-hoc signatures, e.g. certain sideload/jailbroken setups):
#   GTA_APP_PATH=/path/to/gtasa.app SIGNING_IDENTITY=- ./Scripts/build_gta_host_ipa.sh

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GTA_APP_PATH="${GTA_APP_PATH:-}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
MOBILEPROVISION="${MOBILEPROVISION:-}"
OUT_DIR="${OUT_DIR:-$ROOT/build-gta-host}"
BUNDLE_ID="${BUNDLE_ID:-com.reallife.game}"
APP_NAME="${APP_NAME:-Real Life Roleplay}"
IPA_NAME="${IPA_NAME:-RealLifeRoleplay.ipa}"
VERSION_NAME="${VERSION_NAME:-0.9.2}"
VERSION_CODE="${VERSION_CODE:-11}"
SERVER_HOST="${SERVER_HOST:-192.168.100.210}"
SERVER_PORT="${SERVER_PORT:-7777}"
API_BASE_URL="${API_BASE_URL:-http://192.168.100.210:3332}"
SLIM_IPA="${SLIM_IPA:-1}"
EXPECTED_GTA_SHA256="6b91787eb204849a47bbbec5c04b6ebdf02668fb3a856c6b1c70391761323417"
DYLIB_NAME="libZonaAppleRuntime.dylib"
DYLIB_LOAD="@executable_path/Frameworks/$DYLIB_NAME"

fail(){ echo "[ERRO] $*" >&2; exit 1; }
info(){ echo "[Zona Apple] $*"; }

[[ "$(uname -s)" == "Darwin" ]] || fail "O build/assinatura normal de IPA exige macOS com Xcode. Use a VPS Linux para API/data, não para xcodebuild/codesign."
command -v xcrun >/dev/null || fail "xcrun não encontrado. Instale/seleciona o Xcode."
command -v codesign >/dev/null || fail "codesign não encontrado."
[[ -n "$GTA_APP_PATH" && -d "$GTA_APP_PATH" ]] || fail "Defina GTA_APP_PATH para o .app GTA SA iOS extraído que você possui."
[[ -f "$GTA_APP_PATH/gtasa" ]] || fail "Não encontrei o executável gtasa em GTA_APP_PATH."
[[ -f "$GTA_APP_PATH/Info.plist" ]] || fail "Info.plist ausente no GTA_APP_PATH."
[[ -n "$SIGNING_IDENTITY" ]] || fail "Defina SIGNING_IDENTITY. Use '-' somente se seu método de instalação aceitar assinatura ad-hoc."

ARCH="$(file "$GTA_APP_PATH/gtasa")"
[[ "$ARCH" == *"Mach-O 64-bit"* && "$ARCH" == *"arm64"* ]] || fail "gtasa não é Mach-O 64-bit arm64."
GTA_SHA="$(shasum -a 256 "$GTA_APP_PATH/gtasa" | awk '{print $1}')"
if [[ "$GTA_SHA" != "$EXPECTED_GTA_SHA256" && "${ALLOW_UNVERIFIED_GTA:-0}" != "1" ]]; then
  fail "Build GTA diferente da validada. SHA256=$GTA_SHA. Use ALLOW_UNVERIFIED_GTA=1 só para testes; hooks futuros dependem da build exata."
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANGXX="$(xcrun --sdk iphoneos --find clang++)"
PLISTBUDDY=/usr/libexec/PlistBuddy
[[ -x "$PLISTBUDDY" ]] || fail "PlistBuddy não encontrado."

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/Payload"
APP="$OUT_DIR/Payload/RealLifeRoleplay.app"
cp -a "$GTA_APP_PATH" "$APP"
rm -rf "$APP/_CodeSignature" "$APP/SC_Info" "$APP/embedded.mobileprovision"
if [[ "$SLIM_IPA" == "1" ]]; then
  info "SLIM_IPA=1: removendo assets pesados (audio/texdb/anim/data/models/text/textures) para download automático via API"
  rm -rf "$APP/audio" "$APP/texdb" "$APP/anim" "$APP/data" "$APP/models" "$APP/text" "$APP/textures"
fi
mkdir -p "$APP/Frameworks" "$OUT_DIR/obj"

info "Configurando bundle $BUNDLE_ID"
set_plist(){
  local key="$1" type="$2" value="$3"
  "$PLISTBUDDY" -c "Set :$key $value" "$APP/Info.plist" 2>/dev/null || "$PLISTBUDDY" -c "Add :$key $type $value" "$APP/Info.plist"
}
set_plist CFBundleIdentifier string "$BUNDLE_ID"
set_plist CFBundleDisplayName string "$APP_NAME"
set_plist CFBundleName string "$APP_NAME"
set_plist CFBundleShortVersionString string "$VERSION_NAME"
set_plist CFBundleVersion string "$VERSION_CODE"
set_plist ZAOriginalGTAVersion string "2.2.21"
set_plist ZAOriginalGTABuild string "2025.0311.1526"
set_plist ZARuntimeMode string "gta-ios-host-injection-v2"

python3 - "$APP/Info.plist" "$BUNDLE_ID" "$SLIM_IPA" <<'PY'
import plistlib,sys
p,bundle,slim=sys.argv[1],sys.argv[2],sys.argv[3]
d=plistlib.load(open(p,'rb'))
scheme={'CFBundleTypeRole':'Viewer','CFBundleURLName':bundle,'CFBundleURLSchemes':['reallifegame']}
d['CFBundleURLTypes']=[scheme]
d['NSLocalNetworkUsageDescription']='Real Life Roleplay uses your local Wi-Fi network to connect to the SA-MP server and download game data.'
d['NSAppTransportSecurity']={'NSAllowsArbitraryLoads':True,'NSAllowsLocalNetworking':True}
if slim == '1':
    sb = d.pop('UIMainStoryboardFile', None)
    d.pop('UIMainStoryboardFile~ipad', None)
    if sb:
        d['ZAOriginalMainStoryboard'] = sb
    d['ZASlimIPA'] = True
with open(p,'wb') as f: plistlib.dump(d,f,fmt=plistlib.FMT_BINARY)
PY

cat > "$APP/ZonaAppleRuntime.json" <<JSON
{
  "api_base_url": "$API_BASE_URL",
  "server_host": "$SERVER_HOST",
  "server_port": $SERVER_PORT,
  "samp_version": "0.3.7-R4",
  "runtime_version": "$VERSION_NAME",
  "runtime_build": $VERSION_CODE
}
JSON

# Reuse the Zona Apple icon set already present in the launcher source.
ICONS="$ROOT/ZonaApple/Resources/Assets.xcassets/AppIcon.appiconset"
copy_icon(){ [[ -f "$ICONS/$1" ]] && cp "$ICONS/$1" "$APP/$2"; }
copy_icon icon-ios-marketing-1024x1024@1x.png AppIcon1024x1024.png
copy_icon icon-iphone-20x20@2x.png AppIcon20x20@2x.png
copy_icon icon-ipad-20x20@2x.png 'AppIcon20x20@2x~ipad.png'
copy_icon icon-iphone-20x20@3x.png AppIcon20x20@3x.png
copy_icon icon-ipad-20x20@1x.png 'AppIcon20x20~ipad.png'
copy_icon icon-iphone-29x29@2x.png AppIcon29x29@2x.png
copy_icon icon-ipad-29x29@2x.png 'AppIcon29x29@2x~ipad.png'
copy_icon icon-iphone-29x29@3x.png AppIcon29x29@3x.png
copy_icon icon-ipad-29x29@1x.png 'AppIcon29x29~ipad.png'
copy_icon icon-iphone-40x40@2x.png AppIcon40x40@2x.png
copy_icon icon-ipad-40x40@2x.png 'AppIcon40x40@2x~ipad.png'
copy_icon icon-iphone-40x40@3x.png AppIcon40x40@3x.png
copy_icon icon-ipad-40x40@1x.png 'AppIcon40x40~ipad.png'
copy_icon icon-iphone-60x60@2x.png AppIcon60x60@2x.png
copy_icon icon-iphone-60x60@3x.png AppIcon60x60@3x.png
copy_icon icon-ipad-76x76@2x.png 'AppIcon76x76@2x~ipad.png'
copy_icon icon-ipad-76x76@1x.png 'AppIcon76x76~ipad.png'
copy_icon icon-ipad-83_5x83_5@2x.png 'AppIcon83.5x83.5@2x~ipad.png'

INJ="$ROOT/NativeRuntimeIOS/Injected"
RAK="$ROOT/LegacyNativeCoreAndroid/jni/vendor/raknet"
[[ -d "$RAK" ]] || fail "LegacyNativeCoreAndroid/jni/vendor/raknet não encontrado. Aplique o patch sobre a source completa."

COMMON_FLAGS=(
  -arch arm64 -isysroot "$SDK" -miphoneos-version-min=13.0 -std=c++17 -O2 -fvisibility=hidden
  -Wno-register -Wno-write-strings -Wno-deprecated-declarations
  -I"$INJ" -I"$INJ/Portability" -I"$RAK" -I"$RAK/SAMP"
)
RAK_SOURCES=(
  BitStream.cpp BitStream_NoTemplate.cpp CheckSum.cpp DataBlockEncryptor.cpp DataCompressor.cpp
  DS_ByteQueue.cpp DS_HuffmanEncodingTree.cpp FileOperations.cpp GetTime.cpp InternalPacketPool.cpp
  LinuxStrings.cpp NetworkTypes.cpp PluginInterface.cpp RakClient.cpp RakNetStatistics.cpp RakPeer.cpp
  RakSleep.cpp Rand.cpp ReliabilityLayer.cpp SHA1.cpp SimpleMutex.cpp SocketLayer.cpp StringCompressor.cpp
  StringTable.cpp SystemAddressList.cpp _findfirst.cpp rijndael.cpp
)
OBJECTS=()
for src in "${RAK_SOURCES[@]}"; do
  obj="$OUT_DIR/obj/${src%.cpp}.o"
  "$CLANGXX" "${COMMON_FLAGS[@]}" -c "$RAK/$src" -o "$obj"
  OBJECTS+=("$obj")
done
for spec in \
  "$INJ/Portability/RPCMap.cpp:RPCMap" \
  "$INJ/Portability/SAMP/samp_auth.cpp:samp_auth" \
  "$INJ/Portability/SAMP/samp_netencr.cpp:samp_netencr" \
  "$INJ/OmpCefCrypto.cpp:OmpCefCrypto" \
  "$INJ/OmpCefKcp.cpp:OmpCefKcp" \
  "$INJ/SampIOSSession.cpp:SampIOSSession"; do
  src="${spec%%:*}"; name="${spec##*:}"; obj="$OUT_DIR/obj/$name.o"
  "$CLANGXX" "${COMMON_FLAGS[@]}" -c "$src" -o "$obj"
  OBJECTS+=("$obj")
done

for spec in \
  "$INJ/GTAIOSStaticHooks.mm:GTAIOSStaticHooks" \
  "$INJ/GTAIOSMappedEngine.mm:GTAIOSMappedEngine" \
  "$INJ/GTAIOSBridge.mm:GTAIOSBridge" \
  "$INJ/RealLifeCefOverlay.mm:RealLifeCefOverlay" \
  "$INJ/OmpCefClient.mm:OmpCefClient" \
  "$INJ/RealLifeFlutterBridge.mm:RealLifeFlutterBridge" \
  "$INJ/ZonaApplePathRedirect.mm:ZonaApplePathRedirect" \
  "$INJ/ZonaAppleDataSync.mm:ZonaAppleDataSync" \
  "$INJ/ZonaAppleInjectedRuntime.mm:ZonaAppleInjectedRuntime"; do
  src="${spec%%:*}"; name="${spec##*:}"; obj="$OUT_DIR/obj/$name.o"
  "$CLANGXX" "${COMMON_FLAGS[@]}" -fobjc-arc -c "$src" -o "$obj"
  OBJECTS+=("$obj")
done

info "Linkando runtime arm64"
"$CLANGXX" -arch arm64 -isysroot "$SDK" -miphoneos-version-min=13.0 -dynamiclib \
  -Wl,-install_name,@rpath/$DYLIB_NAME -Wl,-dead_strip \
  "${OBJECTS[@]}" -lz -framework Foundation -framework UIKit -framework WebKit -framework CoreGraphics -framework QuartzCore -framework Security -framework SystemConfiguration \
  -o "$APP/Frameworks/$DYLIB_NAME"

if [[ -n "${FLUTTER_FRAMEWORKS_DIR:-}" && -d "$FLUTTER_FRAMEWORKS_DIR" ]]; then
  if [[ -d "$APP/Frameworks/RockstarMobile.framework" && "${FORCE_REPLACE_ROCKSTAR_FLUTTER:-0}" != "1" ]]; then
    info "Preservando Flutter.framework/App.framework originais exigidos por RockstarMobile.framework (usando UIKit + WKWebView nativos para Real Life overlay)"
  else
    info "Bundling Real Life Flutter UI frameworks from $FLUTTER_FRAMEWORKS_DIR"
    copied_flutter_fw=0
    # Support both Flutter 3.x (*.xcframework/ios-arm64/*.framework) and direct *.framework outputs
    for xcfw in "$FLUTTER_FRAMEWORKS_DIR"/*.xcframework; do
      [[ -d "$xcfw" ]] || continue
      for fw in "$xcfw"/ios-arm64/*.framework "$xcfw"/ios-arm64_armv7/*.framework; do
        [[ -d "$fw" ]] || continue
        fw_name="$(basename "$fw")"
        info "  Bundling $fw_name (from $(basename "$xcfw"))"
        rm -rf "$APP/Frameworks/$fw_name"
        cp -a "$fw" "$APP/Frameworks/$fw_name"
        copied_flutter_fw=$((copied_flutter_fw + 1))
      done
    done
    for fw in "$FLUTTER_FRAMEWORKS_DIR"/*.framework; do
      [[ -d "$fw" ]] || continue
      fw_name="$(basename "$fw")"
      info "  Bundling $fw_name"
      rm -rf "$APP/Frameworks/$fw_name"
      cp -a "$fw" "$APP/Frameworks/$fw_name"
      copied_flutter_fw=$((copied_flutter_fw + 1))
    done
    [[ "$copied_flutter_fw" -gt 0 && -d "$APP/Frameworks/App.framework" ]] || fail "FLUTTER_FRAMEWORKS_DIR set but App.framework not found in $FLUTTER_FRAMEWORKS_DIR"
    touch "$APP/RLFlutterEnabled.flag"
    set_plist RLEnableFlutterUI bool true
  fi
fi

if [[ "${ENABLE_STATIC_HOOKS:-1}" == "1" && -f "$ROOT/NativeRuntimeIOS/GTAStaticHooks-2.2.21.json" ]]; then
  info "Aplicando static W^X ARM64 hooks (RLHK) no gtasa para ESign"
  python3 "$ROOT/Scripts/macho_static_hooks.py" "$APP/gtasa" "$ROOT/NativeRuntimeIOS/GTAStaticHooks-2.2.21.json"
fi

info "Injetando LC_LOAD_DYLIB no gtasa"
python3 "$ROOT/Scripts/macho_add_dylib.py" "$APP/gtasa" "$DYLIB_LOAD"

# The proprietary app's original signature/entitlements cannot be reused with com.reallife.game.
ENTITLEMENTS="$OUT_DIR/ZonaApple.entitlements"
if [[ -n "$MOBILEPROVISION" ]]; then
  [[ -f "$MOBILEPROVISION" ]] || fail "MOBILEPROVISION não encontrado: $MOBILEPROVISION"
  cp "$MOBILEPROVISION" "$APP/embedded.mobileprovision"
  security cms -D -i "$MOBILEPROVISION" > "$OUT_DIR/profile.plist"
  python3 - "$OUT_DIR/profile.plist" "$ENTITLEMENTS" "$BUNDLE_ID" <<'PY'
import plistlib,sys
profile,out,bundle=sys.argv[1:]
p=plistlib.load(open(profile,'rb'))
e=dict(p.get('Entitlements',{}))
app=e.get('application-identifier') or e.get('com.apple.application-identifier') or ''
prefix=app.split('.',1)[0] if '.' in app else (p.get('ApplicationIdentifierPrefix') or [''])[0]
allowed=app.split('.',1)[1] if '.' in app else ''
if allowed and allowed != '*' and allowed != bundle:
    raise SystemExit(f'Provisioning profile é para {allowed}, não para {bundle}')
if prefix:
    e['application-identifier']=prefix+'.'+bundle
    if 'com.apple.application-identifier' in e: e['com.apple.application-identifier']=prefix+'.'+bundle
team=e.get('com.apple.developer.team-identifier') or (p.get('TeamIdentifier') or [''])[0]
if team: e['com.apple.developer.team-identifier']=team
# Remove Rockstar-only groups/capabilities that will not exist in a Zona Apple profile.
for k in list(e):
    if k in ('keychain-access-groups','com.apple.security.application-groups','com.apple.developer.ubiquity-kvstore-identifier'):
        e.pop(k,None)
with open(out,'wb') as f: plistlib.dump(e,f)
PY
else
  cat > "$ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>get-task-allow</key><true/></dict></plist>
PLIST
  [[ "$SIGNING_IDENTITY" == "-" ]] || fail "Para instalação normal em iPhone, informe MOBILEPROVISION compatível com $BUNDLE_ID."
fi

info "Reassinando frameworks e runtime"
# Sign nested code from the inside out.
find "$APP/Frameworks" -type f -print0 | while IFS= read -r -d '' bin; do
  if file "$bin" | grep -q 'Mach-O'; then codesign --force --sign "$SIGNING_IDENTITY" --timestamp=none "$bin"; fi
done
find "$APP/Frameworks" -depth -type d -name '*.framework' -print0 | while IFS= read -r -d '' fw; do
  codesign --force --sign "$SIGNING_IDENTITY" --timestamp=none "$fw"
done
codesign --force --sign "$SIGNING_IDENTITY" --entitlements "$ENTITLEMENTS" --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

info "Building IPA"
(
  cd "$OUT_DIR"
  /usr/bin/zip -qry "$IPA_NAME" Payload
)
shasum -a 256 "$OUT_DIR/$IPA_NAME" | tee "$OUT_DIR/$IPA_NAME.sha256"
info "Done: $OUT_DIR/$IPA_NAME"
info "Bundle: $BUNDLE_ID | Server: $SERVER_HOST:$SERVER_PORT | API: $API_BASE_URL"
