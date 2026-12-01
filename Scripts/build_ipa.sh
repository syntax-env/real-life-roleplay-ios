#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${BUILD_MODE:-gta-host}"

# Production mode: GTA and the Zona Apple multiplayer runtime share one process.
if [[ "$MODE" == "gta-host" ]]; then
  exec "$ROOT/Scripts/build_gta_host_ipa.sh"
fi

# Companion mode keeps the standalone SwiftUI launcher useful for API/UI development.
[[ "$MODE" == "companion" ]] || { echo "ERRO: BUILD_MODE deve ser gta-host ou companion." >&2; exit 2; }
cd "$ROOT"
[[ "$(uname -s)" == "Darwin" ]] || { echo "ERRO: IPA precisa ser compilada em macOS com Xcode." >&2; exit 2; }
command -v xcodebuild >/dev/null || { echo "ERRO: xcodebuild não encontrado." >&2; exit 2; }

"$ROOT/Scripts/preflight_ios.sh"
SCHEME="${SCHEME:-ZonaApple}"
CONFIGURATION="${CONFIGURATION:-Release}"
TEAM_ID="${TEAM_ID:-}"
EXPORT_METHOD="${EXPORT_METHOD:-development}"
BUILD_DIR="${BUILD_DIR:-$ROOT/build}"
ARCHIVE_PATH="$BUILD_DIR/ZonaApple.xcarchive"
EXPORT_PATH="$BUILD_DIR/export"
EXPORT_PLIST="$BUILD_DIR/ExportOptions.generated.plist"
mkdir -p "$BUILD_DIR"
rm -rf "$ARCHIVE_PATH" "$EXPORT_PATH"
TEAM_ARGS=()
if [[ -n "$TEAM_ID" ]]; then TEAM_ARGS+=("DEVELOPMENT_TEAM=$TEAM_ID"); fi
cat > "$EXPORT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>${EXPORT_METHOD}</string>
  <key>signingStyle</key><string>automatic</string>
  <key>stripSwiftSymbols</key><true/>
</dict></plist>
PLIST
xcodebuild -project ZonaApple.xcodeproj -scheme "$SCHEME" -configuration "$CONFIGURATION" \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE_PATH" -allowProvisioningUpdates \
  "${TEAM_ARGS[@]}" clean archive
xcodebuild -exportArchive -archivePath "$ARCHIVE_PATH" -exportPath "$EXPORT_PATH" \
  -exportOptionsPlist "$EXPORT_PLIST" -allowProvisioningUpdates
IPA="$(find "$EXPORT_PATH" -maxdepth 1 -type f -name '*.ipa' -print -quit)"
[[ -n "$IPA" ]] || { echo "ERRO: xcodebuild terminou sem gerar IPA." >&2; exit 3; }
cp "$IPA" "$BUILD_DIR/ZonaApple.ipa"
echo "IPA companion gerada: $BUILD_DIR/ZonaApple.ipa"
