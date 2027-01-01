#!/usr/bin/env bash
set -euo pipefail
source .github/scripts/ios-kit.sh
mkdir -p dist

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
