<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/Dark.png">
    <img alt="BetterTextEdit" src="assets/Light.png" width="104">
  </picture>
</p>

<h1 align="center">BetterTextEdit</h1>
<p align="center">Write in Markdown. Edit the source. Keep a plain text file.</p>
<p align="center">
  <strong>macOS 26+ · Apple silicon · 1.0.0</strong><br>
  <a href="https://github.com/fskir/BetterTextEdit/releases/download/v1.0.0/BetterTextEdit-1.0.0-arm64.dmg">Download DMG</a> ·
  <a href="https://github.com/fskir/BetterTextEdit/releases/download/v1.0.0/BetterTextEdit-1.0.0-arm64.zip">Download ZIP</a> ·
  <a href="#install">Homebrew</a> ·
  <a href="https://fskir.github.io/BetterTextEdit/">Website</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

> [!IMPORTANT]
> Downloads are ad hoc signed and **not notarized by Apple**. Gatekeeper may block the app. You can [build locally](#build-locally) or use the Homebrew source formula.

![Field notes in visual Markdown mode with dark appearance](docs/images/markdown.png)

BetterTextEdit is a native macOS editor for notes, plain text and Markdown.
Press **⌘⇧M** to switch between formatted text and the underlying Markdown in the same window.
The file stays readable in other editors.

<details>
<summary><strong>See the same note in source mode</strong> · Light appearance with line numbers</summary>

![The Markdown source for Field notes](docs/images/source.png)

</details>

## Everyday editing

| Task | Shortcut |
| --- | --- |
| Add another cursor | ⌘Click |
| Return to one cursor | Esc or click |
| Duplicate a line | ⌘D |
| Move lines | ⌥↑ / ⌥↓ |
| Indent or outdent a selection | Tab / ⇧Tab |
| Find or replace | ⌘F / ⌘G |
| Count words and characters | ⌘⇧C |
| Switch tabs | ⌃Tab / ⌃⇧Tab |

- **Clean up text.** Sort lines, remove duplicates and change case from the Tools menu.
- **Work with older files.** Open UTF-8, Windows Cyrillic and Mac Cyrillic text. If detection misses, use File → Reopen with Encoding.
- **Keep your place.** Pin tabs and optionally remember the cursor and scroll position. Metadata, paragraph alignment and saved positions use extended attributes. Some transfer and sync tools strip them.
- **Use your language.** Choose English, Russian, Spanish, French, German, Italian, Brazilian Portuguese, Simplified Chinese, Japanese or Korean. The default follows macOS.

<details>
<summary><strong>Settings</strong> · Language, appearance, tabs and document defaults</summary>

<img src="docs/images/settings.png" alt="General and editor preferences" width="510">

</details>

## Install

Choose one method. Quit CoolTextEdit before switching. Both versions use the same preferences and session storage.

**DMG or ZIP.** Open the [release](https://github.com/fskir/BetterTextEdit/releases/tag/v1.0.0), download one archive and drag BetterTextEdit into Applications. SHA-256 checksums are included on the release page.

**Homebrew.** Add this project's custom tap once.

```sh
brew tap fskir/bettertextedit https://github.com/fskir/BetterTextEdit.git
```

Build from source and launch from Terminal with the formula.

```sh
brew install --formula fskir/bettertextedit/bettertextedit
bettertextedit
```

Alternatively, install the prebuilt app with the cask. The same Gatekeeper warning applies.

```sh
brew install --cask fskir/bettertextedit/bettertextedit
```

## Build locally

Requires macOS 26 or newer on Apple silicon, Xcode Command Line Tools, Rust, Cargo and Python 3.

```sh
git clone --branch v1.0.0 https://github.com/fskir/BetterTextEdit.git
cd BetterTextEdit
cargo fetch --locked
cargo test --locked --offline
CT_SKIP_BUDGETS=1 zsh scripts/build.sh
open build/BetterTextEdit.app
```

AppKit and TextKit 2 handle windows and editing. Rust handles Markdown parsing and text range mapping. The internal crate name and bundle identifier retain the original CoolTextEdit names for compatibility.

Run the optional performance suite with `python3 scripts/perf_check.py build/BetterTextEdit.app` in a dedicated desktop session. It drives the UI and requires Accessibility access.

## The story behind BetterTextEdit

One day I saw TextEdit using 3 GB of memory on my Mac. I wondered how much memory a small native editor would need for the way I work.

I started building CoolTextEdit with Rust and AppKit. I wanted to keep the familiar feel of TextEdit and spend less time switching apps to clean up a list or edit Markdown. One of the biggest memory improvements came from a simple observation about tabs. When I open ten files, I only need to see one of them right away.

By Build 49, CoolTextEdit had become BetterTextEdit 1.0.0, its first public release.

[Follow the project from the first prototype to 1.0.0 →](CHANGELOG.md)

## License and acknowledgements

Created by Kirill Grablin with assistance from ChatGPT and Codex.
BetterTextEdit is an independent project inspired by Apple's TextEdit. It is not affiliated with or endorsed by Apple Inc.

Read the [English and Russian licensing notes](LICENSING.md) before use.
The original software and documentation are under [MIT](LICENSE).
The [icon artwork](assets/LICENSE) has separate terms. See also
[third-party notices](THIRD_PARTY_NOTICES.md) and [trademarks](TRADEMARKS.md).
