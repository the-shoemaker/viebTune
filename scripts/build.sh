#!/bin/zsh
# Builds viebTune and installs it into /Applications.
# Intermediate files live in ~/Library/Caches/viebTune-build, never in this (synced) folder.
#
#   scripts/build.sh            build and install
#   scripts/build.sh --run      ... and launch it
#   scripts/build.sh --clean    remove the build cache
set -euo pipefail

ROOT="${0:A:h:h}"
CACHE="${VIEBTUNE_BUILD_CACHE:-$HOME/Library/Caches/viebTune-build}"
APP="${VIEBTUNE_INSTALL_DIR:-/Applications}/viebTune.app"
export VIEBTUNE_BUILD_CACHE="$CACHE"

if [[ "${1:-}" == "--clean" ]]; then rm -rf "$CACHE"; echo "Removed $CACHE"; exit 0; fi

# SwiftUI macros need the full Xcode, not just the Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  XCODE="$(mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2>/dev/null | head -1)"
  [[ -z "$XCODE" && -d /Applications/Xcode.app ]] && XCODE=/Applications/Xcode.app
  [[ -n "$XCODE" ]] || { echo "✗ Xcode is needed to build"; exit 1; }
  export DEVELOPER_DIR="$XCODE/Contents/Developer"
fi

mkdir -p "$CACHE"
"$ROOT/scripts/build-ffmpeg.sh"

echo "› Compiling"
LOG="$CACHE/build.log"
if ! swift build --package-path "$ROOT" -c release --scratch-path "$CACHE/spm" > "$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u | head -30
  echo "✗ Build failed (full log: $LOG)"
  exit 1
fi

echo "› Assembling"
STAGE="$CACHE/stage/viebTune.app"
rm -rf "$CACHE/stage"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$CACHE/spm/release/viebTune" "$STAGE/Contents/MacOS/viebTune"
strip -x "$STAGE/Contents/MacOS/viebTune" 2>/dev/null || true
# SwiftPM can record the deployment target as the SDK version; macOS then draws an older design.
SDK="$(xcrun --sdk macosx --show-sdk-version)"
vtool -set-build-version macos 26.0 "$SDK" -replace -output "$STAGE/Contents/MacOS/viebTune" "$STAGE/Contents/MacOS/viebTune" 2>/dev/null || true
cp "$ROOT/Resources/Info.plist" "$STAGE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)" "$STAGE/Contents/Info.plist"
# The newest entry of the release notes is the version.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(sed -nE 's/.*Release\(version: "([^"]+)".*/\1/p' "$ROOT/Sources/viebTune/App/Releases.swift" | head -1)" "$STAGE/Contents/Info.plist"
# Icon Composer file → layered Liquid Glass icon, plus an .icns for older places.
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$STAGE/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --target-device mac --output-partial-info-plist "$CACHE/icon.plist" > "$CACHE/icon.log" 2>&1 \
  || { cat "$CACHE/icon.log"; exit 1; }

echo "› Signing"
# A real certificate keeps Keychain access and permissions across rebuilds.
IDENTITY="${VIEBTUNE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | grep -E 'Developer ID Application|Apple Development' | head -1 | awk '{print $2}' || true)}"
codesign --force --sign "${IDENTITY:--}" --options runtime "$STAGE"

# Quit a running copy politely, so it can save the queue.
if pgrep -xq viebTune; then
  osascript -e 'tell application id "app.viebomatics.viebOmatics" to quit' >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -xq viebTune || break; sleep 0.2; done
fi
rm -rf "$APP"
mv "$STAGE" "$APP"
rm -rf "$CACHE/stage"
echo "✓ $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))"
if [[ "${1:-}" == "--run" ]]; then open "$APP"; fi
