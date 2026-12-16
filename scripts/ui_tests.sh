#!/bin/zsh
# Runs the TensorFold UI tests (UITests/) in the iOS Simulator. No model, no engine library, no signing identity:
# the app is launched with -tfUITesting and a Simulator build links the stand-ins in Sources/Engine/Simulator.
# Simulator builds use the local stub header; no engine checkout or model is needed.
# usage: scripts/ui_tests.sh SIMULATOR [OUT_DIR] [-only-testing:TensorFoldUITests/...]
#   SIMULATOR  a simulator name or UDID; the posture tests need the iPhone Duo simulator (Xcode 27.3, iOS 27.3)
#              and skip on any other.
set -eu
repo=${0:A:h:h}
sim=${1:?usage: scripts/ui_tests.sh SIMULATOR [OUT_DIR] [xcodebuild test options]}
out=${2:-$repo/build/uitests}
shift $(( $# < 2 ? $# : 2 ))
mkdir -p "$out"

case "$sim" in
  *-*-*-*-*) dest="platform=iOS Simulator,id=$sim" ;;
  *) dest="platform=iOS Simulator,name=$sim" ;;
esac

(cd "$repo" && xcodegen generate --quiet)
rm -rf "$out/TensorFold-UITests.xcresult"
xcodebuild test -project "$repo/TensorFold.xcodeproj" -scheme TensorFold -configuration Debug \
  -destination "$dest" -derivedDataPath "$out/dd" -resultBundlePath "$out/TensorFold-UITests.xcresult" "$@"
echo "results and screenshots: $out/TensorFold-UITests.xcresult"
