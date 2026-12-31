<div align="center">
  <img src="assets/app-icon.png" alt="Peggy App Icon" width="128" height="128" />
  <h1>Peggy</h1>
  <p><strong>Everything you need, pegged at the edge.</strong></p>
  <p>
    <a href="https://github.com/ZhangChen0302/Peggy/releases"><img src="https://img.shields.io/github/v/release/ZhangChen0302/Peggy?include_prereleases&label=Release" alt="Release" /></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-6.0%2B-F05138?logo=swift&logoColor=white" alt="Swift 6.0+" />
    <a href="LICENSE"><img src="https://img.shields.io/github/license/ZhangChen0302/Peggy" alt="License: GPL-3.0" /></a>
    <a href="https://github.com/ZhangChen0302/Peggy/actions/workflows/ci.yml"><img src="https://github.com/ZhangChen0302/Peggy/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  </p>
  <p><a href="https://github.com/ZhangChen0302/Peggy/releases"><strong>Download for macOS 14+ · Apple Silicon and Intel</strong></a></p>
  <p>
    <a href="README.md">简体中文</a> · <strong>English</strong>
  </p>
</div>

---

Bring your pointer to the edge of the screen to reach a clipboard entry, pin a screenshot or pick up a draft. Choose the tools you use, arrange them on the board and resize each one. Peggy is a native macOS app built with Swift, SwiftUI and AppKit, with no third-party dependencies.

### Why Peggy?

A workshop **pegboard** keeps your favorite tools within reach. A **peg** gives each one a home. Add a little *-y* and you get **Peggy**. We call the tools *Pegs* and the shortcuts to your favorite apps *Hooks*.

**Design principles** — Keep idle work light, load tools on demand and release resources after use. You choose what to enable and which shortcuts to bind. [Roadmap](ROADMAP.md)

<div align="center">
  <table>
    <tr>
      <td align="center">
        <img src="assets/preview-light.png" alt="Peggy Light Mode" width="320" /><br />
        <sub>Light Appearance (Warm White)</sub>
      </td>
      <td align="center">
        <img src="assets/preview-dark.png" alt="Peggy Dark Mode" width="320" /><br />
        <sub>Dark Appearance</sub>
      </td>
    </tr>
  </table>
</div>

## 🎬 Peggy in action

### Point out an error

Press ⌃⌥S to select an area. Add a rectangle, arrow or mosaic and press Return to copy. For a long log, choose scrolling capture and scroll down. Done copies the full image. Edit opens it for annotation.

<p align="center"><img src="assets/screenshot.gif" width="828" alt="Highlighting an API error with a box, an arrow, text and a mosaic" /></p>

### Compare two screenshots

Keep the overview on the left and zoom into a detail on the right. Connect them with an arrow, then copy the visible area or export the whole canvas, including content offscreen.

<p align="center"><img src="assets/board.gif" width="980" alt="Zooming into one card and connecting details across two cards" /></p>

### Find a query you copied earlier

Enable clipboard history, press ⌃⌥V and type SELECT. Press Space to preview and Return to confirm. The default action copies the entry to your clipboard.

<p align="center"><img src="assets/clipboard.gif" width="680" alt="Filtering clipboard history by SELECT and previewing a SQL query" /></p>

## ✨ Highlights

- **Edge-Triggered Pegboard & Quick Bar**: Dock to any screen edge with hover-to-open board, hover quick bar, or pinned quick bar modes — plus customizable global hotkeys.
- **Flexible Grid Layout**: 4–8 column grid with per-widget resizing, multiple switchable board presets, and drag-and-drop hooks for apps, files, and folders.
- **14 Built-in Pegs**: Screenshot & scrolling capture, visual board/collage, clipboard history, offline OCR, text translation, live screen ink, to-do list, file drop shelf, color sampler, scratchpad, JSON tools, text diff, QR tools, and keep-awake.
- **Cross-Peg Workflows & Drag-and-Drop**: Send captures directly to OCR, translation, pin-to-screen, drop shelf, or visual board; drag images or text straight onto peg tiles.
- **Native, Lightweight & Privacy-First**: No accounts, no telemetry, no forced cloud sync. Clipboard history, OCR, to-do, and drop shelf stay strictly on your Mac.

## 🧩 Built-in Pegs

| Peg | Default Shortcut | Highlights |
| --- | :---: | --- |
| **Screenshot & Scroll Capture** | `⌃⌥S` | Region & scrolling capture, annotations (arrow/box/pen/mosaic/text/numbering), pin floating preview |
| **Board** | Customizable | Tabbed boards, undoable clear, multi-image canvas, independent zoom, image-bound & connector annotations, PNG/JPEG/PDF collage export |
| **Clipboard History** | `⌃⌥V` | Text, images, links, colors; instant search, Space preview, favorites, paste queue, app exclusions |
| **Offline OCR** | `⌃⌥O` | On-device Chinese & English text recognition via Apple Vision with editable review window |
| **Translation** | `⌃⌥T` | Selection or input translation with Youdao, Apple, DeepL, and OpenAI-compatible AI endpoints |
| **Live Screen Ink** | `⌃⌥D` | Draw directly on top of your desktop, pass-through clicks, capture annotated screen |
| **To-Do** | Customizable | Inline editing, natural-language reminders, quick-bar hover preview |
| **Drop Shelf** | `⌃⌥F` | Batch collect files, folders, text, links, and images; drag out together or zip |
| **Color Sampler** | `⌃⌥I` | Pixel-nudging eyedropper, continuous sampling, grouped palettes & CSS variable export |
| **JSON Tools** | Custom | Tabs, tree view, field search, JSONPath, formatting, escaping and mind maps |
| **Text Diff** | Custom | Compare two texts locally with aligned lines, inline highlights and change navigation |
| **Scratchpad** | `⌃⌥N` | Multi-page temporary notes, pin on top, JSON format/minify, timestamp converter |
| **QR Code** | `⌃⌥Q` | Generate PNG QR codes and scan single or multiple codes via capture, paste, or drop |
| **Keep Awake** | `⌃⌥K` | Prevent sleep on a timer with optional keep-display-awake mode |

### Editing session recovery

Settings → Data Management controls recovery for Scratchpad, JSON tabs and Text Diff. By default, Peggy starts saving a local snapshot about 0.6 seconds after an edit and asks before restoring after an unexpected quit. Pending edits may be lost. Recovery includes draft names, page order, selected tabs, raw text and comparison options. Undo history and mind map layouts are excluded.

A normal quit removes the snapshot unless you enable automatic restoration. The plaintext file at `~/Library/Application Support/Peggy/Recovery/session.json` has owner-only permissions and is excluded from configuration exports. Turn recovery off before editing sensitive data to delete the snapshot and stop further writes without clearing open editors.

### JSON tools

Edit in one pane. Use ⌘T for a new tab. Text from clipboard history, drops or Scratchpad opens a new tab if the current one has content. Code view shows line numbers and highlights the active line. Click a line number or its chevron to fold or expand a multiline object or array. Nested folds are preserved. Copy All includes hidden content. Editing the source expands all folds. Format single-line JSON first. Format or minify from the toolbar. The More menu contains escaping, unescaping and indentation settings. Use ⌘Z to undo.

Use ⌘F for case-insensitive field search or enter a path such as `$.items[0]`, `$.items[*].name`, `$..id` or `$["a.b"]`. Click a match to locate it in the tree. Copy a node’s path or JSON value from its row. This JSONPath subset supports filters and slices. Tabs survive window closure and are cleared on normal quit by default.

<p align="center"><img src="assets/json-tool.png" width="850" alt="Peggy JSON" /></p>
<p align="center"><img src="assets/json-tree.png" width="850" alt="Peggy JSON tree" /></p>

Filter active items with `$.items[?(@.price >= 10 && @.active == true)].name`. Use `$.items[1:5:2]` for indices 1 and 3, `$.items[-3:]` for the last three, or `$.items[::-1]` to reverse the array.

Switch between Code, Tree and Mind Map at the top right of the current tab. Zoom at the pointer with the wheel or a pinch, drag empty space or the root to pan, click the percentage to reset to 100%, or fit the map to the window. Drag a node to move its subtree. Press ⌘Z to undo or use Auto Layout to reset positions. Each tab remembers positions, collapsed branches, viewport, selection and undo history when returning from code, formatting or editing values. Code changes to node paths, order or container types reset the layout. Clearing the document, closing the tab or quitting Peggy discards the saved state. Use ± to toggle a branch or choose a depth for the whole map. Click a node to copy its JSONPath and use the footer to copy its JSON value. Press Esc to return.

Double-click a node or choose Edit in the footer to rename a field, change a value or switch between string, number, boolean and null. Drag the title bar to move the editor or its edges to resize it. Use Fit Content to resume automatic sizing after a manual resize. Return inserts a new line, ⌘Return saves and Esc cancels. Enter strings without quotes. Rename object and array fields directly and edit their children individually. Saving updates the code, tree and paths, preserves manual layout and clears the map search. Press ⌘Z to undo edits and moves in order.

Press ⌘F in the map to find a key, value or JSONPath such as `$.items[?(@.price > 100)].name`. The map expands the relevant branch and centers the match. Use ⌘G and ⇧⌘G for the next and previous results. Searching leaves the clipboard unchanged. Exported images omit search highlights.

Long labels wrap. For text over 1,024 characters, select the node to view its full content. Large documents start with deeper branches folded. Objects and arrays with more than 40 children have a page menu with a Show All option. Search jumps to the matching page and array indices stay unchanged.

PNG exports include expanded nodes outside the viewport and only the current page of paginated branches. Fold branches or switch to paging if the image is too large. Screenshots include visible Peggy windows, including the drawer, quick bar, hints and clipboard history. Scrolling captures exclude only their own border, controls and preview. Screen annotations are composited separately on export. Check for sensitive values before sharing.

<p align="center"><img src="assets/json-map.png" width="850" alt="Interactive JSON mind map" /></p>
<p align="center"><img src="assets/json-node-edit.png" width="850" alt="JSON node editor" /></p>
<p align="center"><img src="assets/json-paged.png" width="850" alt="JSON array pagination" /></p>
<p align="center"><img src="assets/json-card.png" width="460" alt="JSON mind map" /></p>

### Compare two texts

Type or paste on either side to see changes inline. Both panes stay editable with independent undo and synchronized vertical scrolling. In text mode, Changes Only adds a live summary below the editors. Alternatively, send two entries from clipboard history or the scratchpad’s text tools to compare automatically. Use ⌘G and ⇧⌘G to move between changes. Text survives window closure and is cleared on normal quit by default.

Choose **JSON** to highlight changed values and added or removed fields directly in both editors. Long lines wrap automatically. Open the change list to jump to a path. **Format** indents both panes and orders matching keys in the revision like the original, keeping new keys at the end of each object. Array order stays intact. Alignment gaps are visual only. Undo formatting in each pane with ⌘Z. Click a gutter chevron to fold or expand a multiline object or array in both panes. Folded sections flag hidden changes. Jumping to a change reveals it automatically. Format single-line JSON first. Object key order and formatting are ignored. Arrays use indices. Numbers are compared as exact decimals. Duplicate object keys prompt you to switch to text mode. **Ignore case** applies to string values only in JSON mode. **Changes only** keeps navigation and original text line numbers. Copy always uses the original input.

<p align="center"><img src="assets/text-diff.png" width="850" alt="Compare two configuration files with inline changes" /></p>

<p align="center"><img src="assets/json-diff.png" width="740" alt="Inline JSON field changes" /></p>

[See synchronized JSON folding](assets/json-folded-diff.png)

## 📦 Installation

### Download DMG (Recommended)

Download the latest `Peggy-x.x.x-universal.dmg` (Apple Silicon & Intel, requires **macOS 14.0+**) from [Releases](https://github.com/ZhangChen0302/Peggy/releases), open the DMG, and drag **Peggy.app** into **Applications**.

Download the matching .sha256 file alongside the DMG. In the download directory, verify both files before installing (example for beta.3).

```bash
shasum -a 256 -c Peggy-0.1.0-beta.3-universal.dmg.sha256
```

The build is ad-hoc signed and has not been notarized by Apple. Stop if verification fails or macOS reports damage. For an unidentified developer warning, see [Apple’s guidance](https://support.apple.com/en-us/102445).

**Upgrading** — Quit Peggy before replacing the previous version. Older local development builds use a separate identifier. To switch to the public build, export your configuration under Settings → Data Management first. Import it after switching to restore layout and shortcuts. Credentials and privacy preferences are excluded. Run only one copy at a time.

### Build from Source

Requires **macOS 14+** and Xcode 16+ (Swift 6, macOS 15 SDK or later):

```bash
git clone https://github.com/ZhangChen0302/Peggy.git
cd Peggy
swift test
./scripts/build.sh
open .build/Peggy.app
```

To build a universal DMG locally:

```bash
PEGGY_UNIVERSAL=1 ./scripts/package-dmg.sh
# Artifacts are generated in .build/dist/
```

## 🛡️ Privacy

- **Zero accounts & zero telemetry.**
- **Clipboard recording is opt-in** with configurable excluded apps and retention limits, stored locally only.
- **OCR and QR recognition** run 100% offline on-device.
- **Network requests** for translation are user-initiated. No translation history is saved. You can open GitHub forms from Settings → About. Disable prefilling before opening to omit the app version, macOS version and chip type. Review before submitting.

## 🤝 Community

[Report a bug](https://github.com/ZhangChen0302/Peggy/issues/new?template=bug_report.yml) · [Improve usability](https://github.com/ZhangChen0302/Peggy/issues/new?template=experience.yml) · [Suggest a feature](https://github.com/ZhangChen0302/Peggy/issues/new?template=feature_request.yml)

Search [existing issues](https://github.com/ZhangChen0302/Peggy/issues?q=is%3Aissue) first. Public reports should use synthetic or redacted examples. Do not post API keys, private screenshots or vulnerability details. See [Security](SECURITY.md) for private reports.

[Roadmap](ROADMAP.md) · [Contributing](CONTRIBUTING.md) · [Code of conduct](CODE_OF_CONDUCT.md)

## 📄 License

Licensed under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE).
