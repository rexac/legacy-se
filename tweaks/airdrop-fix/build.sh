#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
"$IOS_BIN/clang" -x objective-c -target arm64-apple-ios9.0 -B "$IOS_BIN" -isysroot "$IOS_SDK" \
    -mlinker-version=253 -Wl,-sdk_version,16.5 -O1 -fobjc-arc -fblocks \
    -dynamiclib -framework Foundation -framework Security \
    -Wl,-U,_MSHookMessageEx -Wl,-U,_MSHookFunction \
    -install_name /Library/MobileSubstrate/DynamicLibraries/airdrop_legacy.dylib \
    src/airdrop_legacy.c -o build/airdrop_legacy.dylib
"$IOS_BIN/ldid" -Hsha1 -S build/airdrop_legacy.dylib
cp src/airdrop_legacy.plist build/airdrop_legacy.plist
