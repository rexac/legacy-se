#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
output=$1
minimum_os=${2:-10.0}
case "$minimum_os" in 9.0|10.0) ;; *) exit 2 ;; esac
runner_build=10
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Payload/LegacySE-Runner.app"
tests="$app/PlugIns/LegacySE.xctest"
mkdir -p "$tests" "$output"

xcrun --sdk iphoneos clang -target "arm64-apple-ios$minimum_os" -Os -Wall -Wextra -Werror \
    -Wl,-no_fixup_chains -framework CoreFoundation IOKit.tbd SpringBoardServices.tbd Tap.c -o "$output/se-tap"
codesign --force --sign - --timestamp=none --digest-algorithm=sha1,sha256 \
    --entitlements Tap.entitlements "$output/se-tap"
codesign --verify "$output/se-tap"
codesign -d --entitlements - --xml "$output/se-tap" > "$scratch/tap.plist"
python3 - "$scratch/tap.plist" <<'PY'
import plistlib, sys
from pathlib import Path
if plistlib.loads(Path(sys.argv[1]).read_bytes()) != plistlib.loads(Path("Tap.entitlements").read_bytes()):
    raise SystemExit("The signed tap tool needs the HID dispatch entitlement.")
PY

write_info() {
    local path=$1 name=$2 identifier=$3 type=$4
    cat > "$path/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>$type</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>$runner_build</string>
<key>MinimumOSVersion</key><string>$minimum_os</string>
<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
</dict></plist>
PLIST
    plutil -lint "$path/Info.plist"
}

write_info "$app" LegacySE-Runner com.rexac.legacy-se.uitests.xctrunner APPL
write_info "$tests" LegacySE com.rexac.legacy-se.uitests BNDL
plutil -insert UIFileSharingEnabled -bool true "$app/Info.plist"

# Link against the XCTest installation on the paired device's developer disk.
flags=(-target "arm64-apple-ios$minimum_os" -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)"
       -fobjc-arc -Wall -Wextra -Werror -framework Foundation -framework UIKit -framework CoreGraphics
       -Wl,-no_fixup_chains -Wl,-rpath,/Developer/Library/Frameworks XCTest.tbd)
xcrun --sdk iphoneos clang "${flags[@]}" Runner.m -o "$app/LegacySE-Runner"
xcrun --sdk iphoneos clang "${flags[@]}" -bundle Interaction.m -o "$tests/LegacySE"
for binary in "$app/LegacySE-Runner" "$tests/LegacySE"; do
    test "$(xcrun lipo -archs "$binary")" = arm64
    xcrun otool -L "$binary" | grep -F '@rpath/XCTest.framework/XCTest'
    xcrun vtool -show-build "$binary" | awk -v minimum="$minimum_os" '$1 ~ /^(version|minos)$/ && $2 == minimum {found=1} END {exit !found}'
done
codesign --force --sign - --timestamp=none --digest-algorithm=sha1,sha256 "$tests"
codesign --force --sign - --timestamp=none --digest-algorithm=sha1,sha256 --entitlements Runner.entitlements "$app"
codesign --verify --deep "$app"
codesign -d --entitlements - --xml "$app" > "$scratch/signed.plist"
test "$(plutil -extract get-task-allow raw "$scratch/signed.plist")" = true
cd "$scratch"
zip -qr "$output/LegacySE-Runner.ipa" Payload
cd "$output"
shasum -a 256 LegacySE-Runner.ipa > LegacySE-Runner.ipa.sha256
shasum -a 256 se-tap > se-tap.sha256
