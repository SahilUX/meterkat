#!/usr/bin/env bash
# Builds the Meterkat Mac app from the Xcode project (needs Xcode and XcodeGen).
#
#   Mac/build.sh              Release build, signed for this Mac (Apple Development)
#   Mac/build.sh --install    ...and copy it to /Applications and open it
#   Mac/build.sh --notarize   Developer ID build, notarized and stapled, packed in a DMG for download
#
# --notarize needs a "Developer ID Application" certificate for team 627Y9R25T5
# in the keychain, and notarytool credentials: the profile in $NOTARY_PROFILE
# (default "meterkat-notary", made with `xcrun notarytool store-credentials
# meterkat-notary`), or an App Store Connect API key in $ASC_KEY_PATH,
# $ASC_KEY_ID and $ASC_ISSUER_ID. The key works while the screen is locked,
# when the keychain profile can't be read. `$ASC_ENV` (default
# ~/.claude/meterkat-asc.env) is read for those three if they aren't set.
#
# Output goes to build/mac/ in the repo.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$REPO/build/mac"
APP_NAME="Meterkat.app"
TEAM_ID="627Y9R25T5"
NOTARY_PROFILE="${NOTARY_PROFILE:-meterkat-notary}"
ASC_ENV="${ASC_ENV:-$HOME/.claude/meterkat-asc.env}"

# notarytool credentials in `auth`: the API key when one is configured, else
# the keychain profile. Plain array assignment, so macOS's bash 3.2 runs it.
notary_auth() {
    if [ -z "${ASC_KEY_ID:-}" ] && [ -f "$ASC_ENV" ]; then
        set -a; . "$ASC_ENV"; set +a
    fi
    if [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ] && [ -n "${ASC_KEY_PATH:-}" ]; then
        # The env file may hold a literal $HOME in the path.
        auth=(--key "${ASC_KEY_PATH//\$HOME/$HOME}" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
    else
        auth=(--keychain-profile "$NOTARY_PROFILE")
    fi
}

# The SHA-1 of the valid Developer ID Application identity that expires last. Several can be in the
# keychain with the same name, so the hash picks one.
developer_id_identity() {
    local dir hash file expires
    dir=$(mktemp -d "${TMPDIR:-/tmp}/meterkat-certs.XXXXXXXX")
    security find-certificate -a -c "Developer ID Application" -p | awk -v dir="$dir" '
        /BEGIN CERTIFICATE/ { n++ } n { print > (dir "/" n ".pem") }'
    security find-identity -v -p codesigning | awk -v team="($TEAM_ID)" '/Developer ID Application/ && index($0, team) {print $2}' |
        while read -r hash; do
            for file in "$dir"/*.pem; do
                [ "$(openssl x509 -in "$file" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')" = "$hash" ] || continue
                expires=$(openssl x509 -in "$file" -noout -enddate | sed 's/.*=//')
                echo "$(LC_ALL=C date -j -u -f '%b %e %H:%M:%S %Y %Z' "$expires" +%s) $hash"
                break
            done
        done | sort -n | tail -1 | cut -d' ' -f2
    rm -r "$dir"
}

# Stops unless the app and all the code inside it carry the certificate `$2`: Xcode can pick another
# one of the same name on export.
check_signer() {
    local app="$1" wanted="$2" dir item signer
    dir=$(mktemp -d "${TMPDIR:-/tmp}/meterkat-signer.XXXXXXXX")
    find "$app" -type d \( -name '*.app' -o -name '*.appex' -o -name '*.xpc' -o -name '*.framework' \) -print \
        -o -type f -perm -u+x -print > "$dir/items"
    while read -r item; do
        # Scripts and other files that aren't code.
        [ -d "$item" ] || file -b "$item" | grep -q Mach-O || continue
        signer=none
        if codesign -d --extract-certificates="$dir/cert" "$item" 2>/dev/null && [ -f "$dir/cert0" ]; then
            signer=$(openssl x509 -inform DER -in "$dir/cert0" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
            rm "$dir"/cert*
        fi
        [ "$signer" = "$wanted" ] || { echo "$item is signed with $signer, not $wanted." >&2; rm -r "$dir"; exit 1; }
    done < "$dir/items"
    rm -r "$dir"
}

install=false
notarize=false
for arg in "$@"; do
    case "$arg" in
        --install) install=true ;;
        --notarize) notarize=true ;;
        *) echo "usage: $0 [--install] [--notarize]" >&2; exit 2 ;;
    esac
done

command -v xcodegen >/dev/null || { echo "XcodeGen not found: brew install xcodegen" >&2; exit 1; }
derived="$REPO/build/DerivedData"
trap '[ ! -d "$derived" ] || rm -r "$derived"' EXIT
available_kb=$(df -Pk "$REPO" | awk 'NR == 2 {print $4}')
[ "$available_kb" -ge 10485760 ] || { echo "At least 10 GiB free disk is required." >&2; exit 1; }
cd "$REPO"
xcodegen generate --quiet
[ ! -e "$OUT" ] || rm -r "$OUT"
mkdir -p "$OUT"

if $notarize; then
    identity=$(developer_id_identity)
    [ -n "$identity" ] || { echo "No Developer ID Application identity for team $TEAM_ID in the keychain." >&2; exit 1; }
    archive="$OUT/MeterkatMac.xcarchive"
    xcodebuild -project Meterkat.xcodeproj -scheme MeterkatMac -configuration Release -destination "generic/platform=macOS" \
        -derivedDataPath "$derived" -archivePath "$archive" METERKAT_RUNTIME_SIGN_IDENTITY="$identity" archive -quiet
    options="$OUT/ExportOptions.plist"
    cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>teamID</key>
    <string>$TEAM_ID</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>signingCertificate</key>
    <string>$identity</string>
</dict>
</plist>
PLIST
    xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
        -exportPath "$OUT" -quiet
    check_signer "$OUT/$APP_NAME" "$identity"
    # Notarize the app first (from a throwaway zip) so its ticket can be stapled inside the DMG.
    zip="$OUT/Meterkat-notarize.zip"
    ditto -c -k --keepParent "$OUT/$APP_NAME" "$zip"
    notary_auth
    xcrun notarytool submit "$zip" "${auth[@]}" --wait
    rm "$zip"
    xcrun stapler staple "$OUT/$APP_NAME"

    # The download is a DMG: Meterkat.app next to an Applications shortcut to drag it onto.
    dmg="$OUT/Meterkat.dmg"
    stage="$OUT/dmg"
    mkdir -p "$stage"
    ditto "$OUT/$APP_NAME" "$stage/$APP_NAME"
    ln -s /Applications "$stage/Applications"
    hdiutil create -volname "Meterkat" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
    rm -r "$stage"
    codesign --force --sign "$identity" --timestamp "$dmg"
    xcrun notarytool submit "$dmg" "${auth[@]}" --wait
    xcrun stapler staple "$dmg"
    echo "$dmg"
else
    xcodebuild -project Meterkat.xcodeproj -scheme MeterkatMac -configuration Release -destination "generic/platform=macOS" \
        -derivedDataPath "$derived" build -quiet
    ditto "$derived/Build/Products/Release/$APP_NAME" "$OUT/$APP_NAME"
fi
echo "$OUT/$APP_NAME"

if $install; then
    dest="/Applications"
    [ -w "$dest" ] || dest="$HOME/Applications"
    mkdir -p "$dest"
    pkill -f "$dest/$APP_NAME/Contents/MacOS/" 2>/dev/null || true
    [ ! -e "${dest:?}/$APP_NAME" ] || rm -r "${dest:?}/$APP_NAME"
    ditto "$OUT/$APP_NAME" "$dest/$APP_NAME"
    open -a "$dest/$APP_NAME"
    echo "Installed $dest/$APP_NAME"
    if command -v meterkat >/dev/null; then
        echo "Run \`meterkat install\` once to open it at login (it also removes the old menu bar app)."
    fi
fi
