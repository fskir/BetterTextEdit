class Bettertextedit < Formula
  desc "Native plain text and Markdown editor for macOS"
  homepage "https://github.com/fskir/BetterTextEdit"
  url "https://github.com/fskir/BetterTextEdit.git", tag: "v2.0.0"
  version "2.0.0"

  depends_on "rust" => :build
  depends_on arch: :arm64
  depends_on macos: :tahoe

  resource "bitflags" do
    url "https://static.crates.io/crates/bitflags/bitflags-2.13.2.crate"
    sha256 "3ded4057c258ba199e2d26386d3af3780957ecaee6c4ef4041c6b4b8b97c0b06"
  end

  resource "memchr" do
    url "https://static.crates.io/crates/memchr/memchr-2.8.3.crate"
    sha256 "cf8baf1c55e62ffcace7a9f06f4bd9cd3f0c4beb022d3b367256b91b87513d98"
  end

  resource "pulldown-cmark" do
    url "https://static.crates.io/crates/pulldown-cmark/pulldown-cmark-0.13.6.crate"
    sha256 "3db2be46835f013dd3f4fa7f5f7402c537787b54ebb6fe2b94bbdd7e2669bb7b"
  end

  resource "unicase" do
    url "https://static.crates.io/crates/unicase/unicase-2.10.0.crate"
    sha256 "357cc3acc6a036009fd6c973ed009037c732d60d0b4f6c673e9041497482a28f"
  end

  def install
    resources.each do |crate|
      dest = buildpath/"vendor"/crate.name
      crate.stage { dest.install Dir["*"] }
      (dest/".cargo-checksum.json").write JSON.generate("files" => {}, "package" => crate.checksum.hexdigest)
    end
    (buildpath/".cargo").mkpath
    (buildpath/".cargo/config.toml").write <<~TOML
      [source.crates-io]
      replace-with = "vendored"
      [source.vendored]
      directory = "vendor"
    TOML
    ENV.delete("CARGO_TARGET_DIR")
    ENV["CT_SKIP_BUDGETS"] = "1"
    system "/bin/zsh", "scripts/build.sh"
    prefix.install "build/BetterTextEdit.app"
    bin.install_symlink prefix/"BetterTextEdit.app/Contents/Resources/bte"
    bin.mkpath
    (bin/"bettertextedit").write <<~SH
      #!/bin/sh
      exec /usr/bin/open -a "#{opt_prefix}/BetterTextEdit.app" "$@"
    SH
    chmod 0755, bin/"bettertextedit"
  end

  test do
    assert_match "bte", shell_output("#{bin}/bte --help")
    system "/usr/bin/codesign", "--verify", "--strict", prefix/"BetterTextEdit.app"
  end
end
