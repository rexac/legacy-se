#!/usr/bin/env bash
# Sourced by engine.sh. Compile and sign the small adapter first.
# engine.sh runs inside the upstream checkout. Use the plugin tags on main.
latest=$(git -C "$GITHUB_WORKSPACE" tag --merged HEAD --sort=version:refname --list 'yozora-v*' |
    sed -nE 's/^yozora-v([0-9]+\.[0-9]+\.[0-9]+)$/\1/p' | tail -n 1)
version=0.1.0
if [[ -n "$latest" ]]; then
    patch=${latest##*.}
    version="${latest%.*}.$((10#$patch + 1))"
fi
case "${YOZORA_SCOPE:-test}" in
    test)
        version="$version~test$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT"
        system_wide=0
        filter=Filter.plist
        description="Yozora for SE Browser, Alook and their Safari views on ARM64."
        ;;
    system)
        system_wide=1
        filter=SystemFilter.plist
        description="Yozora for iOS 9 and 10 ARM64 applications and their Safari views."
        ;;
    *)
        echo "Choose the test or system app scope." >&2
        exit 1
        ;;
esac
package="$base/package"
library="$package/Library"
plugins="$library/MobileSubstrate/DynamicLibraries"
preferences="$library/PreferenceLoader/Preferences"
out="$library/Application Support/LegacySE/Yozora"
mkdir -p "$out" "$plugins" "$preferences" "$package/DEBIAN" "$GITHUB_WORKSPACE/dist"
cp "$adapter/tweak/Settings.plist" "$preferences/Yozora.plist"
cp "$adapter/tweak/"Yozora{,@2x,@3x}.png "$preferences/"
cp "$adapter/tweak/$filter" "$plugins/Yozora.plist"
cat > "$package/DEBIAN/control" <<EOF
Package: com.rexac.legacy-se.yozora
Name: Yozora
Version: $version
Architecture: iphoneos-arm
Maintainer: rexac
Section: Tweaks
Icon: file:///Library/PreferenceLoader/Preferences/Yozora.png
Depends: firmware (>= 9.0), firmware (<< 11.0), mobilesubstrate, preferenceloader
Description: $description
EOF
"${cc[@]}" -fobjc-arc -dynamiclib -Wl,-sdk_version,16.5 -Wl,-dead_strip \
    -install_name /Library/MobileSubstrate/DynamicLibraries/Yozora.dylib \
    "$adapter/tweak/loader/Loader.m" -framework Foundation -framework Security -o "$plugins/Yozora.dylib"
"$YOZORA_TC/ldid" -S "$plugins/Yozora.dylib"
"${cc[@]}" -DLS_SYSTEM_WIDE="$system_wide" -fobjc-arc -dynamiclib -Wl,-sdk_version,16.5 -Wl,-dead_strip \
    -install_name "/Library/Application Support/LegacySE/Yozora/Adapter.dylib" \
    "$adapter/tweak/"*.m -framework UIKit -framework Foundation -framework WebKit \
    -framework CoreFoundation -framework CoreGraphics \
    -o "$out/Adapter.dylib"
"$YOZORA_TC/ldid" -S "$out/Adapter.dylib"

finish_package() {
    local dist="$GITHUB_WORKSPACE/dist"
    dpkg-deb --root-owner-group -Zgzip -z6 --build "$package" "$dist/yozora.deb"
    cd "$dist"
    test "$(dpkg-deb --field yozora.deb Package)" = com.rexac.legacy-se.yozora
    test "$(dpkg-deb --field yozora.deb Version)" = "$version"
    echo "Yozora $version" | tee -a "$GITHUB_STEP_SUMMARY"
    dpkg-deb --contents yozora.deb
    sha256sum yozora.deb | tee yozora.deb.sha256 >> "$GITHUB_STEP_SUMMARY"
}
