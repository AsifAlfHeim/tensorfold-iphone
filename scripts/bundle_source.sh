#!/bin/bash
# Put the app's source and build files in the product before signing.
set -euo pipefail
cd "$SRCROOT"

archive="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/TF-Duo-Source.tar.gz"
temporary_archive=$(mktemp "${archive}.XXXXXX")
trap 'rm -f "$temporary_archive"' EXIT

# The source export is itself buildable, including when unpacked outside Git.
# The engine pin identifies the separately maintained engine dependency.
{
    printf '%s\0' project.yml Package.swift ENGINE_PINS.json LICENSE TRADEMARKS.md README.md \
        Resources/Info.plist Resources/TensorFold.entitlements \
        Resources/TensorFold-Bridging-Header.h Resources/PrivacyInfo.xcprivacy \
        Resources/Assets.xcassets Resources/Acknowledgements \
        tools/make_icon.py scripts/manifest_specs
    find Packages -name .build -prune -o -type f -name '*.swift' -print0
    find Sources Tests Tools -type f \( -name '*.swift' -o -name '*.c' -o -name '*.h' \) -print0
    if [[ -d UITests ]]; then
        find UITests -type f \( -name '*.swift' -o -name 'README.md' \) -print0
    fi
    find scripts -maxdepth 1 -type f \( -name '*.sh' -o -name '*.py' \) -print0
    find Resources/Models -type f -name '*.manifest.json' -print0
} | tar --null -T - -czf "$temporary_archive"
chmod 644 "$temporary_archive"
mv -f "$temporary_archive" "$archive"
