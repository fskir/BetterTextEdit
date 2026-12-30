<h1 align="center">
  <img src=".github/readme/coast.svg" width="100%" alt="BetterTextEdit — A native plain-text and Markdown editor for Mac">
</h1>

<p align="center">
  <strong><a href="https://fskir.github.io/BetterTextEdit/#demo">Try the web demo</a></strong> &nbsp; · &nbsp;
  <strong><a href="#install">Download for Mac</a></strong> &nbsp; · &nbsp;
  <a href="#everyday-editing">Shortcuts</a> &nbsp; · &nbsp;
  <a href="RELEASE.md">What’s new</a>
</p>

BetterTextEdit is a native Mac editor for notes, checklists and tables. Press <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>M</kbd> to switch between formatted Markdown and source in the same window. Both views edit the same plain-text file.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/2.0/en/markdown.png">
  <img src="docs/images/2.0/en/source.png" alt="A weekend by the sea, a Markdown note with a packing checklist in BetterTextEdit">
</picture>

<details>
<summary><strong>Compare both views</strong> · The same note, side by side</summary>

| Markdown source | Formatted Markdown |
| --- | --- |
| [![Plain text with Markdown punctuation and line numbers](docs/images/2.0/en/source.png)](docs/images/2.0/en/source.png) | [![Formatted headings and interactive checkboxes](docs/images/2.0/en/markdown.png)](docs/images/2.0/en/markdown.png) |

</details>

## BetterTextEdit or TextEdit?

- **For lists**, paste text from several messages, remove duplicate lines and sort the result from the Tools menu.
- **For drafts**, restore open tabs, search across them and compare local versions of a note.
- **For rich text**, RTFD attachments or Word documents, keep Apple TextEdit handy.

## Install

**macOS 26 or later · Apple silicon · [2.0.0 (Build 100)](https://github.com/fskir/BetterTextEdit/releases/tag/v2.0.0)**

> [!IMPORTANT]
> Downloads are ad hoc signed and **not notarized by Apple**. Gatekeeper may block the app. You can [build locally](#build-locally) or use the Homebrew source formula.

[**Download DMG**](https://github.com/fskir/BetterTextEdit/releases/download/v2.0.0/BetterTextEdit-2.0.0-arm64.dmg) &nbsp; · &nbsp; [Download ZIP](https://github.com/fskir/BetterTextEdit/releases/download/v2.0.0/BetterTextEdit-2.0.0-arm64.zip) &nbsp; · &nbsp; [Verify your download](INSTALL.md)

Save your work and quit earlier copies. Open the DMG or unpack the ZIP, then drag BetterTextEdit into Applications. The app keeps the original CoolTextEdit bundle identifier and preferences.

<details>
<summary><strong>Install with Homebrew</strong> · Source formula or prebuilt cask</summary>

Add the custom tap once.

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

</details>

**First launch.** Choose **Keep current apps** to leave Finder defaults alone. Try three short exercises under **Help → Welcome to BetterTextEdit**. Practice text is discarded when you leave the exercise.

**Draft recovery.** Sessions and local history stay on this Mac. Discarding a draft removes it. Keep a separate backup of important files.

## Everyday editing

| Task | Shortcut |
| --- | --- |
| Toggle Markdown view | ⌘⇧M |
| Add another cursor | ⌘Click |
| Return to one cursor | Esc or click |
| Duplicate a line | ⌘D |
| Move lines | ⌥↑ / ⌥↓ |
| Indent or outdent a selection | Tab / ⇧Tab |
| Find or replace | ⌘F / ⌘G |
| Count words and characters | ⌘⇧C |
| Switch tabs | ⌃Tab / ⌃⇧Tab |

- **Change case.** Select text and choose a conversion from the Tools menu.
- **Work with older files.** Open UTF-8, Windows Cyrillic and Mac Cyrillic text. If detection misses, use File → Reopen with Encoding.
- **Keep your place.** Pin tabs and optionally remember the cursor and scroll position. Metadata, paragraph alignment and saved positions use extended attributes. Some transfer and sync tools strip them.
- **Use your language.** Choose English, Russian, Spanish, French, German, Italian, Brazilian Portuguese, Simplified Chinese, Japanese or Korean. The default follows macOS.

<details>
<summary><strong>Settings</strong> · Language, appearance, tabs and document defaults</summary>

<img src="docs/images/2.0/en/settings.png" alt="General and editor preferences" width="510">

</details>

<details>
<summary><strong>Search, replacement previews and long lines</strong></summary>

Find automatically scopes searches to the selected text. Choose All Tabs to search across documents. Open JSON and other text files with ⌘O or drop them on the tab strip or + button. Plain-text documents with very long lines open ready to edit. Layout breaks stay out of copies and saved files. Advanced operations such as Find can still trigger full-document layout.

Replace All applies directly by default. Enable replacement previews in Settings → General. Hold Option while clicking to preview once. Tools → Convert → Spaces to Tabs replaces each full group of 2, 4 or 8 spaces using the configured tab width, including spaces inside lines.

</details>

## From Finder to a finished note

| Start here | What happens |
| --- | --- |
| Finder → select a folder → Services | Create a TXT file without overwriting an existing file, or open the folder’s text files in tabs. Subfolders, hidden files and symlinks are skipped. |
| Finder → select text files → Services | Open them or merge their on-disk contents into an unsaved document, separated by a blank line. |
| An editable selection → Services → Quick Edit | Edit plain text and apply it back in apps that support returning text. Formatting is discarded on apply. |
| Dock | Drop files to open them. Drag selected text from compatible apps to create a document. |
| Option-drag a tab | Export the current text as a UTF-8 copy, including unsaved edits. |
| Settings → System Integration | Check a format to request a change, uncheck it to restore its previous app, or enable the menu bar icon. Recommendations do not change defaults. |

<details>
<summary><strong>Terminal, Raycast and Spotlight</strong></summary>

Homebrew installs the `bte` command. For manual installs, add a symlink to its bundled `Contents/Resources/bte` in a directory on your PATH. Run `bte notes.txt`, `bte --new` or `ls | bte -`. The last form uses a macOS temporary text file. For Raycast, import `scripts/bte-raycast.sh` as a Script Command. For Spotlight, build a small launcher with `osacompile -o ~/Applications/BTE.app scripts/spotlight.applescript` in an existing Applications directory. Both shortcuts use `bettertextedit://new`.

</details>

## Build locally

For a checkout or extracted source archive, run `zsh scripts/check.sh` from the repository root. This checks version metadata, runs Rust tests, builds the app, and runs the AppKit and localization probes. It opens temporary windows. Logs are in `build/checks/<version>-<build>/`. On a desktop available for testing, `CT_EXTENDED_CHECKS=1 zsh scripts/features_smoke.sh` also exercises keyboard events in a test application, 100 MiB comparisons and repeated document lifecycles.

Requires macOS 26 or newer on Apple silicon, Xcode Command Line Tools, Rust, Cargo and Python 3.

```sh
git clone --branch v2.0.0 https://github.com/fskir/BetterTextEdit.git
cd BetterTextEdit
cargo fetch --locked
cargo test --locked --offline
CT_SKIP_BUDGETS=1 zsh scripts/build.sh
open build/BetterTextEdit.app
```

AppKit and TextKit 2 handle windows and editing. Rust handles Markdown parsing and text range mapping. The internal crate name and bundle identifier retain the original CoolTextEdit names for compatibility.

Run the optional performance suite with `python3 scripts/perf_check.py build/BetterTextEdit.app` in a dedicated desktop session. It drives the UI and requires Accessibility access. The suite verifies the input, signs a measurement copy with a separate preferences domain and records both executable hashes. It checks the actual window size after toolbar calibration.

## The story behind BetterTextEdit

One day I saw TextEdit using 3 GB of memory on my Mac. I wondered how much memory a small native editor would need for the way I work.

I started building CoolTextEdit with Rust and AppKit. I wanted to keep the familiar feel of TextEdit and spend less time switching apps to clean up a list or edit Markdown. One of the biggest memory improvements came from a simple observation about tabs. When I open ten files, I only need to see one of them right away.

By Build 49, CoolTextEdit had become BetterTextEdit 1.0.0, its first public release.

[Browse the full build history →](CHANGELOG.md)

## Support development

If BetterTextEdit helps you write, you can [leave a one-time tip on Lava.top](https://fskir.github.io/BetterTextEdit/#support).

## License and acknowledgements

Created by Kirill Grablin with assistance from ChatGPT and Codex.
BetterTextEdit is an independent project inspired by Apple's TextEdit. It is not affiliated with or endorsed by Apple Inc.

Read the [English and Russian licensing notes](LICENSING.md) before use.
The original software and documentation are under [MIT](LICENSE).
The [icon artwork](assets/LICENSE) has separate terms. See also
[third-party notices](THIRD_PARTY_NOTICES.md) and [trademarks](TRADEMARKS.md).

<p align="center">
  <a href="https://fskir.github.io/BetterTextEdit/">Website</a> ·
  <a href="https://fskir.github.io/BetterTextEdit/#faq">FAQ</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="#install">Download</a>
</p>
