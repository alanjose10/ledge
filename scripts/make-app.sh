#!/usr/bin/env bash
# Builds build/EdgeDashboard.app from a release build and signs it.
# CODESIGN_IDENTITY selects the signature identity. The default is an ad-hoc signature.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

swift build -c release
bin_dir="$(swift build -c release --show-bin-path)"

app="build/EdgeDashboard.app"
# Start from an empty bundle, so that no file from an earlier build stays in it.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/EdgeShell" "$app/Contents/MacOS/EdgeDashboard"
cp "$bin_dir/edgectl" "$app/Contents/MacOS/edgectl"
cp Resources/Info.plist "$app/Contents/Info.plist"
identity="${CODESIGN_IDENTITY:--}"
# Nested code must have its own signature before the bundle signature seals it.
codesign --force --sign "$identity" "$app/Contents/MacOS/edgectl"
codesign --force --sign "$identity" "$app"
