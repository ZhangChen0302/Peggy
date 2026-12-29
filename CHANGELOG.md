# Changelog

All notable changes to **Peggy** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed
- Finishing a scrolling capture now copies the full image and releases the screenshot session immediately. Choose Edit to annotate or save instead.

## [0.1.0-beta.1] - 2026-12-29

### Added
- Initial public open-source release of **Peggy** for macOS 14+.
- Edge-docked customizable pegboard with quick bar, multi-preset layouts, and per-widget resizing.
- 12 built-in pegs: Screenshot & Scrolling Capture, Visual Board, Clipboard History, Offline OCR, Translation, Live Screen Ink, To-Do, File Drop Shelf, Color Sampler, Scratchpad, QR Code, and Keep Awake.
- Cross-peg drag-and-drop and action pipelines.
- Automated GitHub Actions CI (`swift test`) and Universal DMG release pipeline.
