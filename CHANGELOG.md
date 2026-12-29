# Changelog

All notable changes to **Peggy** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0-beta.2] - 2026-12-29

长截图点「完成」即可复制整张长图，随后可以立即再次截图。需要标注或另存时，请选「编辑」。

### Changed
- Added walkthroughs for screenshot annotation, board comparisons and clipboard search.
- Kept the public app identifier stable and preserved the original local identifier on in-place development builds.

### Fixed
- Fixed native DMG packaging on macOS Bash 3.2 and verified both architectures before packaging Universal builds.
- Finishing a scrolling capture now copies the full image and releases the screenshot session immediately. Choose Edit to annotate or save instead.

## [0.1.0-beta.1] - 2026-12-29

### Added
- Initial public open-source release of **Peggy** for macOS 14+.
- Edge-docked customizable pegboard with quick bar, multi-preset layouts, and per-widget resizing.
- 12 built-in pegs: Screenshot & Scrolling Capture, Visual Board, Clipboard History, Offline OCR, Translation, Live Screen Ink, To-Do, File Drop Shelf, Color Sampler, Scratchpad, QR Code, and Keep Awake.
- Cross-peg drag-and-drop and action pipelines.
- Automated GitHub Actions CI (`swift test`) and Universal DMG release pipeline.
