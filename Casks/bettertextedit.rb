cask "bettertextedit" do
  version "1.0.0"
  sha256 "ca0d1ea91402982d315071a6d2728e068f399fd4e88092dce50ef00a7fa060ee"

  url "https://github.com/fskir/BetterTextEdit/releases/download/v#{version}/BetterTextEdit-#{version}-arm64.dmg"
  name "BetterTextEdit"
  desc "Native plain text and Markdown editor"
  homepage "https://github.com/fskir/BetterTextEdit"

  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "BetterTextEdit.app"

  caveats <<~EOS
    This build is ad hoc signed and not notarized by Apple.
    macOS may block it. The source formula is available as an alternative.
  EOS
end
