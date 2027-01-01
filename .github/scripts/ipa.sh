#!/usr/bin/env bash
set -euo pipefail
source .github/scripts/ios-kit.sh
mkdir -p dist

# Use an ad hoc bundle signature with both code directories for iOS 9 and 10.
archive="$RUNNER_TEMP/apple-codesign.tar.gz"
url=https://github.com/indygreg/apple-platform-rs/releases/download/apple-codesign/0.29.0
curl -fsSL --retry 3 "$url/apple-codesign-0.29.0-x86_64-unknown-linux-musl.tar.gz" -o "$archive"
echo "dbe85cedd8ee4217b64e9a0e4c2aef92ab8bcaaa41f20bde99781ff02e600002  $archive" | sha256sum -c -
tar -xzf "$archive" -C "$RUNNER_TEMP" --strip-components=1 --wildcards '*/rcodesign'
export PATH="$RUNNER_TEMP:$PATH"

case "$COMPONENT" in
    retro)
        artifact=retro-ipa
        bash .github/scripts/retro.sh
        ;;
    se-browser)
        artifact=se-browser-ipa
        bash tweaks/yozora/scripts/browser.sh
        ;;
    ui-tests-ios9|ui-tests-ios10)
        ios=${COMPONENT#ui-tests-ios}
        artifact="iOS$ios-UI-tests"
        bash device-automation/runner/package.sh "$PWD/dist" "$ios.0"
        ;;
    *) exit 2 ;;
esac

cd dist
sha256sum -c ./*.sha256
unzip -tq ./*.ipa
cat ./*.sha256 >> "$GITHUB_STEP_SUMMARY"
echo "artifact=$artifact" >> "$GITHUB_OUTPUT"
