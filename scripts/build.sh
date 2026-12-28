#!/bin/zsh
# Builds viebTune and installs it into /Applications.
# Intermediate files live in ~/Library/Caches/viebTune-build, never in this (synced) folder.
#
#   scripts/build.sh            build and install
#   scripts/build.sh --run      ... and launch it
#   scripts/build.sh --clean    remove the build cache
#
# VIEBTUNE_DEV=1 adds the pretend servers and checks of DevTools.swift. Never give such a build to anybody.
# VIEBTUNE_INSTALL_DIR, VIEBTUNE_BUILD_CACHE, VIEBTUNE_SIGN_IDENTITY: other places, another certificate.
# VIEBTUNE_BUNDLE_ID: another bundle ID, also from scripts/local.env. Such a copy has data of its own and no updates.
# VIEBTUNE_FEED, VIEBTUNE_BUILD: another address for updates and a build number of your own, to try an update.
set -euo pipefail

ROOT="${0:A:h:h}"
PUBLIC_ID=ch.nsbmedia.viebtune
if [[ -f "$ROOT/scripts/local.env" ]]; then source "$ROOT/scripts/local.env"; fi
ID="${VIEBTUNE_BUNDLE_ID:-$PUBLIC_ID}"
CACHE="${VIEBTUNE_BUILD_CACHE:-$HOME/Library/Caches/viebTune-build}"
APP="${VIEBTUNE_INSTALL_DIR:-/Applications}/viebTune.app"
export VIEBTUNE_BUILD_CACHE="$CACHE"

# A mistyped flag mustn't replace the installed app.
case "${1:-}" in ""|--run|--clean) ;; *) sed -n '2,14p' "$0"; exit 1 ;; esac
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
cp "$ROOT/Resources/Licenses/LGPL-2.1.txt" "$STAGE/Contents/Resources/"
cp -R "$ROOT"/Resources/*.lproj "$STAGE/Contents/Resources/"
PLIST="$STAGE/Contents/Info.plist"
# Every build counts up, whatever it was made from. So a copy built from here never sees an older release as an update.
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${VIEBTUNE_BUILD:-$(date -u +%y%m%d.%H%M)}" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$PLIST"
if [[ -n "${VIEBTUNE_FEED:-}" ]]; then /usr/libexec/PlistBuddy -c "Set :SUFeedURL $VIEBTUNE_FEED" "$PLIST"
elif [[ "$ID" != "$PUBLIC_ID" || "${VIEBTUNE_DEV:-}" == 1 || "${VIEBTUNE_STORE:-}" == 1 ]]; then /usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "$PLIST"; fi
# The newest entry of the release notes is the version.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(sed -nE 's/.*Release\(version: "([^"]+)".*/\1/p' "$ROOT/Sources/viebTune/App/Releases.swift" | head -1)" "$PLIST"
# Icon Composer file → layered Liquid Glass icon, plus an .icns for older places.
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$STAGE/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --target-device mac --output-partial-info-plist "$CACHE/icon.plist" > "$CACHE/icon.log" 2>&1 \
  || { cat "$CACHE/icon.log"; exit 1; }

# Sparkle, for updates. The app has no sandbox, so Sparkle's helpers for that stay out.
if [[ "${VIEBTUNE_STORE:-}" != 1 ]]; then
  SPARKLE="$STAGE/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$STAGE/Contents/Frameworks"
  ditto "$CACHE/spm/release/Sparkle.framework" "$SPARKLE"
  rm -rf "$SPARKLE/Versions/B/XPCServices" "$SPARKLE/XPCServices"
  "$ROOT/scripts/sparkle-words" "$SPARKLE" > /dev/null
  cp "$CACHE/spm/checkouts/Sparkle/LICENSE" "$STAGE/Contents/Resources/Sparkle.txt"
fi

echo "› Signing"
# A real certificate keeps Keychain access and permissions across rebuilds.
IDENTITY="${VIEBTUNE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | grep -E 'Developer ID Application|Apple Development' | head -1 | awk '{print $2}' || true)}"
SIGN=(codesign --force --sign "${IDENTITY:--}" --options runtime)
# From the inside out.
if [[ -n "${SPARKLE:-}" ]]; then for part in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE"; do "${SIGN[@]}" "$part" 2>/dev/null; done; fi
"${SIGN[@]}" "$STAGE"
codesign --verify --deep --strict "$STAGE"

# Quit a running copy politely, so it can save the queue.
RUNNING="$APP/Contents/MacOS/viebTune"
if pgrep -fq "$RUNNING"; then
  osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -fq "$RUNNING" || break; sleep 0.2; done
fi
mkdir -p "${APP:h}"
rm -rf "$APP"
mv "$STAGE" "$APP"
rm -rf "$CACHE/stage"
echo "✓ $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))"
if [[ "${1:-}" == "--run" ]]; then open "$APP"; fi
