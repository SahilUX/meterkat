#!/usr/bin/env bash
# Build the checked-out release tag with existing keychain credentials and upload it.
set -euo pipefail
[[ $# == 1 || ( $# == 3 && $2 == --notes ) ]] && [[ $1 == v* ]] || {
    echo "usage: $0 vX.Y.Z [--notes TEXT]" >&2; exit 2;
}
cd "$(dirname "$0")/.."
tag=$1
[[ $(git rev-parse HEAD) == $(git rev-parse "$tag^{commit}") ]] || {
    echo "Check out $tag before building its release." >&2; exit 1;
}
[[ -z $(git status --porcelain --untracked-files=no) ]] || {
    echo "Commit or discard tracked changes before building." >&2; exit 1;
}
gh release view "$tag" --repo SahilUX/meterkat >/dev/null
sparkle_bin=${SPARKLE_BIN:-"$HOME/.config/meterkat/sparkle/bin"}
[[ -x "$sparkle_bin/generate_appcast" ]] || { echo "Sparkle generate_appcast not found in $sparkle_bin" >&2; exit 1; }
if [[ $# == 3 ]]; then
    notes=$3
else
    notes=$(gh release view "$tag" --repo SahilUX/meterkat --json body --jq .body)
fi
Mac/build.sh --notarize
feed_dir=$(mktemp -d "${TMPDIR:-/tmp}/meterkat-appcast.XXXXXXXX")
trap 'rm -r "$feed_dir"' EXIT
cp build/mac/Meterkat.dmg "$feed_dir/Meterkat.dmg"
# Release notes are limited to the first paragraph.
printf '%s' "$notes" | python3 -c 'import sys; s=sys.stdin.read().strip(); print(s.split("\n\n", 1)[0])' > "$feed_dir/Meterkat.md"
"$sparkle_bin/generate_appcast" --account meterkat --embed-release-notes \
    --download-url-prefix "https://github.com/SahilUX/meterkat/releases/download/$tag/" "$feed_dir"
cp "$feed_dir/appcast.xml" build/mac/appcast.xml
gh release upload "$tag" build/mac/Meterkat.dmg build/mac/appcast.xml --clobber --repo SahilUX/meterkat
