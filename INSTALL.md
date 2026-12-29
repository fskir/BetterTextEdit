# Install BetterTextEdit 2.0.0

Use an Apple silicon Mac running macOS 26 or newer. Close earlier copies and save important work. BetterTextEdit uses the same preferences and data locations as previous versions. Avoid running two versions at the same time.

## DMG or ZIP

1. Download the DMG or ZIP and SHA256SUMS from the [release](https://github.com/fskir/BetterTextEdit/releases/tag/v2.0.0). Check the matching line with `shasum -a 256 BetterTextEdit-2.0.0-arm64.dmg`, substituting the ZIP name if needed. Stop if it differs.
2. Open the DMG and drag BetterTextEdit to Applications, then eject the disk. For ZIP, unpack it and move the extracted app to Applications.
3. Launch from Applications. Skip the tour with **Start writing**. To leave existing file associations unchanged, select **Keep current apps**. You can request or reverse individual changes under Settings → System Integration if the previous app remains available.

The app has a local ad hoc signature. It is not signed with Developer ID or notarized by Apple. Checksums and local signature verification check integrity only. If Gatekeeper blocks the download, use a local build. Keep macOS security protections enabled.

## Build from source

Install Xcode Command Line Tools, a current stable Rust toolchain with Cargo and Python 3. Extract the release source archive and open its top-level folder in Terminal, or clone the v2.0.0 tag.

```sh
cargo fetch --locked
cargo test --locked --offline --lib
CT_SKIP_BUDGETS=1 zsh scripts/build.sh
codesign --verify --deep --strict build/BetterTextEdit.app
open build/BetterTextEdit.app
```

The build uses local cached crates after the fetch. It signs the app locally. For full validation run `zsh scripts/check.sh` on an available desktop. Run `python3 scripts/perf_check.py build/BetterTextEdit.app` separately for the seven performance budgets.

## Homebrew

```sh
brew tap fskir/bettertextedit https://github.com/fskir/BetterTextEdit.git
brew install --formula fskir/bettertextedit/bettertextedit
```

Run `bettertextedit` or `bte notes.txt`. To use the prebuilt app instead, install with `brew install --cask fskir/bettertextedit/bettertextedit`. Choose one variant because both supply `bte`. The cask has the same signature limitations as the DMG.

## Data and removal

Draft recovery and history are stored locally. Text files remain in their original locations. Some metadata and layout settings use extended attributes that may be lost when transferred. Save drafts as files before removing the app. Restore desired associations in System Integration first. Quit the app, then remove the application or uninstall the matching Homebrew variant. Keep local data until you have verified your backups.
