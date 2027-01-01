#!/usr/bin/env bash
set -euo pipefail
: "${GITHUB_WORKSPACE:?Select yozora in Tweaks}"
adapter="$GITHUB_WORKSPACE/tweaks/yozora"
source "$adapter/upstream.lock"
base="$GITHUB_WORKSPACE/build"
kit="$base/kit"
mkdir -p "$kit" "$base/objects"
export YOZORA_TC="$kit/linux/iphone/bin"
export YOZORA_SDK_V64="$kit/iPhoneOS16.5.sdk"
export YOZORA_SDK_V7="$YOZORA_SDK_V64"
export YOZORA_FETCH_JOBS=2 YOZORA_CORE_JOBS=4 YOZORA_SLICES=arm64 YOZORA_BUILD_APP=0 YOZORA_WEB_DEPS_ARCHES=arm64
export YOZORA_CORE_CC=clang-23 YOZORA_CORE_CXX=clang++-23
export YOZORA_CORE_AR=llvm-ar-23 YOZORA_CORE_RANLIB=llvm-ranlib-23
export YOZORA_WEBCORE_IOS_BUILD="$base/yozora/build/core/webcore-ios"

checkout() {
    local repo=$1 rev=$2 directory=$3
    git init -q "$directory"
    git -C "$directory" remote add origin "https://github.com/$repo.git"
    if [[ -n "${4:-}" ]]; then
        git -C "$directory" sparse-checkout set "$4"
    fi
    git -C "$directory" fetch -q --filter=blob:none --depth=1 origin "$rev"
    git -C "$directory" checkout -q --detach FETCH_HEAD
    test "$(git -C "$directory" rev-parse HEAD)" = "$rev"
}

checkout sqmrak/yozora "$YOZORA_REV" "$base/yozora"
cd "$base/yozora"
# Check the document slots against the pinned navigation implementation before cross-compiling.
git apply --include=core/yozora_navigation.c "$adapter/engine/HostNavigation.patch"
cc -c core/yozora_navigation.c -o "$base/navigation.o"
cc -c core/yozora_types.c -o "$base/types.o"
c++ -std=c++20 -Icore -I"$adapter/engine" "$adapter/tests/DocumentHistory.cpp" \
    "$base/navigation.o" "$base/types.o" -o "$base/check-history"
"$base/check-history"
python3 -B "$adapter/scripts/prepare.py"
if [[ ! -f "$kit/ready" ]]; then
    curl --retry 3 -fsSL "$TOOLCHAIN_URL" -o "$base/toolchain.tar.xz"
    echo "$TOOLCHAIN_SHA256  $base/toolchain.tar.xz" | sha256sum -c -
    tar -xJf "$base/toolchain.tar.xz" -C "$kit"
    checkout theos/sdks "$SDK_REV" "$base/sdk" iPhoneOS16.5.sdk
    mv "$base/sdk/iPhoneOS16.5.sdk" "$kit/"
    "$YOZORA_TC/clang" --version
    touch "$kit/ready"
fi
for tool in clang ld ldid strip lipo otool nm; do
    test -x "$YOZORA_TC/$tool" || { echo "Missing iOS tool: $tool" >&2; exit 1; }
done
cc=("$YOZORA_TC/clang" -target arm64-apple-ios9.0 -mcpu=apple-a7 -B "$YOZORA_TC"
    -isysroot "$YOZORA_SDK_V64" -mlinker-version=253 -Icore -Icore/core -Iapp -I"$adapter/engine" -O2 -DNDEBUG)
source "$adapter/scripts/package.sh"
for file in "$adapter"/engine/*.m; do
    "${cc[@]}" -fobjc-arc -c "$file" -o "$base/objects/$(basename "$file").o"
done
git apply "$adapter/engine/MediaPlayback.patch"
for file in app/YZPageView.m app/YZSceneView.m app/YZMediaPlayer.m app/YZStreamProxy.m core/yozora_divdc3.c; do
    "${cc[@]}" -fno-objc-arc -c "$file" -o "$base/objects/$(basename "$file").o"
done

objects="$kit/embed-${EMBED_REV:?Missing embedding revision}"
webkit_objects=("$objects"/webkit-*.o)
ready=true
for file in "$kit/link.rsp" "$objects/webkit-count" "$objects/FontManagerYozora.cpp.o" "${webkit_objects[@]}"; do
    if [[ ! -s "$file" ]]; then ready=false; fi
done
if [[ "$ready" == true && "$(<"$objects/webkit-count")" != "${#webkit_objects[@]}" ]]; then
    ready=false
fi
if [[ "$ready" == false ]]; then
    curl -fsSL --retry 3 https://apt.llvm.org/llvm-snapshot.gpg.key -o "$base/llvm.asc"
    gpg --show-keys --with-colons "$base/llvm.asc" | grep -q '6084F3CF814B57C1CF12EFD515CF4D18AF4F7421'
    sudo install -m644 "$base/llvm.asc" /usr/share/keyrings/yozora-llvm.asc
    echo 'deb [signed-by=/usr/share/keyrings/yozora-llvm.asc] https://apt.llvm.org/noble/ llvm-toolchain-noble-23 main' |
        sudo tee /etc/apt/sources.list.d/yozora-llvm.list
    sudo apt-get -qq update
    sudo apt-get -qq install --no-install-recommends clang-23 llvm-23 bison flex ninja-build ruby libsqlite3-dev
    python3 -m venv "$base/tools"
    "$base/tools/bin/pip" install -q cmake==3.31.6
    export PATH="$base/tools/bin:/usr/lib/llvm-23/bin:$PATH"
    # Nested CMake projects may switch languages and repeat Darwin tool discovery.
    install_name_tool="$YOZORA_TC/install_name_tool"
    if [[ ! -x "$install_name_tool" ]]; then
        install_name_tool="$(command -v llvm-install-name-tool || command -v llvm-install-name-tool-23)"
    fi
    ln -s "$install_name_tool" "$base/tools/bin/install_name_tool"
    printf '\nset(CMAKE_INSTALL_NAME_TOOL "%s" CACHE FILEPATH "Darwin install name tool")\n' \
        "$install_name_tool" >> core/IOSToolchain.cmake
    export YOZORA_TEXT_NM=llvm-nm-23
    for tool in install_name_tool "$YOZORA_CORE_CC" "$YOZORA_CORE_CXX" "$YOZORA_CORE_AR" "$YOZORA_CORE_RANLIB" "$YOZORA_TEXT_NM"; do
        command -v "$tool"
    done
    python3 -B "$adapter/scripts/inputs.py" "$kit"
    if [[ ! -f "$kit/runtime-ready" ]]; then
        python3 -B scripts/build_core_tools.py
        bash scripts/build_core_deps.sh
        touch "$kit/runtime-ready"
        echo 'stage=runtime' >> "$GITHUB_OUTPUT"
    else
        python3 -B scripts/fetch_core_deps.py
        python3 -B scripts/apply_core_patches.py build/sources/llvm-project-23.1.1 llvm-ios
    fi
    if [[ ! -f "$kit/deps-ready" ]]; then
        python3 -B scripts/build_web_deps.py ios
        test -s build/core/deps/arm64/web/yozora-inputs.json
        bash scripts/build_text_deps.sh ios
        touch "$kit/deps-ready"
        echo 'stage=deps' >> "$GITHUB_OUTPUT"
    fi
    # Use WebCore's generated headers and the same Skia ABI as the rest of YozoraCore.
    tree="$YOZORA_WEBCORE_IOS_BUILD/arm64"
    python3 -B "$adapter/scripts/embedding.py"
    if [[ -s "$kit/link.rsp" ]]; then
        bash scripts/build_webcore_ios.sh graphics
    else
        bash scripts/build_webcore_ios.sh webcore
        python3 -B scripts/export_link_line.py "$tree" "$kit/link.rsp"
        echo 'stage=full' >> "$GITHUB_OUTPUT"
    fi
    # The shared input state changes the layout seen by every YozoraCore
    # translation unit. Rebuild the whole small archive, retaining WebKit.
    ninja -C "$tree" -t targets all > "$base/targets"
    mapfile -t targets < <(sed -nE 's@^(.*YozoraCore\.dir/.*\.o): .*@\1@p' "$base/targets")
    mapfile -t libraries < <(sed -nE 's@^([^:]*libYozoraCore\.a): .*STATIC_LIBRARY_LINKER.*@\1@p' "$base/targets")
    mapfile -t fonts < <(sed -nE 's@^(.*WebCore\.dir/.*/FontManagerYozora\.cpp\.o): .*@\1@p' "$base/targets")
    if (( ! ${#targets[@]} || ${#libraries[@]} != 1 || ${#fonts[@]} != 1 )); then
        echo "Check the upstream YozoraCore archive and WebCore font targets" >&2
        exit 1
    fi
    ninja -C "$tree" -t compdb | python3 -B "$adapter/scripts/webkit.py" > "$base/webkit-targets"
    mapfile -t webkit < "$base/webkit-targets"
    (( ${#webkit[@]} > 0 ))
    ninja -C "$tree" -j "$YOZORA_CORE_JOBS" "${targets[@]}" "${fonts[0]}" "${webkit[@]}"
    mkdir -p "$objects"
    for index in "${!webkit[@]}"; do
        cp "$tree/${webkit[index]}" "$objects/webkit-$index.o"
    done
    echo "${#webkit[@]}" > "$objects/webkit-count"
    cp "$tree/${fonts[0]}" "$objects/FontManagerYozora.cpp.o"
    (
        cd "$tree"
        archive="${libraries[0]}"
        "$YOZORA_CORE_AR" --format=darwin rcs "$archive.tmp" "${targets[@]}"
        mv "$archive.tmp" "$archive"
        llvm-nm-23 -u "$archive" > "$base/raster-imports"
    )
    if grep -q yozora_metal_tile "$base/raster-imports"; then
        echo "Unexpected Metal dependency in the iOS 9/10 renderer" >&2
        exit 1
    fi
    echo "stage=embed-$EMBED_REV" >> "$GITHUB_OUTPUT"
fi
test -s build/core/deps/arm64/icu/lib/libicuuc.a
grep -q 'libWebCore.a' "$kit/link.rsp"
grep -q 'libJavaScriptCore.a' "$kit/link.rsp"
dylib="$out/LegacyEngine.dylib"
# The adapter finds one Objective-C class at runtime. Keep C++ symbols private to the engine.
printf '%s\n' '_OBJC_CLASS_$_LSEngineView' '_OBJC_METACLASS_$_LSEngineView' > "$base/exports"
"${cc[@]}" -dynamiclib -Wl,-sdk_version,16.5 -Wl,-dead_strip -Wl,-search_paths_first \
    -Wl,-exported_symbols_list,"$base/exports" -Wl,-map,"$base/engine.map" \
    -install_name "/Library/Application Support/LegacySE/Yozora/LegacyEngine.dylib" \
    "$base"/objects/*.o "$objects/FontManagerYozora.cpp.o" "$objects"/webkit-*.o \
    -framework UIKit -framework QuartzCore -framework AVFoundation -framework CoreMedia \
    -framework CoreLocation -framework SystemConfiguration -framework Security \
    @"$kit/link.rsp" -o "$dylib"
# Keep live symbol addresses for crash reports. Drop linker paths and dead code.
awk '
    /^# Dead Stripped Symbols/ { exit }
    $1 ~ /^0x/ && $2 ~ /^0x/ && $3 ~ /^\[/ {
        address=$1
        size=$2
        sub(/^[^]]*\][[:space:]]*/, "")
        if (/^_/ || /^[+-]\[/) print address, size, $0
    }
' "$base/engine.map" > "$base/engine-symbols"
if [[ ! -s "$base/engine-symbols" ]]; then
    echo "The linker map has no live symbols. Reading the unstripped image."
    "$YOZORA_TC/nm" -n "$dylib" | awk '$2 ~ /^[Tt]$/ { print "0x" $1, "0", $3 }' > "$base/engine-symbols"
fi
if [[ ! -s "$base/engine-symbols" ]]; then
    echo "Could not collect engine text symbols from the link map or nm." >&2
    exit 1
fi
"$YOZORA_TC/strip" -x "$dylib"
"$YOZORA_TC/nm" -gUj "$dylib" | LC_ALL=C sort | diff -u "$base/exports" -
"$YOZORA_TC/ldid" -S "$dylib"
"$YOZORA_TC/lipo" "$dylib" -verify_arch arm64
"$YOZORA_TC/otool" -L "$dylib"
cp -R app/fonts app/ca-bundle.crt app/LICENSE-*.txt app/NOTICE-*.txt LICENSE "$out/"
cp "$adapter/upstream.lock" "$out/"
cd "$out"
sha256sum LegacyEngine.dylib > SHA256SUMS
cat SHA256SUMS "$base/engine-symbols" | gzip -n > "$GITHUB_WORKSPACE/dist/LegacyEngine.symbols.gz"
finish_package
