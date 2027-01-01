#!/bin/bash
set -euo pipefail

# Use relocatable, stripped CPython distributions with their bundled notices.
release=20261215
version=3.11.18
stage=$(mktemp -d "${TARGET_TEMP_DIR}/meterkat-python.XXXXXX")
trap 'rm -r "$stage"' EXIT

for arch in arm64 x86_64; do
    case "$arch" in
        arm64) upstream=aarch64; digest=4532afc17efb9c01267f8ff8e691b5cbd7479e5dfa77c8987043c8d6124af2c8 ;;
        x86_64) upstream=x86_64; digest=56b1ed9e7e9a6b70e827026058a0fdba5bbaab843df22d0da376a05a99feea15 ;;
    esac
    archive="cpython-${version}+${release}-${upstream}-apple-darwin-install_only_stripped.tar.gz"
    /usr/bin/curl -fsSL --retry 3 --output "$stage/$archive" \
        "https://github.com/astral-sh/python-build-standalone/releases/download/$release/$archive"
    (cd "$stage" && printf '%s  %s\n' "$digest" "$archive" | /usr/bin/shasum -a 256 -c -)
    /usr/bin/tar -xzf "$stage/$archive" -C "$stage"
    mv "$stage/python" "$stage/$arch"
    runtime="$stage/$arch"
    rm -r "$runtime/include" "$runtime/lib/pkgconfig" \
        "$runtime/lib/python3.11/site-packages"
    rm "$runtime/lib/libpython3.11.tbd.in"
    rm -r "$runtime/lib/"{itcl*,tcl9*,tk9*,thread*}
    rm "$runtime/lib/"libtcl*.dylib
    find "$runtime/lib/python3.11/lib-dynload" -name '_tkinter*.so' -delete
    find "$runtime/bin" -type f ! -name python3.11 -delete
    find "$runtime/bin" -type l ! -name python ! -name python3 -delete
    find "$runtime" -type d \( -name __pycache__ -o -name test -o -name tests \) -prune -exec rm -r {} +
    for package in ensurepip tkinter idlelib turtledemo; do
        rm -r "$runtime/lib/python3.11/$package"
    done
    identity="${METERKAT_RUNTIME_SIGN_IDENTITY:-${EXPANDED_CODE_SIGN_IDENTITY:--}}"
    timestamp=--timestamp=none
    if [ -n "${METERKAT_RUNTIME_SIGN_IDENTITY:-}" ]; then timestamp=--timestamp; fi
    if [ "${CODE_SIGNING_ALLOWED:-YES}" = YES ]; then
        while IFS= read -r -d '' file; do
            case "$(/usr/bin/file -b "$file")" in
                Mach-O*) /usr/bin/codesign --force --sign "$identity" --options runtime "$timestamp" "$file" ;;
            esac
        done < <(find "$runtime" -type f -print0)
    fi
done

# Python's interpreter and stdlib use the distribution's relative paths.
destination="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Python"
mkdir -p "$(dirname "$destination")"
[ ! -e "$destination" ] || rm -r "$destination"
mkdir "$destination"
mv "$stage/arm64" "$stage/x86_64" "$destination/"
