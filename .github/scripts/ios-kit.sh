#!/usr/bin/env bash
set -euo pipefail
cd "${GITHUB_WORKSPACE:?}"
source tweaks/yozora/upstream.lock
kit="$PWD/build/ios-kit"
export IOS_BIN="$kit/linux/iphone/bin"
export IOS_SDK="$kit/iPhoneOS16.5.sdk"
if [[ ! -f "$kit/ready" ]]; then
    mkdir -p "$kit"
    archive="$RUNNER_TEMP/ios-toolchain.tar.xz"
    curl --retry 3 -fsSL "$TOOLCHAIN_URL" -o "$archive"
    echo "$TOOLCHAIN_SHA256  $archive" | sha256sum -c -
    tar -xJf "$archive" -C "$kit"
    sdk="$RUNNER_TEMP/sdk"
    git init -q "$sdk"
    git -C "$sdk" sparse-checkout set iPhoneOS16.5.sdk
    git -C "$sdk" fetch -q --filter=blob:none --depth=1 https://github.com/theos/sdks.git "$SDK_REV"
    git -C "$sdk" checkout -q --detach FETCH_HEAD
    test "$(git -C "$sdk" rev-parse HEAD)" = "$SDK_REV"
    mv "$sdk/iPhoneOS16.5.sdk" "$kit/"
    touch "$kit/ready"
fi
"$IOS_BIN/clang" --version
