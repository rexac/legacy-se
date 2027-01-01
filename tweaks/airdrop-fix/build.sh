#!/bin/sh
set -e
cd "$(dirname "$0")"
SDK=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk
CLANG=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang
LDID=${LDID:-ldid}
if [ -x "$HOME/Legacy-iOS-Kit/bin/macos/ldid" ]; then
  LDID="$HOME/Legacy-iOS-Kit/bin/macos/ldid"
fi
mkdir -p build
$CLANG -x objective-c -target arm64-apple-ios9.0 -isysroot "$SDK" -miphoneos-version-min=9.0 -O1 -fobjc-arc -fblocks \
  -dynamiclib -framework Foundation -framework Security \
  -Wl,-U,_MSHookMessageEx -Wl,-U,_MSHookFunction \
  src/airdrop_legacy.c -o build/airdrop_legacy.dylib
$LDID -Hsha1 -S build/airdrop_legacy.dylib
cp src/airdrop_legacy.plist build/airdrop_legacy.plist
ls -la build
