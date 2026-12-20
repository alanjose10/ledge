# frozen_string_literal: true

# Template: the cask of the tap repo alanjose10/homebrew-ledge.
# Template: scripts/release.sh sets the placeholders, removes these lines and writes build/release/ledge.rb.
cask "ledge" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/alanjose10/ledge/releases/download/v#{version}/Ledge-#{version}.zip"
  name "Ledge"
  desc "Touch dashboard for the Corsair Xeneon Edge"
  homepage "https://github.com/alanjose10/ledge"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Ledge.app"
  binary "#{appdir}/Ledge.app/Contents/MacOS/ledgectl"

  # The app has a self-signed signature and no notarization, so Gatekeeper blocks a quarantined copy.
  # Remove the flag in the staged copy, before the move to the Applications folder.
  preflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "Ledge.app"], chdir: "."
  end

  uninstall quit: "io.github.alanjose10.Ledge"

  zap trash: [
    "~/.config/ledge",
    "~/Library/Caches/io.github.alanjose10.Ledge",
    "~/Library/Preferences/io.github.alanjose10.Ledge.plist",
    "~/Library/WebKit/io.github.alanjose10.Ledge",
  ]
end
