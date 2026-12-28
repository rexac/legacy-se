#!/usr/bin/env bash
set -euo pipefail

if [[ "$RENDERER_CACHED" != true ]]; then
    export CARGO_HOME="$RUNNER_TEMP/retro-cargo"
    rustup target add --toolchain stable aarch64-apple-ios
    mkdir -p "$CARGO_HOME/bin"
    ln -s "$(rustup which --toolchain stable cargo)" "$CARGO_HOME/bin/cargo"
    revision=$(sed -n "s/^COMMIT='\([a-f0-9]*\)'$/\1/p" tools/build-native-diagrams.py)
    [[ "$revision" =~ ^[a-f0-9]{40}$ ]]
    source_dir="$RUNNER_TEMP/retro-merman"
    git init "$source_dir"
    git -C "$source_dir" fetch --depth 1 https://github.com/Latias94/merman.git "$revision"
    git -C "$source_dir" checkout --detach FETCH_HEAD
    RUSTC="$(rustup which --toolchain stable rustc)" python3 tools/build-native-diagrams.py \
      --source "$source_dir" --build "$RUNNER_TEMP/retro-native"
fi

python3 tools/build-ipa.py --build-dir "$RUNNER_TEMP/retro-app" \
  --output "$RUNNER_TEMP/retro-dist"
cd "$RUNNER_TEMP/retro-dist"
shasum -a 256 -c ./*.ipa.sha256
unzip -t ./*.ipa
