#!/usr/bin/env bash
# Builds a release of Ledge: an arm64 app, a zip and the Homebrew cask.
# Run it on an Apple silicon Mac. The x86_64 slice gives linker warnings, so the release has no Intel build.
# Usage: CODESIGN_IDENTITY="Ledge Signing" scripts/release.sh <version> [--publish]
# --publish also makes the GitHub release v<version> with the zip on alanjose10/ledge.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

repo="alanjose10/ledge"
usage="usage: CODESIGN_IDENTITY=<identity> scripts/release.sh <version> [--publish]"

version="${1:-}"
publish=0
case "${2:-}" in
    "") ;;
    --publish) publish=1 ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
[[ $# -le 2 ]] || { echo "$usage" >&2; exit 2; }

if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "release: the version must be MAJOR.MINOR.PATCH with digits only, for example 0.2.0" >&2
    exit 2
fi
# An ad-hoc signature changes at each build, and then macOS drops the TCC grants of the users.
if [[ -z "${CODESIGN_IDENTITY:-}" || "$CODESIGN_IDENTITY" == "-" ]]; then
    echo "release: set CODESIGN_IDENTITY to the stable signature identity. An ad-hoc signature is not permitted." >&2
    exit 2
fi

tag="v$version"
if [[ "$publish" == 1 ]]; then
    # Do these checks before the build, so that the zip comes from the commit that the tag names.
    if [[ -n "$(git status --porcelain)" ]]; then
        echo "release: the work tree is not clean. Commit or remove the changes first." >&2
        exit 1
    fi
    git fetch --quiet origin main
    commit="$(git rev-parse HEAD)"
    if [[ "$commit" != "$(git rev-parse origin/main)" ]]; then
        echo "release: HEAD is not origin/main. Release only the pushed main commit." >&2
        exit 1
    fi
    if git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null; then
        echo "release: the tag $tag exists on origin already." >&2
        exit 1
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

if [[ "$publish" == 1 ]]; then
    # --target makes the tag on GitHub at the pushed commit, so no local tag must be pushed.
    GH_TOKEN="$(gh auth token --user alanjose10)" gh release create "$tag" "$zip" \
        --repo "$repo" --target "$commit" --title "Ledge $version" \
        --notes "Install with \`brew install --cask alanjose10/ledge/ledge\`."
    echo "release: published $tag. Copy $out/ledge.rb to Casks/ledge.rb in alanjose10/homebrew-ledge."
fi
