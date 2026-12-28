#!/bin/zsh
# Builds viebTune for iPhone and iPad. Needs xcodegen (brew install xcodegen).
#
#   scripts/build-ios.sh                    for the simulator
#   scripts/build-ios.sh --install [name]   for a connected iPhone (its name or id), and installs it there
#   scripts/build-ios.sh --archive          for the App Store: an archive for Xcode's Organizer. Uploads nothing.
#
# Signing uses the team of your Apple Development certificate, or DEVELOPMENT_TEAM.
set -euo pipefail

export VIEBTUNE_ROOT="${0:A:h:h}"
export VIEBTUNE_BUILD_CACHE="${VIEBTUNE_BUILD_CACHE:-$HOME/Library/Caches/viebTune-build}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
OUT="$VIEBTUNE_BUILD_CACHE/ios"
if [[ "${1:-}" != "--archive" && -f "$VIEBTUNE_ROOT/scripts/local.env" ]]; then source "$VIEBTUNE_ROOT/scripts/local.env"; fi
export VIEBTUNE_BUNDLE_ID="${VIEBTUNE_BUNDLE_ID:-ch.nsbmedia.viebtune}"
mkdir -p "$OUT"

MODE="${1:-}"; CONFIG=Debug
[[ "$MODE" == "--archive" ]] && CONFIG=Release
if [[ "$MODE" == "--install" || "$MODE" == "--archive" ]]; then PLATFORM=iphoneos; else PLATFORM=iphonesimulator; fi
"$VIEBTUNE_ROOT/scripts/build-ffmpeg.sh" "$PLATFORM"
xcodegen generate --quiet --spec "$VIEBTUNE_ROOT/ios/project.yml" --project "$OUT" --project-root "$VIEBTUNE_ROOT/ios"

ARGS=(-project "$OUT/viebTune.xcodeproj" -scheme viebTune -configuration $CONFIG -derivedDataPath "$OUT/derived" -quiet
  # The newest entry of the release notes is the version.
  "MARKETING_VERSION=$(sed -nE 's/.*Release\(version: "([^"]+)".*/\1/p' "$VIEBTUNE_ROOT/Sources/viebTune/App/Releases.swift" | head -1)"
  # Every build counts up, as the App Store wants it.
  "CURRENT_PROJECT_VERSION=$(date -u +%y%m%d.%H%M)")
# Without requests and unofficial lyrics, see README.
[[ "$MODE" == "--archive" || "${VIEBTUNE_STORE:-}" == 1 ]] && ARGS+=("VIEBTUNE_CONDITIONS=STORE")
if [[ "$PLATFORM" == iphoneos ]]; then
  TEAM="${DEVELOPMENT_TEAM:-$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')}"
  [[ -n "$TEAM" ]] || { echo "✗ Set DEVELOPMENT_TEAM to your Apple team id"; exit 1; }
  ARGS+=(-destination "generic/platform=iOS" -allowProvisioningUpdates "DEVELOPMENT_TEAM=$TEAM")
else
  ARGS+=(-destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO)
fi

if [[ "$MODE" == "--archive" ]]; then
  ARCHIVE="$OUT/viebTune.xcarchive"; rm -rf "$ARCHIVE"
  echo "› Archiving for the App Store"
  xcodebuild "${ARGS[@]}" -archivePath "$ARCHIVE" archive > "$OUT/archive.log" 2>&1 || { grep -E "error:" "$OUT/archive.log" | sort -u | head -30; echo "✗ Failed (full log: $OUT/archive.log)"; exit 1; }
  echo "✓ $ARCHIVE"; exit 0
fi

echo "› Building for $PLATFORM"
if ! xcodebuild "${ARGS[@]}" build > "$OUT/build.log" 2>&1; then
  grep -E "error:" "$OUT/build.log" | sort -u | head -30
  echo "✗ Build failed (full log: $OUT/build.log)"
  exit 1
fi
APP="$OUT/derived/Build/Products/Debug-$PLATFORM/viebTune.app"
echo "✓ $APP"
if [[ "$PLATFORM" == iphoneos ]]; then
  DEVICE="${2:-$(xcrun devicectl list devices --hide-headers 2>/dev/null | grep -E "iPhone" | grep -E "physical" | grep -vE "unavailable" | grep -oE "[0-9A-F]{8}-[0-9A-F]{16}" | head -1)}"
  [[ -n "$DEVICE" ]] || { echo "✗ No iPhone connected"; exit 1; }
  xcrun devicectl device install app --device "$DEVICE" "$APP" > "$OUT/install.log" 2>&1 || { tail -5 "$OUT/install.log"; exit 1; }
  echo "✓ Installed"
fi
