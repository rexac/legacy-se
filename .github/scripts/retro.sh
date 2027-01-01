#!/usr/bin/env bash
set -euo pipefail
cd apps/retro
build="$RUNNER_TEMP/retro-app"
args=(--build-dir "$build" --output "$GITHUB_WORKSPACE/dist")

# The Linux clang distribution omits the iOS compiler-rt support for @available.
mkdir -p "$build"
llvm=https://raw.githubusercontent.com/llvm/llvm-project/llvmorg-18.1.8
curl -fsSL --retry 3 "$llvm/compiler-rt/lib/builtins/os_version_check.c" -o "$build/os_version_check.c"
echo "8ed75fa38482b18f17797c1530739688b6939b7c6495b2ffc1361114b1184c1c  $build/os_version_check.c" | sha256sum -c -
curl -fsSL --retry 3 "$llvm/compiler-rt/LICENSE.TXT" -o "$build/compiler-rt-LICENSE.txt"
python3 tools/build-ipa.py "${args[@]}" --compile-only

if [[ "$RENDERER_CACHED" != true ]]; then
    rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal --target aarch64-apple-ios
    revision=$(sed -n "s/^COMMIT='\([a-f0-9]*\)'$/\1/p" tools/build-native-diagrams.py)
    [[ "$revision" =~ ^[a-f0-9]{40}$ ]]
    source_dir="$RUNNER_TEMP/retro-merman"
    git init -q "$source_dir"
    git -C "$source_dir" fetch --depth 1 https://github.com/Latias94/merman.git "$revision"
    git -C "$source_dir" checkout -q --detach FETCH_HEAD
    SDKROOT="$IOS_SDK" python3 tools/build-native-diagrams.py \
      --source "$source_dir" --build "$RUNNER_TEMP/retro-native"
fi
python3 tools/build-ipa.py "${args[@]}" --package-only
