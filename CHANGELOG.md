# Changelog

[BetterTextEdit 1.0.0](https://github.com/fskir/BetterTextEdit/releases/tag/v1.0.0) was the first public release.
Earlier entries document private builds of **CoolTextEdit**, the original name of the project.
Several builds shared a version number. The build numbers below distinguish them where recorded.

[1.0](#10--bettertextedit) · [0.9](#09--tools-tabs-and-performance) · [0.8](#08--settings-and-editing) · [0.7](#07--document-metadata) · [0.6](#06--paragraphs-and-search) · [0.5](#05--renaming-and-closing-tabs) · [0.4](#04--encodings-and-windows) · [0.3](#03--markdown-and-keyboard-controls) · [0.2](#02--memory-and-appearance) · [0.1](#01--first-prototype)

## 1.0 — BetterTextEdit

### 1.0.0 · Build 49 — First public release

- Reduced memory use by drawing the icon directly in the Dock tile and deferring window backing creation. Applied the editor theme before opening documents.
- In the final local benchmark, physical memory footprint fell from 36.44 to 33.49 MiB for one TXT file and from 65.66 to 53.09 MiB for ten compared with Build 48. Idle CPU fell from 0.53% to 0.07% of one core.
- The editor was ready for input in 424 ms, down from 439 ms. This missed the 400 ms target. Six of seven performance checks passed. These figures describe a single test setup and vary between runs.

### 1.0.0 · Build 48 — A new name

- Renamed CoolTextEdit to BetterTextEdit throughout the app, menus and help in all ten languages. Kept the bundle identifier, preferences, window restoration key and extended attributes compatible with earlier builds.
- Replaced the dependency on system TextEdit artwork with light and dark ruled-paper icons bearing a red plus. Finder uses the light icon. The Dock follows the running editor’s appearance.

## 0.9 — Tools, tabs and performance

### 0.9.9 · Build 47 — Ten languages

- Added English, Russian, Spanish, French, German, Italian, Brazilian Portuguese, Simplified Chinese, Japanese and Korean.
- Follow macOS language preferences at launch. Choose a language or return to the system default in Settings → General, then relaunch.
- Localized menus, settings, editor commands, messages, statistics and metadata labels. Stored preference and metadata keys stayed unchanged.

### 0.9.9 · Build 46 — Opening groups of files

- When launching with multiple files, create each background tab’s editor only when selected. In a repeat test with ten TXT files, line numbers on and wrapping off, physical footprint fell from 73.14 MiB in Build 45 to 51.88 MiB.
- Stopped drawing line numbers below the viewport using TextKit 2 coordinates. In a 3,000-line test, 95th-percentile Page Down processing time fell from 107.94 to 14.28 ms. This measures processing through the graphics transaction, not time to display a frame.
- Improved width estimates for simple monospaced lines containing typographic punctuation. Complex text still uses system layout.

### 0.9.9 · Build 45 — Missing line numbers

- Fixed line numbers disappearing at the top of a document. When the viewport corner fell inside the margin, TextKit could report the end of the file, triggering a count of every line.
- On 65,536 lines, the ruler pass dropped from 7.17 to 0.49 ms. Tested five line separators, wrapping, scrolling, code backgrounds in both themes and exiting a code block with ↓.

### 0.9.9 · Build 44 — Faster editing

- After parsing Markdown, compare styles and update only affected paragraphs when possible. Stopped resetting the font across the entire formatted document.
- Skipped full layout for short, unwrapped monospaced lines known to fit. Retained system layout for wide or complex lines.
- Reused the visible range when unloading a tab. Reduced repeated work in long string comparisons, undo and redo, and extended attribute handling for the same text snapshot.

### 0.9.9 · Build 43 — Release candidate

- Fixed hidden Markdown syntax being lost during case conversion, cleanup and line operations. Disabled automatic list continuation in code blocks.
- Added regression checks for undoing formatting, preserving multiple cursors across tab unloading and clearing stale extended attributes after atomic saves.
- Sped up sentence case conversion and reduced repeated work when reading text, drawing line numbers and building menus.
- Refined Settings labels and spacing. Highlighted the current line number.

### 0.9.8

- Reorganized Edit, Tools and Settings. Made Duplicate Line respect selections. Checked keyboard shortcuts and pinned tab order.

### 0.9.7

- Added optional cursor and scroll restoration in Settings → General. Positions are stored in file extended attributes and ignored if the text has changed.

### 0.9.6

- Added an option to name a draft after its first line. The title follows edits until renamed manually and becomes the suggested filename on first save.

### 0.9.5

- Added Pin Tab and Unpin Tab to View and the tab context menu. Pinned tabs stay on the left and resist accidental closure with ⌘W.

### 0.9.4

- Duplicate creates an independent draft with a “(Duplicate)” suffix without opening a save panel. Added Duplicate and Show in Finder to the tab context menu.

### 0.9.3

- Added Auto-Scroll Horizontally below Wrap Lines for typing with wrapping turned off.

### 0.9.2

- Added logical line numbers in View and Go to Line in Edit, below Find.

### 0.9.1

- Added Smart Clean with five configurable rules for the selection or entire document. A single ⌘Z undoes the cleanup.

### 0.9.0

- Added five case conversions, duplicate line removal and ascending or descending alphabetical and numeric sorting to Tools.

## 0.8 — Settings and editing

### 0.8.9

- Added Superscript and Subscript to Format. Saved ranges in extended attributes and checked them against the file contents when reopening.

### 0.8.8

- Added multiple cursors with ⌘Click. Arrow keys move the cursors together. Esc or a plain click returns to one cursor.

### 0.8.7

- Added a switch in Edit for automatic list continuation. Enter or Backspace on an empty item ends the list.

### 0.8.6

- Tab and ⇧Tab indent and outdent lines while preserving the selection.

### 0.8.5

- Added commands to duplicate a line or selection with ⌘D and move lines with ⌥↑ or ⌥↓.

### 0.8.4

- Grouped Save, Duplicate, Save As and Save to iCloud Drive between the New and Open groups in File.

### 0.8.3

- Removed an empty duplicate Open Recent menu. Kept the system list of recent documents and ⌘O.

### 0.8.2

- Separated commands for creating and opening documents in File.

### 0.8.1

- Added Word Count (⌘⇧C) with word and character totals, including and excluding spaces. Selections show both selection and document totals. Visual Markdown mode counts visible text.

### 0.8.0

- Added a Settings window (⌘,) for appearance, tab width and wrapping. Kept quick controls in View.
- Added a template for up to 20 metadata fields in new TXT and Markdown documents. Editing or clearing defaults leaves existing documents alone.
- Automatically populated fields no longer mark a new document as edited.

## 0.7 — Document metadata

### 0.7.0

- Added File → Metadata with 20 fields for description, authorship and workflow, plus file details and text statistics.
- Apply commits edits, including clearing fields. Both editing and clearing support undo and redo.
- Saved metadata in the `com.cooltextedit.metadata.v1` extended attribute, separate from document text, paragraph alignment and Finder tags.

## 0.6 — Paragraphs and search

### 0.6.4

- Enter resets alignment for a new paragraph. ⇧Enter keeps the current paragraph’s alignment.

### 0.6.3

- Removed Find Next and Find Previous from Edit → Find. Assigned ⌘F to Find and ⌘G to Find and Replace.

### 0.6.2

- Changed alignment shortcuts from Control to ⌘L, ⌘E, ⌘R and ⌘J. Moved Use Selection for Find and Jump to Selection to ⌥⌘E and ⌥⌘J.

### 0.6.1

- Saved alignment in the `com.cooltextedit.alignment` extended attribute without adding markup to TXT or Markdown files.
- Checked the text checksum on open and ignored stale or damaged data. On filesystems without extended attributes, only the text is saved.
- Added undo and redo for alignment changes.

### 0.6.0

- Added left, center, right and justified alignment for the current or selected paragraphs. The first shortcuts used ⌃L, ⌃E, ⌃R and ⌃J.
- Enter starts a paragraph. ⇧Enter inserts a U+2028 line separator within it.
- Alignment initially lasted until the document closed. Center, right and justified alignment enabled wrapping to the window width.

## 0.5 — Renaming and closing tabs

### 0.5.4

- Kept ⌘W for closing the last document and quitting. Stopped intercepting ⌃W.

### 0.5.3

- Made ⌃W and ⌘W behave like ⌘Q for the last document, skipping the prompt for an empty draft. With multiple documents, only the current tab closes.

### 0.5.2

- In dialogs where Delete is the default, pressing Space without modifiers confirms deletion just like Return.

### 0.5.1

- Showed the full filename with a subdued extension during renaming. Selected the stem by default and the full name with ⌘A.
- Allowed extension changes on disk. On first save, recognized text extensions while keeping dates and version numbers in the filename.

### 0.5.0

- Added inline renaming by double-clicking a tab title or the window title for a single document. Return confirms and Esc cancels.
- Used the draft title as the suggested filename. Renaming a saved document also renamed the file on disk, initially preserving the extension.

## 0.4 — Encodings and windows

### 0.4.3

- Skipped the ⌘Q prompt for a single empty untitled document. Hidden Markdown still counts as content. Verified that drafts containing text and saved files retained their prompts.

### 0.4.2

- Fixed two blank tabs appearing when reopening the app after closing all tabs. macOS already created the first one.

### 0.4.1

- Remembered window size and position across closing and reopening a window and across quitting and relaunching the app.

### 0.4.0

- Made UTF-8 without a byte order mark the default. Added detection for UTF-8, Windows-1251 and Mac Cyrillic, with macOS detection for other encodings. File → Reopen with Encoding lets you correct a guess before editing.
- On the first explicit save of a legacy file, Return selects UTF-8. Choosing Keep retains the original encoding until the document closes. Autosave uses the current encoding and offers UTF-8 if a character cannot be represented.

## 0.3 — Markdown and keyboard controls

### 0.3.5

- Made Delete the default when quitting with one document. For a saved file, this closes without another save and leaves the existing file on disk.
- Kept the standard macOS quit workflow for multiple documents. The empty-draft exception arrived in 0.4.3.

### 0.3.4

- Made Return discard a modified, never-saved draft in the close dialog. Cancel keeps it open and Save opens the standard save panel. ⌘S goes directly to that panel.

### 0.3.3

- Pressing ↓ on the last visible line of an unclosed top-level code block at the end of a Markdown document closes the block and moves the cursor below it. ⌘Z reverses the action.

### 0.3.2

- Hid the opening backticks on the first Return. Extended the code background immediately to the empty line containing the cursor and to each subsequent line.
- Backspace on the first empty line restores the opening backticks. Typing after a closing fence continues outside the block.

### 0.3.1

- Added rounded inline code backgrounds and full-width code blocks spanning empty lines. Both use an 11-point CIE L* lightness difference from the editor background while retaining the text font and color.

### 0.3.0

- Reused a limited set of inactive Markdown views, reduced copying between Rust and AppKit, narrowed undo ranges and reduced temporary startup allocations. The ten-file memory test still showed a higher footprint than the 0.2.0 appearance build.
- Tried configurable tabs or spaces, then settled on inserting a single tab character. The setting controls its displayed width of 2, 4 or 8 spaces. Backspace removes the tab in one step.
- Added a persistent Wrap Lines setting and horizontal scrolling when wrapping is off.
- Fixed the plain text font changing when switching visual Markdown mode.

## 0.2 — Memory and appearance

### 0.2.0

- Released TextKit 2 views and Markdown projections for inactive tabs while keeping text, selection, scroll position, zoom and undo history. Undo began storing only the changed source ranges.
- Increased the default monospaced font from 12 to 18 pt and added a Dock icon with system appearance variants.

## 0.1 — First prototype

### 0.1.0

- The earliest surviving build was a native editor for Apple silicon. It became the baseline for later memory comparisons.
