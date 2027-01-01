#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
output=$1
minimum_os=${2:-10.0}
case "$minimum_os" in 9.0|10.0) ;; *) exit 2 ;; esac
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Payload/LegacySE-Runner.app"
tests="$app/PlugIns/LegacySE.xctest"
mkdir -p "$tests" "$output"

cc=("$IOS_BIN/clang" -target "arm64-apple-ios$minimum_os" -B "$IOS_BIN"
    -isysroot "$IOS_SDK" -mlinker-version=253 -Wl,-sdk_version,16.5 -Os -Wall -Wextra -Werror)
"${cc[@]}" -framework CoreFoundation IOKit.tbd SpringBoardServices.tbd Tap.c -o "$output/se-tap"

python3 - "$app" "$tests" "$minimum_os" <<'PY'
from pathlib import Path
import plistlib
import sys

app, tests, minimum_os = sys.argv[1:]
for folder, name, kind, suffix in [(app, 'LegacySE-Runner', 'APPL', '.xctrunner'),
                                    (tests, 'LegacySE', 'BNDL', '')]:
    info = {
        'CFBundleIdentifier': 'com.rexac.legacy-se.uitests' + suffix,
        'CFBundleExecutable': name,
        'CFBundleName': name,
        'CFBundlePackageType': kind,
        'CFBundleShortVersionString': '1.0',
        'CFBundleVersion': '10',
        'MinimumOSVersion': minimum_os,
        'CFBundleSupportedPlatforms': ['iPhoneOS'],
        'UIDeviceFamily': [1],
    }
    if folder == app:
        info['UIFileSharingEnabled'] = True
    (Path(folder) / 'Info.plist').write_bytes(plistlib.dumps(info))
PY

# Link against the XCTest installation on the paired device's developer disk.
flags=(-fobjc-arc -framework Foundation -framework UIKit -framework CoreGraphics
       -Wl,-rpath,/Developer/Library/Frameworks XCTest.tbd)
"${cc[@]}" "${flags[@]}" Runner.m -o "$app/LegacySE-Runner"
"${cc[@]}" "${flags[@]}" -bundle Interaction.m -o "$tests/LegacySE"
for binary in "$app/LegacySE-Runner" "$tests/LegacySE"; do
    "$IOS_BIN/otool" -L "$binary" | grep -F '@rpath/XCTest.framework/XCTest'
done

sign=(python3 "$GITHUB_WORKSPACE/.github/scripts/sign-ios.py")
"${sign[@]}" "$output/se-tap" --entitlements Tap.entitlements
"${sign[@]}" "$tests"
"${sign[@]}" "$app" --entitlements Runner.entitlements
for binary in "$app/LegacySE-Runner" "$tests/LegacySE" "$output/se-tap"; do
    "$IOS_BIN/lipo" "$binary" -verify_arch arm64
    "$IOS_BIN/otool" -l "$binary" > "$scratch/load-commands"
    grep -q LC_CODE_SIGNATURE "$scratch/load-commands"
    grep -A3 LC_VERSION_MIN_IPHONEOS "$scratch/load-commands" |
        awk -v minimum="$minimum_os" '$1 == "version" && $2 == minimum {found=1} END {exit !found}'
done

cd "$scratch"
zip -qr "$output/LegacySE-Runner.ipa" Payload
cd "$output"
sha256sum LegacySE-Runner.ipa > LegacySE-Runner.ipa.sha256
sha256sum se-tap > se-tap.sha256
