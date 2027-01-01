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
mkdir -p dist

package() (
    cd "tweaks/$1"
    mkdir -p build
    case "$1" in
        ctlte-ims-fix)
            bash build_deb.sh
            package_id=com.ctlte.imsfix
            payload=usr/share/ctlte_ims_fix
            binaries=(ctlte_setstatusbar ctlte_syncprefs)
            ;;
        airdrop-fix)
            bash build.sh
            python3 tools/make_deb.py
            package_id=com.airdroplegacy.fix
            payload=Library/MobileSubstrate/DynamicLibraries
            binaries=(airdrop_legacy.dylib)
            ;;
        *) exit 2 ;;
    esac
    files=(dist/*.deb)
    test "${#files[@]}" = 1
    deb=${files[0]}
    test "$(dpkg-deb -f "$deb" Package)" = "$package_id"
    test "$(dpkg-deb -f "$deb" Architecture)" = iphoneos-arm
    dpkg-deb -R "$deb" build/check
    for script in build/check/DEBIAN/post*; do
        test -x "$script"
        sh -n "$script"
    done
    for name in "${binaries[@]}"; do
        binary="build/check/$payload/$name"
        cmp "build/$name" "$binary"
        file "$binary" | grep 'Mach-O.*arm64'
        "$IOS_BIN/otool" -l "$binary" > build/load-commands
        grep -q LC_CODE_SIGNATURE build/load-commands
        grep -A3 LC_VERSION_MIN_IPHONEOS build/load-commands | grep -E 'version 9\.0(\.0)?$'
    done
    cp "$deb" "$GITHUB_WORKSPACE/dist/$1.deb"
    cd "$GITHUB_WORKSPACE/dist"
    sha256sum "$1.deb" | tee "$1.deb.sha256" >> "$GITHUB_STEP_SUMMARY"
    cat "$1.deb.sha256"
)

if [[ "$COMPONENT" == both ]]; then
    package ctlte-ims-fix
    package airdrop-fix
else
    package "$COMPONENT"
fi
