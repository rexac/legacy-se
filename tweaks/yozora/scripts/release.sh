#!/usr/bin/env bash
set -euo pipefail

tag="$GITHUB_REF_NAME"
[[ "$tag" =~ ^yozora-v[0-9]+\.[0-9]+\.[0-9]+$ ]]
ref="refs/tags/$tag"
test "$(git cat-file -t "$ref")" = tag
commit=$(git rev-parse "$ref^{commit}")
git merge-base --is-ancestor "$commit" HEAD
test "$commit" = "$(git rev-parse "$GITHUB_SHA^{commit}")"
subject=$(git for-each-ref --format='%(contents:subject)' "$ref")
[[ "$subject" =~ ^yozora-run=([0-9]+)\ sha256=([a-f0-9]{64})$ ]]
run=${BASH_REMATCH[1]}
digest=${BASH_REMATCH[2]}
gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run" |
    jq -e --arg commit "$commit" --arg repo "$GITHUB_REPOSITORY" '
        .head_repository.full_name == $repo and .head_branch == "main" and
        .head_sha == $commit and
        (.path == ".github/workflows/tweaks.yml" or .path == ".github/workflows/yozora.yml") and
        .event == "workflow_dispatch" and .conclusion == "success"
    '
gh run download "$run" --name yozora-arm64 --dir dist
cd dist
echo "$digest  yozora.deb" | sha256sum -c -
test "$(dpkg-deb -f yozora.deb Package)" = com.rexac.legacy-se.yozora
test "$(dpkg-deb -f yozora.deb Version)" = "${tag#yozora-v}"
git show "$ref:tweaks/yozora/tweak/SystemFilter.plist" > SystemFilter.plist
dpkg-deb --fsys-tarfile yozora.deb |
    tar -xOf - ./Library/MobileSubstrate/DynamicLibraries/Yozora.plist |
    cmp - SystemFilter.plist
sha256sum yozora.deb > yozora.deb.sha256

# Publish the exact upstream sources together with the integration at the tagged commit.
rev=$(git show "$ref:tweaks/yozora/upstream.lock" | sed -n 's/^YOZORA_REV=//p')
[[ "$rev" =~ ^[0-9a-f]{40}$ ]]
git init -q upstream
git -C upstream fetch --depth=1 https://github.com/sqmrak/yozora.git "$rev"
git -C upstream archive --prefix=yozora/ --format=tar.gz "$rev" > "yozora-$rev.tar.gz"
gh release create "$tag" --verify-tag --title "Yozora ${tag#yozora-v}" \
    --notes "iOS 9 / 10 ARM64 · Yozora $rev · GPLv3" \
    yozora.deb yozora.deb.sha256 "yozora-$rev.tar.gz"
