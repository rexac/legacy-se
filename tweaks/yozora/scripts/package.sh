#!/usr/bin/env bash
# Sourced by engine.sh. Compile and sign the small adapter first.
version="${YOZORA_VERSION:-}"
if [[ -z "$version" ]]; then
    version="0.1~test$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT"
elif [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Enter a Yozora version in X.Y.Z format." >&2
    exit 1
fi
case "${YOZORA_SCOPE:-test}" in
    test)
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

app="$base/Payload/Browser.app"
mkdir -p "$app/Frameworks"
cp app/launch/LaunchImage-Portrait-320x568@2x.png "$app/"
cp "$adapter/tests/SessionCheck.js" "$app/"
sed "s/BUILD_NUMBER/$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT/" "$adapter/tests/Browser.plist" > "$app/Info.plist"
"${cc[@]}" -fobjc-arc -Wl,-sdk_version,16.5 -dynamiclib -install_name @rpath/BrowserUI.dylib \
    "$adapter/tests/"*.m -framework UIKit -framework Foundation -framework WebKit -framework SafariServices \
    -framework CoreFoundation -framework CoreGraphics -o "$app/Frameworks/BrowserUI.dylib"
"$YOZORA_TC/ldid" -S "$app/Frameworks/BrowserUI.dylib"
"${cc[@]}" -fobjc-arc -Wl,-sdk_version,16.5 "$adapter/tests/launcher/Main.m" \
    -framework UIKit -framework Foundation -o "$app/Browser"
"$YOZORA_TC/ldid" -S"$adapter/tests/Browser.entitlements" "$app/Browser"
(
    cd "$base"
    zip -qr "$GITHUB_WORKSPACE/dist/Browser.ipa" Payload
)
finish_package() {
    local dist="$GITHUB_WORKSPACE/dist"
    dpkg-deb --root-owner-group -Zgzip -z6 --build "$package" "$dist/yozora.deb"
    cd "$dist"
    test "$(dpkg-deb --field yozora.deb Package)" = com.rexac.legacy-se.yozora
    test "$(dpkg-deb --field yozora.deb Version)" = "$version"
    dpkg-deb --contents yozora.deb
    sha256sum Browser.ipa > Browser.ipa.sha256
    sha256sum yozora.deb > yozora.deb.sha256
}
