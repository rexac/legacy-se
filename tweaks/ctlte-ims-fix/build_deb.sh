#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
for tool in setstatusbar syncprefs; do
    output="build/ctlte_$tool"
    "$IOS_BIN/clang" -target arm64-apple-ios9.0 -B "$IOS_BIN" -isysroot "$IOS_SDK" \
        -mlinker-version=253 -Wl,-sdk_version,16.5 -O2 -fblocks -framework CoreFoundation \
        "src/$tool.c" -o "$output"
    "$IOS_BIN/ldid" -Hsha1 -S "$output"
done
exec python3 tools/build_deb.py "$@"
