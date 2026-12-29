<div align="center">
  <img src="assets/app-icon.png" alt="Peggy App Icon" width="128" height="128" />
  <h1>Peggy</h1>
  <p><strong>Everything you need, pegged at the edge.</strong></p>
  <p>
    <a href="https://github.com/ZhangChen0302/Peggy/releases"><img src="https://img.shields.io/github/v/release/ZhangChen0302/Peggy?include_prereleases&label=Release" alt="Release" /></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.10+" />
    <a href="LICENSE"><img src="https://img.shields.io/github/license/ZhangChen0302/Peggy" alt="License: GPL-3.0" /></a>
    <a href="https://github.com/ZhangChen0302/Peggy/actions/workflows/ci.yml"><img src="https://github.com/ZhangChen0302/Peggy/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  </p>
  <p>
    <a href="README.md">简体中文</a> · <strong>English</strong>
  </p>
</div>

---

**Peggy** is a native macOS productivity suite built purely with **Swift + SwiftUI + AppKit** and zero third-party dependencies. It brings everyday tools — screenshot & annotation, moodboard/collage canvas, clipboard history, on-device OCR, translation, color picker, drop shelf, quick to-do, and more — onto a customizable **edge-docked pegboard**.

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

## ✨ Highlights

- **Edge-Triggered Pegboard & Quick Bar**: Dock to any screen edge with hover-to-open board, hover quick bar, or pinned quick bar modes — plus customizable global hotkeys.
- **Flexible Grid Layout**: 4–8 column grid with per-widget resizing, multiple switchable board presets, and drag-and-drop hooks for apps, files, and folders.
- **12 Built-in Pegs**: Screenshot & scrolling capture, visual board/collage, clipboard history, offline OCR, text translation, live screen ink, to-do list, file drop shelf, color sampler, scratchpad, QR tools, and keep-awake.
- **Cross-Peg Workflows & Drag-and-Drop**: Send captures directly to OCR, translation, pin-to-screen, drop shelf, or visual board; drag images or text straight onto peg tiles.
- **Native, Lightweight & Privacy-First**: No accounts, no telemetry, no forced cloud sync. Clipboard history, OCR, to-do, and drop shelf stay strictly on your Mac.

## 🧩 Built-in Pegs

| Peg | Default Shortcut | Highlights |
| --- | :---: | --- |
| **Screenshot & Scroll Capture** | `⌃⌥S` | Region & scrolling capture, annotations (arrow/box/pen/mosaic/text/numbering), pin floating preview |
| **Board** | Customizable | Multi-image canvas, independent zoom, image-bound & connector annotations, PNG/JPEG/PDF collage export |
| **Clipboard History** | `⌃⌥V` | Text, images, links, colors; instant search, Space preview, favorites, paste queue, app exclusions |
| **Offline OCR** | `⌃⌥O` | On-device Chinese & English text recognition via Apple Vision with editable review window |
| **Translation** | `⌃⌥T` | Selection or input translation with Youdao, Apple, DeepL, and OpenAI-compatible AI endpoints |
| **Live Screen Ink** | `⌃⌥D` | Draw directly on top of your desktop, pass-through clicks, capture annotated screen |
| **To-Do** | Customizable | Inline editing, natural-language reminders, quick-bar hover preview |
| **Drop Shelf** | `⌃⌥F` | Batch collect files, folders, text, links, and images; drag out together or zip |
| **Color Sampler** | `⌃⌥I` | Pixel-nudging eyedropper, continuous sampling, grouped palettes & CSS variable export |
| **Scratchpad** | `⌃⌥N` | Multi-page temporary notes, pin on top, JSON format/minify, timestamp converter |
| **QR Code** | `⌃⌥Q` | Generate PNG QR codes and scan single or multiple codes via capture, paste, or drop |
| **Keep Awake** | `⌃⌥K` | Prevent sleep on a timer with optional keep-display-awake mode |

## 📦 Installation

### Download DMG (Recommended)

Download the latest `Peggy-x.x.x-universal.dmg` (Apple Silicon & Intel, requires **macOS 14.0+**) from [Releases](https://github.com/ZhangChen0302/Peggy/releases), open the DMG, and drag **Peggy.app** into **Applications**.

> **Gatekeeper warning on first launch?**
> Because open-source builds are currently unsigned/unnotarized with Apple Developer ID, macOS may flag the app on first launch. After moving it to `/Applications`, clear the quarantine flag once:
> ```bash
> xattr -cr /Applications/Peggy.app
> ```

### Build from Source

Requires **macOS 14+** and Xcode command-line tools (Swift 5.10+):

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
- **Network requests** occur only when you invoke a translation provider; no translation history is persisted.

## 🤝 Contributing

Bug reports, feature ideas, and pull requests are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) for local development and testing steps.

## 📄 License

Licensed under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE).
