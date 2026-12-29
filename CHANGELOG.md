# Changelog

| Channel | Version | Scope |
| --- | --- | --- |
| [Public release](https://github.com/fskir/BetterTextEdit/releases/tag/v2.0.0) | **2.0.0 · Build 100** | Refined |
| [Previous release](https://github.com/fskir/BetterTextEdit/releases/tag/v1.0.0) | **1.0.0 · Build 49** | First published BetterTextEdit release |

Build numbers identify successive builds within a version. Builds 1–47 used the CoolTextEdit name. Some early experiments shared a build number. The entries below describe the main milestones.

[2.0](#20--macos-integration) · [1.9](#19--local-document-history) · [1.8](#18--extraction-and-conversion) · [1.7](#17--text-layout) · [1.6](#16--advanced-find-and-replace) · [1.5](#15--tab-management) · [1.4](#14--markdown-tables) · [1.3](#13--interactive-markdown) · [1.2](#12--status-bar-and-statistics) · [1.1](#11--sessions-and-recovery) · [1.0](#10--bettertextedit) · [0.9](#09--tools-tabs-and-performance) · [0.8](#08--settings-and-editing) · [0.7](#07--document-metadata) · [0.6](#06--paragraphs-and-search) · [0.5](#05--renaming-and-closing-tabs) · [0.4](#04--encodings-and-windows) · [0.3](#03--markdown-and-keyboard-controls) · [0.2](#02--memory-and-appearance) · [0.1](#01--first-prototype)

## 2.0 — macOS integration

### 2.0.0 · Build 100 — Refined

- Clarify that practice edits are temporary, improve screen reader labels and contrast, make the session preview interactive and smooth the red plus transition.
- Respect existing preferences on upgrade, avoid an extra draft during pending file opens and dismiss the tour on a tab drop.
- Start renaming the selected tab directly on double-click. Localize the remaining document type labels.
- Keep failed tab reopens available for retry. Make long Quick Edit selections scrollable.
- Restore single-presentation batch opening through Launch Services while retaining the dedicated bettertextedit://new command.
- Remove build machine home paths from release binaries. Refresh distribution instructions and Homebrew packages.

### 2.0.0 · Build 99 — Interactive first run

- Practise moving lines, duplicating text and checking off Markdown tasks in an isolated editor. Add localized feedback, a session preview, keyboard navigation and reduced-motion support.

### 2.0.0 · Build 98 — Welcome and setup

- Offer an optional native tour on a clean launch. Reuse session preferences and queue explicit Finder choices. Reopen from Help.

### 2.0.0 · Build 97 — Preserve tabs on drop

- Open dropped files after the drag completes, append new windows to the receiving group and select existing documents without reloading them. Check draft text, selection, undo and unsaved edits on repeated drops.

### 2.0.0 · Build 96 — Tab strip file drops

- Accept file drops directly over native tabs and the add button while leaving clicks and tab interactions to AppKit.

### 2.0.0 · Build 95 — Editable long lines

- Edit very long plain-text lines immediately in the window. Keep layout breaks out of source, clipboard and saved files. Map insertions, deletion, selection and undo back to source offsets.

### 2.0.0 · Build 94 — File opening and long lines

- Open JSON, source files and unfamiliar text extensions through Open and file drops. Accept files on the tab strip and add button.
- Start very long plain-text lines in a fast, selectable preview. Edit original switches to the full text without inserting display breaks.

### 2.0.0 · Build 93 — Compact Find and first-run preferences

- Search within the selection automatically, keep RegEx consistent across languages and fit controls to the window. Update General preferences, tab spacing and per-format system associations.

### 2.0.0 · Build 92 — macOS integration

- Add Finder and plain-text editing services, opt-in file associations and menu bar commands, Dock input, drag export, launcher links and the bte command. Make replacement previews optional, convert spaces to tabs and animate line-number growth. Schedule session checkpoints on demand.

## 1.9 — Local document history

### 1.9.2 · Build 91 — ReFined

- Collect documents from separate launch events and skip paths already delivered by AppKit. Assemble a fresh tab group before showing its selected editor.
- Drain temporary objects between background windows and schedule inactive editor release even when changing tabs in a non-key group.
- Exercise a ten-file launch with a duplicate path, verify a single presentation and check every tab after selection.

### 1.9.2 · Build 90 — ReFined

- Click Col to jump to a character in the current line. Characters opens detailed statistics. Words keeps the quick word count.

### 1.9.2 · Build 89 — Refined

- Check the destination again during safe saves, including Save As, and report conflicts involving replaced files or edited document attributes. Check external changes off the main thread and revisit pending notifications after a sheet closes.
- Preserve recovery copies through interrupted quit decisions and subsequent crashes. Validate current and legacy sessions, coalesce queued checkpoints and exclude explicitly discarded drafts from session backups and Reopen Closed Tab.
- Keep history with the file through renames and atomic saves. A different file at the same path gets separate history. Earlier path-based snapshots remain available with a warning and open in a new tab.
- Preserve literal leading U+FEFF, embedded NUL, mixed line endings, Unicode ranges and explicit encoding hints. Keep paragraph alignment at replacement boundaries and preserve unrecognized metadata fields.
- Protect hidden Markdown, folded sections, code fences, links and table separators. Rebase folds and carets through edits, update affected tables selectively and avoid rewriting rich text fonts on the way back to source.
- Validate the complete replacement preview before changing any tab. Use the original capture values, preserve formatting and undo, search inactive tabs without loading their views and bound expensive regular expressions. Large unstyled literal replacements retain only preview rows.
- Preserve JSON tokens, repeated keys and number precision, handle quoted HTML attributes and balanced URL punctuation, and speed up keyboard layout conversion. Compare large documents in navigable parts with explicit boundaries.
- Cancel stale statistics work, count all selected ranges and release inactive editors after focus changes. Return large Rust buffers directly to macOS. Keep the find bar legible and the status controls accessible in narrow windows across ten languages.
- Expand Rust, FFI and native regression checks. Run performance probes in separate profiles and calibrate the saved toolbar frame against the original measured window size.

### 1.9.1 · Build 88 — Interface localization

- Complete the search, comparison, file conflict and history translations across all ten languages. Size search controls to their labels and test narrow and wide layouts.

### 1.9.1 · Build 87 — Comparison and editing refinements

- Fit search controls into narrow windows, localize new menus, preserve unchanged suffixes in diffs and remove Markdown list markers without altering fenced code.

### 1.9.1 · Build 86 — Document comparison

- Compare open tabs, previous snapshots or disk contents with highlighted insertions, deletions and changes within lines.

### 1.9.0 · Build 85 — Local document history

- Keep up to 30 text snapshots per file, preview them and restore in place or in a new tab. Draft history stays in memory.

## 1.8 — Extraction and conversion

### 1.8.1 · Build 84 — Typography

- Apply typographic quotation marks, em dashes, nonbreaking spaces and ellipses independently.

### 1.8.0 · Build 83 — Extraction and conversion

- Extract links, email addresses and numbers into new tabs. Strip HTML or Markdown, fix English/Russian keyboard layout and minify or format JSON.

## 1.7 — Text layout

### 1.7.2 · Build 82 — Focus and typewriter modes

- Dim surrounding rows and optionally center the insertion line while typing.

### 1.7.1 · Build 81 — Editing guides

- Toggle current-line highlighting, visible whitespace and line-end markers independently in View.

### 1.7.0 · Build 80 — Text layout

- Configure line and paragraph spacing, horizontal and vertical margins and a column limit for wrapped text.

## 1.6 — Advanced find and replace

### 1.6.1 · Build 79 — Search across tabs

- Browse matches across open tabs and review bulk edits before confirming replacement.

### 1.6.0 · Build 78 — Advanced find and replace

- Find and replace multiline text with regular expressions, capture groups, selection scope and escaped tabs or newlines.

## 1.5 — Tab management

### 1.5.1 · Build 77 — External edits

- Detect changes on disk, compare local and external text, block stale writes and optionally reload clean documents.

### 1.5.0 · Build 76 — Tab management

- Reopen the last closed tab with Shift-Command-T and copy a saved tab’s full path from its context menu.

## 1.4 — Markdown tables

### 1.4.4 · Build 75 — Stable text margins

- Keep the left text inset when toggling Wrap Lines or inserting a long line.
- Keep pasted text clear of the line numbers when the gutter grows in an unwrapped document.

### 1.4.4 · Build 74 — Indent empty list items

- Tab now indents an empty list item before its marker and keeps the caret ready for typing. This includes numbered lists and Markdown checklists.

### 1.4.4 · Build 73 — Line numbers after reflow

- Refresh the visible text layout when the number of digits changes. Correct stale top-row positions and keep the last line in view when typing at the bottom.

### 1.4.4 · Build 72 — Center numbers in the visible margin

- Include the editor inset when centering line numbers between the window edge and the start of text. Keep the text position unchanged in new and populated documents.

### 1.4.4 · Build 71 — Line number alignment

- Center the visible shape of each line number within its digit columns, keeping the units column aligned in longer documents.

### 1.4.4 · Build 70 — Select lines by number

- Fix the cramped gap above the final number when the document ends in a line break.
- Click a line number to select the whole logical line, including its line break. Drag up or down to extend the selection across lines.

### 1.4.3 · Build 69 — Compact line numbers

- Size the gutter to the last logical line number. Grow immediately and delay shrinking briefly to keep the text steady during edits.
- Blend the gutter into the editor background and emphasize the current line with semibold digits.

### 1.4.2 · Build 68 — Equal visible tab margins

- Account for the top window border when centering compact tabs and the add button. On Retina displays the row moves down one pixel.

### 1.4.2 · Build 67 — Center compact tabs

- Center the tabs and add button vertically in the compact title bar. Keep the optional drag space on the right.

### 1.4.2 · Build 66 — Compact document tabs

- Restore the single row with native tabs beside the macOS window controls. General settings again offer the classic TextEdit layout and optional drag space after the add button.
- Check one, two and three tabs, restored sessions, window resizing, pinning and detaching tabs.

### 1.4.2 · Build 65 — Markdown editing regressions

- Keep a horizontal rule visible at the end of its line. Reveal just the active quotation line, preserve single-word formatting and delimiter selections, restore the caret across tab switches and keep table stops and quote indents when tab width changes.

### 1.4.1 · Build 64 — Edit tables

- Edit cells in place and use Tab or Shift-Tab to move between them. The context menu inserts or deletes rows and columns, preserving alignment markers and undo history.
- Keep edits at the start of the first data row after the hidden alignment row. Improve fold control contrast and reuse counts when moving the caret.

### 1.4.0 · Build 63 — Markdown tables

- Render top-level Markdown tables with a distinct header, measured column widths and left, center or right alignment. Keep source delimiters intact.

## 1.3 — Interactive Markdown

### 1.3.5 · Build 62 — Fold sections

- Collapse headings through the next heading of equal or higher rank. Preserve nested folds and restore them with the session.

### 1.3.4 · Build 61 — Copy code

- Hover over a code block to copy its body without the fences or language marker.

### 1.3.3 · Build 60 — Quotes and rules

- Draw vertical guides for multiline and nested quotations and render thematic breaks as horizontal lines while retaining editable syntax.

### 1.3.2 · Build 59 — Links

- Command-click a web address or a Markdown link to open it. Other Command-clicks continue to add or remove carets.

### 1.3.1 · Build 58 — Checklists

- Click a task marker to toggle its state. Continuing a checked item starts a new unchecked task.

### 1.3.0 · Build 57 — Focused Markdown editing

- Reveal the innermost heading, quote or inline markup at the caret and translate UTF-16 selections through the source. Keep projection stable during multi-caret operations.

## 1.2 — Status bar and statistics

### 1.2.3 · Build 56 — TXT and MD switch

- Switch editing mode and rename the file together using a coordinated move that preserves metadata and refuses to replace existing files.

### 1.2.2 · Build 55 — Encoding and zoom

- Choose a lossless output encoding and adjust zoom from 50% to 150% in 5% increments with a 100% reset.

### 1.2.1 · Build 54 — Extended statistics

- Click Col for sentences, lines, paragraphs, encoded bytes and estimated minutes at 200 words per minute reading or 130 speaking. Words opens the compact panel.

### 1.2.0 · Build 53 — Interactive status bar

- Enable line and column navigation and live word and character counts for the document or selection under General.

## 1.1 — Sessions and recovery

### 1.1.2 · Build 52 — Crash recovery

- Checkpoint changed sessions every 15 seconds. Verify atomic snapshots, fall back to the previous copy and recover pending edits separately from files on disk.

### 1.1.1 · Build 51 — Local drafts

- Optionally keep unsaved text, formatting, metadata and custom names across quit. Closing a tab explicitly still permits discarding it.

### 1.1.0 · Build 50 — Restore previous session

- Opt in under General to reopen saved files in their window groups, with tab order, pins, active tabs and window frames.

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

### 0.9.8 · Build 42

- Reorganized Edit, Tools and Settings. Made Duplicate Line respect selections. Checked keyboard shortcuts and pinned tab order.

### 0.9.7 · Build 41

- Added optional cursor and scroll restoration in Settings → General. Positions are stored in file extended attributes and ignored if the text has changed.

### 0.9.6 · Build 40

- Added an option to name a draft after its first line. The title follows edits until renamed manually and becomes the suggested filename on first save.

### 0.9.5 · Build 39

- Added Pin Tab and Unpin Tab to View and the tab context menu. Pinned tabs stay on the left and resist accidental closure with ⌘W.

### 0.9.4 · Build 38

- Duplicate creates an independent draft with a “(Duplicate)” suffix without opening a save panel. Added Duplicate and Show in Finder to the tab context menu.

### 0.9.3 · Build 37

- Added Auto-Scroll Horizontally below Wrap Lines for typing with wrapping turned off.

### 0.9.2 · Build 36

- Added logical line numbers in View and Go to Line in Edit, below Find.

### 0.9.1 · Build 35

- Added Smart Clean with five configurable rules for the selection or entire document. A single ⌘Z undoes the cleanup.

### 0.9.0 · Build 34

- Added five case conversions, duplicate line removal and ascending or descending alphabetical and numeric sorting to Tools.

## 0.8 — Settings and editing

### 0.8.9 · Build 33

- Added Superscript and Subscript to Format. Saved ranges in extended attributes and checked them against the file contents when reopening.

### 0.8.8 · Build 32

- Added multiple cursors with ⌘Click. Arrow keys move the cursors together. Esc or a plain click returns to one cursor.

### 0.8.7 · Build 31

- Added a switch in Edit for automatic list continuation. Enter or Backspace on an empty item ends the list.

### 0.8.6 · Build 30

- Tab and ⇧Tab indent and outdent lines while preserving the selection.

### 0.8.5 · Build 29

- Added commands to duplicate a line or selection with ⌘D and move lines with ⌥↑ or ⌥↓.

### 0.8.4 · Build 28

- Grouped Save, Duplicate, Save As and Save to iCloud Drive between the New and Open groups in File.

### 0.8.3 · Build 27

- Removed an empty duplicate Open Recent menu. Kept the system list of recent documents and ⌘O.

### 0.8.2 · Build 26

- Separated commands for creating and opening documents in File.

### 0.8.1 · Build 25

- Added Word Count (⌘⇧C) with word and character totals, including and excluding spaces. Selections show both selection and document totals. Visual Markdown mode counts visible text.

### 0.8.0 · Build 24

- Added a Settings window (⌘,) for appearance, tab width and wrapping. Kept quick controls in View.
- Added a template for up to 20 metadata fields in new TXT and Markdown documents. Editing or clearing defaults leaves existing documents alone.
- Automatically populated fields no longer mark a new document as edited.

## 0.7 — Document metadata

### 0.7.0 · Build 23

- Added File → Metadata with 20 fields for description, authorship and workflow, plus file details and text statistics.
- Apply commits edits, including clearing fields. Both editing and clearing support undo and redo.
- Saved metadata in the `com.cooltextedit.metadata.v1` extended attribute, separate from document text, paragraph alignment and Finder tags.

## 0.6 — Paragraphs and search

### 0.6.4 · Build 22

- Enter resets alignment for a new paragraph. ⇧Enter keeps the current paragraph’s alignment.

### 0.6.3 · Build 21

- Removed Find Next and Find Previous from Edit → Find. Assigned ⌘F to Find and ⌘G to Find and Replace.

### 0.6.2 · Build 20

- Changed alignment shortcuts from Control to ⌘L, ⌘E, ⌘R and ⌘J. Moved Use Selection for Find and Jump to Selection to ⌥⌘E and ⌥⌘J.

### 0.6.1 · Build 19

- Saved alignment in the `com.cooltextedit.alignment` extended attribute without adding markup to TXT or Markdown files.
- Checked the text checksum on open and ignored stale or damaged data. On filesystems without extended attributes, only the text is saved.
- Added undo and redo for alignment changes.

### 0.6.0 · Build 18

- Added left, center, right and justified alignment for the current or selected paragraphs. The first shortcuts used ⌃L, ⌃E, ⌃R and ⌃J.
- Enter starts a paragraph. ⇧Enter inserts a U+2028 line separator within it.
- Alignment initially lasted until the document closed. Center, right and justified alignment enabled wrapping to the window width.

## 0.5 — Renaming and closing tabs

### 0.5.4 · Build 17

- Kept ⌘W for closing the last document and quitting. Stopped intercepting ⌃W.

### 0.5.3 · Build 16

- Made ⌃W and ⌘W behave like ⌘Q for the last document, skipping the prompt for an empty draft. With multiple documents, only the current tab closes.

### 0.5.2 · Build 15

- In dialogs where Delete is the default, pressing Space without modifiers confirms deletion just like Return.

### 0.5.1 · Build 14

- Showed the full filename with a subdued extension during renaming. Selected the stem by default and the full name with ⌘A.
- Allowed extension changes on disk. On first save, recognized text extensions while keeping dates and version numbers in the filename.

### 0.5.0 · Build 13

- Added inline renaming by double-clicking a tab title or the window title for a single document. Return confirms and Esc cancels.
- Used the draft title as the suggested filename. Renaming a saved document also renamed the file on disk, initially preserving the extension.

## 0.4 — Encodings and windows

### 0.4.3 · Build 12

- Skipped the ⌘Q prompt for a single empty untitled document. Hidden Markdown still counts as content. Verified that drafts containing text and saved files retained their prompts.

### 0.4.2 · Build 11

- Fixed two blank tabs appearing when reopening the app after closing all tabs. macOS already created the first one.

### 0.4.1 · Build 10

- Remembered window size and position across closing and reopening a window and across quitting and relaunching the app.

### 0.4.0 · Build 9

- Made UTF-8 without a byte order mark the default. Added detection for UTF-8, Windows-1251 and Mac Cyrillic, with macOS detection for other encodings. File → Reopen with Encoding lets you correct a guess before editing.
- On the first explicit save of a legacy file, Return selects UTF-8. Choosing Keep retains the original encoding until the document closes. Autosave uses the current encoding and offers UTF-8 if a character cannot be represented.

## 0.3 — Markdown and keyboard controls

### 0.3.5 · Build 8

- Made Delete the default when quitting with one document. For a saved file, this closes without another save and leaves the existing file on disk.
- Kept the standard macOS quit workflow for multiple documents. The empty-draft exception arrived in 0.4.3.

### 0.3.4 · Build 7

- Made Return discard a modified, never-saved draft in the close dialog. Cancel keeps it open and Save opens the standard save panel. ⌘S goes directly to that panel.

### 0.3.3 · Build 6

- Pressing ↓ on the last visible line of an unclosed top-level code block at the end of a Markdown document closes the block and moves the cursor below it. ⌘Z reverses the action.

### 0.3.2 · Build 5

- Hid the opening backticks on the first Return. Extended the code background immediately to the empty line containing the cursor and to each subsequent line.
- Backspace on the first empty line restores the opening backticks. Typing after a closing fence continues outside the block.

### 0.3.1 · Build 4

- Added rounded inline code backgrounds and full-width code blocks spanning empty lines. Both use an 11-point CIE L* lightness difference from the editor background while retaining the text font and color.

### 0.3.0 · Build 3

- Reused a limited set of inactive Markdown views, reduced copying between Rust and AppKit, narrowed undo ranges and reduced temporary startup allocations. The ten-file memory test still showed a higher footprint than the 0.2.0 appearance build.
- Tried configurable tabs or spaces, then settled on inserting a single tab character. The setting controls its displayed width of 2, 4 or 8 spaces. Backspace removes the tab in one step.
- Added a persistent Wrap Lines setting and horizontal scrolling when wrapping is off.
- Fixed the plain text font changing when switching visual Markdown mode.

## 0.2 — Memory and appearance

### 0.2.0 · Build 2

- Released TextKit 2 views and Markdown projections for inactive tabs while keeping text, selection, scroll position, zoom and undo history. Undo began storing only the changed source ranges.
- Increased the default monospaced font from 12 to 18 pt and added a Dock icon with system appearance variants.

## 0.1 — First prototype

### 0.1.0 · Build 1

- The earliest surviving build was a native editor for Apple silicon. It became the baseline for later memory comparisons.
