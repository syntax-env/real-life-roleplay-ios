#!/usr/bin/env bash
set -euo pipefail

# Builds Real Life Roleplay iOS Launcher as a GTA-SA-iOS-hosted IPA (ESign / W^X safe).
# The GTA app is NEVER shipped by this repository: provide your own extracted GTA SA 2.2.21 .app.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GTA_APP_PATH="${GTA_APP_PATH:-}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
MOBILEPROVISION="${MOBILEPROVISION:-}"
OUT_DIR="${OUT_DIR:-$ROOT/build-gta-host}"
BUNDLE_ID="${BUNDLE_ID:-com.reallife.game}"
APP_NAME="${APP_NAME:-Real Life Roleplay}"
IPA_NAME="${IPA_NAME:-RealLifeRoleplay.ipa}"
VERSION_NAME="${VERSION_NAME:-2.0.0}"
VERSION_CODE="${VERSION_CODE:-20}"
SERVER_HOST="${SERVER_HOST:-192.168.100.210}"
SERVER_PORT="${SERVER_PORT:-7777}"
API_BASE_URL="${API_BASE_URL:-http://192.168.100.210:3332}"
SLIM_IPA="${SLIM_IPA:-1}"
EXPECTED_GTA_SHA256="6b91787eb204849a47bbbec5c04b6ebdf02668fb3a856c6b1c70391761323417"
FRAMEWORK_NAME="SAMP.framework"
FRAMEWORK_BIN="SAMP"
DYLIB_LOAD="@executable_path/Frameworks/$FRAMEWORK_NAME/$FRAMEWORK_BIN"

fail(){ echo "[ERROR] $*" >&2; exit 1; }
info(){ echo "[Real Life iOS] $*"; }

[[ "$(uname -s)" == "Darwin" ]] || fail "Building and signing an iOS IPA requires macOS with Xcode."
command -v xcrun >/dev/null || fail "xcrun not found."
command -v codesign >/dev/null || fail "codesign not found."
[[ -n "$GTA_APP_PATH" && -d "$GTA_APP_PATH" ]] || fail "Set GTA_APP_PATH to the extracted GTA SA iOS 2.2.21 .app."
[[ -f "$GTA_APP_PATH/gtasa" ]] || fail "gtasa binary not found in GTA_APP_PATH."
[[ -f "$GTA_APP_PATH/Info.plist" ]] || fail "Info.plist missing in GTA_APP_PATH."
[[ -n "$SIGNING_IDENTITY" ]] || fail "Set SIGNING_IDENTITY (use '-' for ad-hoc/ESign builds)."

ARCH="$(file "$GTA_APP_PATH/gtasa")"
[[ "$ARCH" == *"Mach-O 64-bit"* && "$ARCH" == *"arm64"* ]] || fail "gtasa is not a 64-bit arm64 Mach-O binary."
GTA_SHA="$(shasum -a 256 "$GTA_APP_PATH/gtasa" | awk '{print $1}')"
if [[ "$GTA_SHA" != "$EXPECTED_GTA_SHA256" && "${ALLOW_UNVERIFIED_GTA:-0}" != "1" ]]; then
  fail "Unexpected GTA binary SHA256=$GTA_SHA (expected $EXPECTED_GTA_SHA256)."
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANGXX="$(xcrun --sdk iphoneos --find clang++)"
PLISTBUDDY=/usr/libexec/PlistBuddy
[[ -x "$PLISTBUDDY" ]] || fail "PlistBuddy not found."

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/Payload"
APP="$OUT_DIR/Payload/RealLifeRoleplay.app"
cp -a "$GTA_APP_PATH" "$APP"
rm -rf "$APP/_CodeSignature" "$APP/SC_Info" "$APP/embedded.mobileprovision"
if [[ "$SLIM_IPA" == "1" ]]; then
  info "SLIM_IPA=1: stripping heavy base assets (auto-downloaded via API on first launch)"
  rm -rf "$APP/audio" "$APP/texdb" "$APP/anim" "$APP/data" "$APP/models" "$APP/text" "$APP/textures"
fi
FRAMEWORK_DIR="$APP/Frameworks/$FRAMEWORK_NAME"
mkdir -p "$FRAMEWORK_DIR"

FLUTTER_CFLAGS=()
FLUTTER_LDFLAGS=()
if [ -n "${FLUTTER_FRAMEWORKS_DIR:-}" ] && \
   [ -d "$FLUTTER_FRAMEWORKS_DIR/Flutter.xcframework/ios-arm64/Flutter.framework" ] && \
   [ -d "$FLUTTER_FRAMEWORKS_DIR/App.xcframework/ios-arm64/App.framework" ]; then
  info "Embedding Flutter.framework and App.framework into $APP/Frameworks"
  rm -rf "$APP/Frameworks/Flutter.framework" "$APP/Frameworks/App.framework"
  ditto "$FLUTTER_FRAMEWORKS_DIR/Flutter.xcframework/ios-arm64/Flutter.framework" "$APP/Frameworks/Flutter.framework"
  ditto "$FLUTTER_FRAMEWORKS_DIR/App.xcframework/ios-arm64/App.framework" "$APP/Frameworks/App.framework"
  FLUTTER_CFLAGS=(-F "$APP/Frameworks" -DRL_HAS_FLUTTER_HEADERS=1)
  FLUTTER_LDFLAGS=(-F "$APP/Frameworks" -weak_framework Flutter -Wl,-rpath,@executable_path/Frameworks)
fi "$OUT_DIR/obj"

info "Configuring bundle $BUNDLE_ID ($APP_NAME $VERSION_NAME)"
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
set_plist ZARuntimeMode string "reallife-ios-launcher-v2"

python3 - "$APP/Info.plist" "$BUNDLE_ID" "$SLIM_IPA" <<'PY'
import plistlib, sys
p, bundle, slim = sys.argv[1], sys.argv[2], sys.argv[3]
d = plistlib.load(open(p, 'rb'))
d['CFBundleURLTypes'] = [{'CFBundleTypeRole': 'Viewer', 'CFBundleURLName': bundle, 'CFBundleURLSchemes': ['reallifegame']}]
d['NSLocalNetworkUsageDescription'] = 'Real Life Roleplay uses your local Wi-Fi network to connect to the SA-MP server and download game data.'
d['NSMicrophoneUsageDescription'] = 'Real Life Roleplay uses your microphone for in-game SampVoice voice chat.'
d['NSAppTransportSecurity'] = {'NSAllowsArbitraryLoads': True, 'NSAllowsLocalNetworking': True}
d['UIFileSharingEnabled'] = True
d['LSSupportsOpeningDocumentsInPlace'] = True
d['CADisableMinimumFrameDurationOnPhone'] = True
# Override GTA:SA's Assets.car AppIcon by removing CFBundleIconName and pointing
# CFBundleIcons / CFBundleIcons~ipad at our bundled RLAppIcon*.png files.
d.pop('CFBundleIconFile', None)
d.pop('CFBundleIconFiles', None)
d['CFBundleIcons'] = {
    'CFBundlePrimaryIcon': {
        'CFBundleIconFiles': [
            'RLAppIcon20x20',
            'RLAppIcon29x29',
            'RLAppIcon40x40',
            'RLAppIcon60x60',
        ],
        'UIPrerenderedIcon': True,
    }
}
d['CFBundleIcons~ipad'] = {
    'CFBundlePrimaryIcon': {
        'CFBundleIconFiles': [
            'RLAppIcon20x20',
            'RLAppIcon29x29',
            'RLAppIcon40x40',
            'RLAppIcon60x60',
            'RLAppIcon76x76',
            'RLAppIcon83.5x83.5',
        ],
        'UIPrerenderedIcon': True,
    }
}
if slim == '1':
    sb = d.pop('UIMainStoryboardFile', None)
    d.pop('UIMainStoryboardFile~ipad', None)
    if sb:
        d['ZAOriginalMainStoryboard'] = sb
    d['ZASlimIPA'] = True
with open(p, 'wb') as f:
    plistlib.dump(d, f, fmt=plistlib.FMT_BINARY)
PY

cat > "$APP/ZonaAppleRuntime.json" <<JSON
{
  "api_base_url": "$API_BASE_URL",
  "server_host": "$SERVER_HOST",
  "server_port": $SERVER_PORT,
  "samp_version": "0.3.7",
  "runtime_version": "$VERSION_NAME",
  "runtime_build": $VERSION_CODE
}
JSON

info "Bundling Real Life Roleplay launcher assets, fonts, HUD icons & AppIcons"
if [[ -d "$ROOT/Assets/AppIcons" ]]; then
  for f in "$ROOT/Assets/AppIcons"/AppIcon*.png; do
    [[ -f "$f" ]] || continue
    bn="$(basename "$f")"
    cp -f "$f" "$APP/$bn"
    cp -f "$f" "$APP/RL$bn"
  done
fi
mkdir -p "$APP/RLAssets"
for sub in Launcher HUD Fonts SAMP; do
  if [[ -d "$ROOT/Assets/$sub" ]]; then
    cp -a "$ROOT/Assets/$sub" "$APP/RLAssets/$sub"
  fi
done

INJ="$ROOT/NativeRuntimeIOS/Injected"
RAK="$ROOT/NativeRuntimeIOS/Vendor/raknet"
[[ -d "$RAK" ]] || fail "NativeRuntimeIOS/Vendor/raknet not found."

COMMON_FLAGS=(
  -arch arm64 -isysroot "$SDK" -miphoneos-version-min=13.0 -std=c++17 -O2 -fvisibility=hidden
  -Wno-register -Wno-write-strings -Wno-deprecated-declarations
  -I"$INJ" -I"$INJ/Portability" -I"$RAK" -I"$RAK/SAMP"
)
EXTRA_LIBS=()
if [[ -n "${OPUS_DIR:-}" && -f "$OPUS_DIR/lib/libopus.a" ]]; then
  info "Enabling SampVoice Opus codec from $OPUS_DIR"
  COMMON_FLAGS+=(-DRL_HAS_OPUS=1 -I"$OPUS_DIR/include")
  EXTRA_LIBS+=("$OPUS_DIR/lib/libopus.a")
fi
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
  "$INJ/SampVoiceIOS.mm:SampVoiceIOS" \
  "$INJ/RealLifeEffectsIOS.mm:RealLifeEffectsIOS" \
  "$INJ/OutfitSystemIOS.mm:OutfitSystemIOS" \
  "$INJ/PedClothesIOS.mm:PedClothesIOS" \
  "$INJ/WeaponSkinIOS.mm:WeaponSkinIOS" \
  "$INJ/ZonaApplePathRedirect.mm:ZonaApplePathRedirect" \
  "$INJ/ZonaAppleDataSync.mm:ZonaAppleDataSync" \
  "$INJ/SampIOSLauncherUI.mm:SampIOSLauncherUI" \
  "$INJ/ZonaAppleInjectedRuntime.mm:ZonaAppleInjectedRuntime"; do
  src="${spec%%:*}"; name="${spec##*:}"; obj="$OUT_DIR/obj/$name.o"
  "$CLANGXX" "${COMMON_FLAGS[@]}" "${FLUTTER_CFLAGS[@]}" -fobjc-arc -c "$src" -o "$obj"
  OBJECTS+=("$obj")
done

info "Linking arm64 SAMP.framework"
"$CLANGXX" -arch arm64 -isysroot "$SDK" -miphoneos-version-min=13.0 -dynamiclib \
  -Wl,-install_name,@rpath/$FRAMEWORK_NAME/$FRAMEWORK_BIN -Wl,-dead_strip \
  "${OBJECTS[@]}" "${EXTRA_LIBS[@]}" "${FLUTTER_LDFLAGS[@]}" -lz \
  -framework Foundation -framework UIKit -framework WebKit -framework AVFoundation \
  -framework CoreGraphics -framework CoreText -framework QuartzCore \
  -framework Security -framework SystemConfiguration \
  -o "$FRAMEWORK_DIR/$FRAMEWORK_BIN"

cat > "$FRAMEWORK_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>$FRAMEWORK_BIN</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}.samp</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$FRAMEWORK_BIN</string>
  <key>CFBundlePackageType</key>
  <string>FMWK</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION_NAME</string>
  <key>CFBundleVersion</key>
  <string>$VERSION_CODE</string>
  <key>MinimumOSVersion</key>
  <string>13.0</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>iPhoneOS</string>
  </array>
</dict>
</plist>
PLIST

if [[ "${ENABLE_STATIC_HOOKS:-1}" == "1" && -f "$ROOT/NativeRuntimeIOS/GTAStaticHooks-2.2.21.json" ]]; then
  info "Applying W^X-safe static ARM64 trampoline hooks (RLHK) to gtasa"
  python3 "$ROOT/Scripts/macho_static_hooks.py" "$APP/gtasa" "$ROOT/NativeRuntimeIOS/GTAStaticHooks-2.2.21.json"
fi

info "Injecting LC_LOAD_DYLIB into gtasa"
python3 "$ROOT/Scripts/macho_add_dylib.py" "$APP/gtasa" "$DYLIB_LOAD"

ENTITLEMENTS="$OUT_DIR/ZonaApple.entitlements"
if [[ -n "$MOBILEPROVISION" ]]; then
  [[ -f "$MOBILEPROVISION" ]] || fail "MOBILEPROVISION not found: $MOBILEPROVISION"
  cp "$MOBILEPROVISION" "$APP/embedded.mobileprovision"
  security cms -D -i "$MOBILEPROVISION" > "$OUT_DIR/profile.plist"
  python3 - "$OUT_DIR/profile.plist" "$ENTITLEMENTS" "$BUNDLE_ID" <<'PY'
import plistlib, sys
profile, out, bundle = sys.argv[1:]
p = plistlib.load(open(profile, 'rb'))
e = dict(p.get('Entitlements', {}))
app = e.get('application-identifier') or e.get('com.apple.application-identifier') or ''
prefix = app.split('.', 1)[0] if '.' in app else (p.get('ApplicationIdentifierPrefix') or [''])[0]
allowed = app.split('.', 1)[1] if '.' in app else ''
if allowed and allowed != '*' and allowed != bundle:
    raise SystemExit(f'Provisioning profile is for {allowed}, not {bundle}')
if prefix:
    e['application-identifier'] = prefix + '.' + bundle
    if 'com.apple.application-identifier' in e:
        e['com.apple.application-identifier'] = prefix + '.' + bundle
team = e.get('com.apple.developer.team-identifier') or (p.get('TeamIdentifier') or [''])[0]
if team:
    e['com.apple.developer.team-identifier'] = team
for k in list(e):
    if k in ('keychain-access-groups', 'com.apple.security.application-groups', 'com.apple.developer.ubiquity-kvstore-identifier'):
        e.pop(k, None)
with open(out, 'wb') as f:
    plistlib.dump(e, f)
PY
else
  cat > "$ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>get-task-allow</key><true/></dict></plist>
PLIST
  [[ "$SIGNING_IDENTITY" == "-" ]] || fail "Provide MOBILEPROVISION compatible with $BUNDLE_ID for signed device builds."
fi

info "Signing frameworks and app bundle"
find "$APP/Frameworks" -maxdepth 1 -type f -print0 | while IFS= read -r -d '' bin; do
  if file "$bin" | grep -q 'Mach-O'; then codesign --force --sign "$SIGNING_IDENTITY" --timestamp=none "$bin"; fi
done
find "$APP/Frameworks" -depth -type d -name '*.framework' -print0 | while IFS= read -r -d '' fw; do
  codesign --force --sign "$SIGNING_IDENTITY" --timestamp=none "$fw"
done
codesign --force --sign "$SIGNING_IDENTITY" --entitlements "$ENTITLEMENTS" --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

info "Packaging IPA"
(
  cd "$OUT_DIR"
  /usr/bin/zip -qry "$IPA_NAME" Payload
)
shasum -a 256 "$OUT_DIR/$IPA_NAME" | tee "$OUT_DIR/$IPA_NAME.sha256"
info "Done: $OUT_DIR/$IPA_NAME"
info "Bundle: $BUNDLE_ID | Server: $SERVER_HOST:$SERVER_PORT | API: $API_BASE_URL"
