#!/usr/bin/env bash
# Builds a release of Ledge: an arm64 app, a zip and the Homebrew cask.
# Run it on an Apple silicon Mac. The x86_64 slice gives linker warnings, so the release has no Intel build.
# The release workflow (.github/workflows/release.yml) runs this script and publishes the result.
# Run it locally for a dry run. It does not publish.
# Usage: CODESIGN_IDENTITY=<identity> [LEDGE_SIGNING_LEAF_SHA1=<sha1>] scripts/release.sh <version>
# CODESIGN_IDENTITY is a name or the SHA-1 of the identity. codesign finds it in the keychain search list.
# LEDGE_SIGNING_LEAF_SHA1 is optional. If set, the leaf certificate of the signature must have this SHA-1.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

usage="usage: CODESIGN_IDENTITY=<identity> [LEDGE_SIGNING_LEAF_SHA1=<sha1>] scripts/release.sh <version>"
[[ $# -eq 1 ]] || { echo "$usage" >&2; exit 2; }
version="$1"

if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "release: the version must be MAJOR.MINOR.PATCH with digits only, for example 0.2.0" >&2
    exit 2
fi
# An ad-hoc signature changes at each build, and then macOS drops the TCC grants of the users.
if [[ -z "${CODESIGN_IDENTITY:-}" || "$CODESIGN_IDENTITY" == "-" ]]; then
    echo "release: set CODESIGN_IDENTITY to the stable signature identity. An ad-hoc signature is not permitted." >&2
    exit 2
fi
expected_leaf=""
if [[ -n "${LEDGE_SIGNING_LEAF_SHA1:-}" ]]; then
    expected_leaf="$(tr '[:upper:]' '[:lower:]' <<<"$LEDGE_SIGNING_LEAF_SHA1")"
    if [[ ! "$expected_leaf" =~ ^[0-9a-f]{40}$ ]]; then
        echo "release: LEDGE_SIGNING_LEAF_SHA1 must be 40 hexadecimal digits" >&2
        exit 2
    fi
fi

LEDGE_VERSION="$version" scripts/make-app.sh

app="build/Ledge.app"
codesign --verify --deep --strict "$app"
requirement="$(codesign -dr - "$app" 2>&1)"
# A cdhash requirement changes at each build. A leaf certificate requirement keeps the TCC grants after an upgrade.
if ! grep -q "certificate leaf" <<<"$requirement"; then
    echo "release: the designated requirement does not name the leaf certificate:" >&2
    echo "$requirement" >&2
    exit 1
fi
echo "$requirement" | grep "designated"
if [[ -n "$expected_leaf" ]]; then
    # A different leaf certificate makes macOS ask each user for the permissions again.
    actual_leaf="$(sed -nE 's/.*certificate leaf = H"([0-9A-Fa-f]{40})".*/\1/p' <<<"$requirement" | head -n 1 | tr '[:upper:]' '[:lower:]')"
    if [[ "$actual_leaf" != "$expected_leaf" ]]; then
        echo "release: the leaf certificate is '${actual_leaf:-none}', not '$expected_leaf'" >&2
        exit 1
    fi
    echo "leaf: $actual_leaf"
fi
for binary in "$app/Contents/MacOS/Ledge" "$app/Contents/MacOS/ledgectl"; do
    archs="$(lipo -archs "$binary")"
    echo "$binary: $archs"
    if [[ "$archs" != "arm64" ]]; then
        echo "release: $binary is not arm64 only" >&2
        exit 1
    fi
done
shown="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")"
[[ "$shown" == "$version" ]] || { echo "release: the bundle version is $shown, not $version" >&2; exit 1; }

out="build/release"
zip="$out/Ledge-$version.zip"
mkdir -p "$out"
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
sha="$(shasum -a 256 "$zip" | awk '{print $1}')"
sed -e '/^# Template:/d' -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha/" packaging/Casks/ledge.rb >"$out/ledge.rb"
echo "zip: $zip"
echo "sha256: $sha"
echo "cask: $out/ledge.rb"
