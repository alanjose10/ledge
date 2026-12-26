#!/usr/bin/env bash
# Builds build/Ledge.app from a release build and signs it.
# CODESIGN_IDENTITY selects the signature identity. The default is an ad-hoc signature.
# LEDGE_VERSION sets the bundle version, for example 0.2.0. The default is the version in Resources/Info.plist.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

swift build -c release
bin_dir="$(swift build -c release --show-bin-path)"

app="build/Ledge.app"
# Start from an empty bundle, so that no file from an earlier build stays in it.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/LedgeShell" "$app/Contents/MacOS/Ledge"
cp "$bin_dir/ledgectl" "$app/Contents/MacOS/ledgectl"
cp Resources/Info.plist "$app/Contents/Info.plist"
# scripts/make-icon.swift draws this file. The build only copies it.
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
if [[ -n "${LEDGE_VERSION:-}" ]]; then
    # The build number is the same as the version, because each release has one build only.
    # The app shows a bundle with equal values as a release, and any other bundle as a source build (AppVersion).
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $LEDGE_VERSION" "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $LEDGE_VERSION" "$app/Contents/Info.plist"
fi
identity="${CODESIGN_IDENTITY:--}"
# Nested code must have its own signature before the bundle signature seals it.
codesign --force --sign "$identity" "$app/Contents/MacOS/ledgectl"
codesign --force --sign "$identity" "$app"
