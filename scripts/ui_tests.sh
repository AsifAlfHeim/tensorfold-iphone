#!/bin/zsh
# Runs the TensorFold UI tests (UITests/) in the iOS Simulator. No model, no engine library, no signing identity:
# the app is launched with -tfUITesting and a Simulator build links the stand-ins in Sources/Engine/Simulator.
# It needs only the engine's C header, tfqwen4.h (the bridging header includes it).
#   QWEN_REPO  a TensorFold engine checkout with zig-out/ios/tfqwen4.h or tools/ios/tfqwen4.h
#              (not needed once vendor/ios/tfqwen4.h is there, e.g. after scripts/build_ios.sh)
# usage: scripts/ui_tests.sh SIMULATOR [OUT_DIR] [-only-testing:TensorFoldUITests/...]
#   SIMULATOR  a simulator name or UDID; the posture tests need the iPhone Duo simulator (Xcode 27.3, iOS 27.3)
#              and skip on any other.
set -eu
repo=${0:A:h:h}
sim=${1:?usage: scripts/ui_tests.sh SIMULATOR [OUT_DIR] [xcodebuild test options]}
out=${2:-$repo/build/uitests}
shift $(( $# < 2 ? $# : 2 ))
mkdir -p "$repo/vendor/ios" "$out"

if [ ! -f "$repo/vendor/ios/tfqwen4.h" ]; then
  qwen_repo=${QWEN_REPO:?set QWEN_REPO to a TensorFold engine checkout (only its tfqwen4.h is used)}
  for h in "$qwen_repo/zig-out/ios/tfqwen4.h" "$qwen_repo/tools/ios/tfqwen4.h"; do
    if [ -f "$h" ]; then cp "$h" "$repo/vendor/ios/tfqwen4.h"; break; fi
  done
  [ -f "$repo/vendor/ios/tfqwen4.h" ] || { echo "no tfqwen4.h in $qwen_repo" >&2; exit 1; }
fi

case "$sim" in
  *-*-*-*-*) dest="platform=iOS Simulator,id=$sim" ;;
  *) dest="platform=iOS Simulator,name=$sim" ;;
esac

(cd "$repo" && xcodegen generate --quiet)
rm -rf "$out/TensorFold-UITests.xcresult"
xcodebuild test -project "$repo/TensorFold.xcodeproj" -scheme TensorFold -configuration Debug \
  -destination "$dest" -derivedDataPath "$out/dd" -resultBundlePath "$out/TensorFold-UITests.xcresult" "$@"
echo "results and screenshots: $out/TensorFold-UITests.xcresult"
