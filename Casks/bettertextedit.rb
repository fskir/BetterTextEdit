cask "bettertextedit" do
  version "2.0.0"
  sha256 "e5e7cfef6b56144ed0b5ef1c149d98ebc76a986e7c95c6def51a0381eec61cb6"

  url "https://github.com/fskir/BetterTextEdit/releases/download/v#{version}/BetterTextEdit-#{version}-arm64.dmg"
  name "BetterTextEdit"
  desc "Native plain text and Markdown editor"
  homepage "https://github.com/fskir/BetterTextEdit"

  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "BetterTextEdit.app"
  binary "#{appdir}/BetterTextEdit.app/Contents/Resources/bte"

  caveats <<~EOS
    This build is ad hoc signed and not notarized by Apple.
    macOS may block it. The source formula is available as an alternative.
  EOS
end
