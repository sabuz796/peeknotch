# Source of truth for the Homebrew cask. The release workflow substitutes the
# version and sha256 placeholders and pushes the result to the shared tap
# (sabuz796/homebrew-tap), so a tag updates both the GitHub release and the
# cask in one run. Install line: brew install --cask sabuz796/tap/peeknotch
cask "peeknotch" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/sabuz796/peeknotch/releases/download/v#{version}/PeekNotch-#{version}.dmg"
  name "PeekNotch"
  desc "Shows what your coding agents are doing, in the notch or menu bar"
  homepage "https://github.com/sabuz796/peeknotch"

  auto_updates true
  depends_on macos: :ventura

  app "PeekNotch.app"

  # A running app would make its folder again.
  uninstall quit: "io.github.sabuz796.pistatusbar"

  zap trash: [
    "~/.pi/agent/extensions/pi-statusbar.ts",
    "~/.pi/agent/extensions/pi-statusbar.ts.bak",
    "~/.pi/statusbar",
    "~/Library/Caches/io.github.sabuz796.pistatusbar",
    "~/Library/HTTPStorages/io.github.sabuz796.pistatusbar",
    "~/Library/HTTPStorages/io.github.sabuz796.pistatusbar.binarycookies",
    "~/Library/Preferences/io.github.sabuz796.pistatusbar.plist",
  ]

  caveats <<~EOS
    On first launch macOS may report the app is from an unidentified developer.
    Clear the quarantine flag once, then open it:

      xattr -dr com.apple.quarantine "/Applications/PeekNotch.app"
  EOS
end
