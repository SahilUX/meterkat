#!/usr/bin/env bash
# Build the checked-out release tag with existing keychain credentials and upload it.
# --notes is one plain sentence for the app's "What's new" (the GitHub release
# body is longer Markdown, so it isn't used).
set -euo pipefail
[[ $# == 3 && $1 == v* && $2 == --notes && -n ${3//[[:space:]]/} ]] || {
    echo "usage: $0 vX.Y.Z --notes \"One plain sentence on what's new.\"" >&2; exit 2;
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
notes=$3
Mac/build.sh --notarize
feed_dir=$(mktemp -d "${TMPDIR:-/tmp}/meterkat-appcast.XXXXXXXX")
key_dir=$(mktemp -d "${TMPDIR:-/tmp}/meterkat-key.XXXXXXXX")
chmod 700 "$key_dir"
trap 'rm -r "$feed_dir" "$key_dir"' EXIT
cp build/mac/Meterkat.dmg "$feed_dir/Meterkat.dmg"
# The appcast carries only the --notes text, as one plain paragraph.
printf '%s\n' "$notes" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//' > "$feed_dir/Meterkat.md"
# generate_appcast can't read the keychain while the screen is locked (it
# waits on an access prompt nobody can answer); generate_keys can, so it
# exports the key to a private file that is fed on stdin and removed.
"$sparkle_bin/generate_keys" --account meterkat -x "$key_dir/key" >/dev/null
chmod 600 "$key_dir/key"
"$sparkle_bin/generate_appcast" --ed-key-file - --embed-release-notes \
    --download-url-prefix "https://github.com/SahilUX/meterkat/releases/download/$tag/" "$feed_dir" < "$key_dir/key"
rm "$key_dir/key"
cp "$feed_dir/appcast.xml" build/mac/appcast.xml
gh release upload "$tag" build/mac/Meterkat.dmg build/mac/appcast.xml --clobber --repo SahilUX/meterkat
# release.yml leaves every release as a draft, and publishing it is a separate step.
if [[ $(gh release view "$tag" --repo SahilUX/meterkat --json isDraft --jq .isDraft) == true ]]; then
    echo "$tag is still a draft. Check its files and notes, then publish it:"
    echo "  gh release edit $tag --repo SahilUX/meterkat --draft=false --prerelease=false --latest"
    exit 0
fi
# The Mac feed (SUFeedURL, releases/latest/download/appcast.xml) needs this release to be GitHub's latest.
# A re-run for an older tag must not move "latest" (and the feed) backwards.
# Fail closed: only a confirmed "no latest release" (404) counts as none.
if ! latest=$(gh api repos/SahilUX/meterkat/releases/latest --jq .tag_name 2>"$feed_dir/latest.err"); then
    if grep -q "HTTP 404" "$feed_dir/latest.err"; then
        latest=""
    else
        cat "$feed_dir/latest.err" >&2
        echo "Couldn't read the latest release; $tag is uploaded but not marked latest. Rerun or mark it by hand." >&2
        exit 1
    fi
fi
if [[ -n $latest && $latest != "$tag" && $(printf '%s\n%s\n' "${latest#v}" "${tag#v}" | sort -V | tail -1) == "${latest#v}" ]]; then
    gh release edit "$tag" --repo SahilUX/meterkat --prerelease=false --latest=false
    echo "Left $latest as the latest release; $tag is older." >&2
else
    gh release edit "$tag" --repo SahilUX/meterkat --prerelease=false --latest
fi
