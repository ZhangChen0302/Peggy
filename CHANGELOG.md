# Changelog

All notable changes to **Peggy** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0-beta.3] - 2026-12-31

### 新功能
- 画板支持多页标签，清屏后可按 ⌘Z 撤销。
- 新增文本对比和 JSON 工具。左右两侧可直接编辑，JSON 支持按字段对齐、联动折叠和差异跳转。还可以用交互脑图查看、搜索和编辑节点。
- 草稿纸、JSON 和文本对比支持异常退出恢复。默认在本机暂存明文副本，正常退出时清除。处理敏感内容前可在「设置 → 数据管理」关闭恢复。
- 在「设置 → 关于」中可打开 GitHub 反馈表单。

### 体验与修复
- 各挂件采用独立配色，优化拖放反馈、悬停提示和编辑窗口。
- 截图可包含 Peggy 自己的窗口。修复取色时可能发生的崩溃，改进长截图、文件中转和画板的稳定性。

### Highlights
- Multi-page boards with undoable clearing, live side-by-side diff, JSON formatting, synchronized folding and editable mind maps.
- Scratchpad, JSON and diff recovery uses local plaintext snapshots by default. Normal quit clears them. Disable recovery in Settings → Data Management before editing sensitive data.
- Improved tool icons and screenshot capture, fixed a color picker crash and added GitHub feedback links.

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
