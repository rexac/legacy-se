#!/usr/bin/env bash
set -euo pipefail
adapter="$GITHUB_WORKSPACE/tweaks/yozora"
source "$adapter/upstream.lock"
base="$RUNNER_TEMP/se-browser"
cc=("$IOS_BIN/clang" -target arm64-apple-ios9.0 -mcpu=apple-a7 -B "$IOS_BIN"
    -isysroot "$IOS_SDK" -mlinker-version=253 -O2 -DNDEBUG)
app="$base/Payload/Browser.app"
mkdir -p "$app/Frameworks"
image=LaunchImage-Portrait-320x568@2x.png
curl -fsSL --retry 3 "https://raw.githubusercontent.com/sqmrak/yozora/$YOZORA_REV/app/launch/$image" -o "$app/$image"
cp "$adapter/tests/SessionCheck.js" "$app/"
sed "s/BUILD_NUMBER/$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT/" "$adapter/tests/Browser.plist" > "$app/Info.plist"
"${cc[@]}" -fobjc-arc -Wl,-sdk_version,16.5 -dynamiclib -install_name @rpath/BrowserUI.dylib \
    "$adapter/tests/"*.m -framework UIKit -framework Foundation -framework WebKit -framework SafariServices \
    -framework CoreFoundation -framework CoreGraphics -o "$app/Frameworks/BrowserUI.dylib"
"$IOS_BIN/ldid" -S "$app/Frameworks/BrowserUI.dylib"
"${cc[@]}" -fobjc-arc -Wl,-sdk_version,16.5 "$adapter/tests/launcher/Main.m" \
    -framework UIKit -framework Foundation -o "$app/Browser"
"$IOS_BIN/ldid" -S"$adapter/tests/Browser.entitlements" "$app/Browser"
(
    cd "$base"
    zip -qr "$GITHUB_WORKSPACE/dist/Browser.ipa" Payload
)
cd "$GITHUB_WORKSPACE/dist"
sha256sum Browser.ipa > Browser.ipa.sha256
