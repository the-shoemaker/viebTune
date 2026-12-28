#!/bin/zsh
# Runs the UI tests in a simulator against the pretend servers.
#
#   scripts/test-ios.sh <simulator id> [Class[/test] …]     add --build to only build
set -euo pipefail
export VIEBTUNE_ROOT="${0:A:h:h}"
export VIEBTUNE_BUILD_CACHE="${VIEBTUNE_BUILD_CACHE:-$HOME/Library/Caches/viebTune-build}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
OUT="$VIEBTUNE_BUILD_CACHE/ios"
export VIEBTUNE_BUNDLE_ID="${VIEBTUNE_BUNDLE_ID:-ch.nsbmedia.viebtune}"
DEVICE="${1:?simulator id}"; shift
"$VIEBTUNE_ROOT/scripts/build-ffmpeg.sh" iphonesimulator
xcodegen generate --quiet --spec "$VIEBTUNE_ROOT/ios/project.yml" --project "$OUT" --project-root "$VIEBTUNE_ROOT/ios"
ARGS=(-project "$OUT/viebTune.xcodeproj" -scheme UITests -configuration Debug -derivedDataPath "$OUT/tests" -destination "id=$DEVICE" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO)
if ! xcodebuild "${ARGS[@]}" build-for-testing -quiet > "$OUT/test-build.log" 2>&1; then grep -E "error:" "$OUT/test-build.log" | sort -u | head -30; exit 1; fi
[[ "${1:-}" == "--build" ]] && { echo "✓ Built"; exit 0; }
ONLY=(); for t in "$@"; do ONLY+=("-only-testing:viebTuneUITests/$t"); done
rm -rf "$OUT/result.xcresult"
xcodebuild "${ARGS[@]}" "${ONLY[@]}" -resultBundlePath "$OUT/result.xcresult" test-without-building > "$OUT/test.log" 2>&1 && RESULT=0 || RESULT=$?
grep -E "^RESULT|error:|Test Case .*(passed|failed)|Executed" "$OUT/test.log" | sort -u -k1,1000 | head -80
exit $RESULT
