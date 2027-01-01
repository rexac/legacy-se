#!/usr/bin/env bash
set -euo pipefail
tag=$GITHUB_REF_NAME
[[ "$tag" =~ ^(airdrop-fix|ctlte-ims-fix)-v([0-9]+\.[0-9]+\.[0-9]+)$ ]]
component=${BASH_REMATCH[1]}
version=${BASH_REMATCH[2]}
case "$component" in
    airdrop-fix) package=com.airdroplegacy.fix ;;
    ctlte-ims-fix) package=com.ctlte.imsfix ;;
esac
ref="refs/tags/$tag"
test "$(git cat-file -t "$ref")" = tag
commit=$(git rev-parse "$ref^{commit}")
test "$commit" = "$(git rev-parse "$GITHUB_SHA^{commit}")"
git merge-base --is-ancestor "$commit" HEAD
subject=$(git for-each-ref --format='%(contents:subject)' "$ref")
[[ "$subject" =~ ^tweaks-run=([0-9]+)\ sha256=([a-f0-9]{64})$ ]]
run=${BASH_REMATCH[1]}
digest=${BASH_REMATCH[2]}
gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run" |
    jq -e --arg commit "$commit" --arg repo "$GITHUB_REPOSITORY" '
        .head_repository.full_name == $repo and .head_branch == "main" and
        .head_sha == $commit and .path == ".github/workflows/tweaks.yml" and
        .event == "workflow_dispatch" and .conclusion == "success"
    '
gh run download "$run" --name tweaks-arm64 --dir dist
cd dist
deb="$component.deb"
echo "$digest  $deb" | sha256sum -c -
test "$(dpkg-deb -f "$deb" Package)" = "$package"
test "$(dpkg-deb -f "$deb" Version)" = "$version"
sha256sum "$deb" > "$deb.sha256"
gh release create "$tag" --verify-tag --title "$component $version" --notes "$package · ARM64" "$deb" "$deb.sha256"
