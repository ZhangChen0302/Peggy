# Contributing to Peggy

感谢你关注并参与 **Peggy** 的开发！欢迎中文或英文反馈。修正文档、补充复现步骤和改进键盘操作都能帮到项目。

## 从哪里开始

1. [搜索已有反馈](https://github.com/ZhangChen0302/Peggy/issues?q=is%3Aissue)，包括已关闭的问题。遇到相同问题时，在原讨论下补充新信息。
2. [选择反馈表单](https://github.com/ZhangChen0302/Peggy/issues/new/choose)。功能出错选「Bug 反馈」，已有功能用起来别扭选「体验改进」，新需求选「功能建议」。一次讨论一个问题。
3. 首次参与可查看 [good first issue](https://github.com/ZhangChen0302/Peggy/labels/good%20first%20issue)。大改动请先对照[路线图](ROADMAP.md)，在 Issue 中讨论思路，避免重复劳动。小修正可直接提交 PR。
4. 请遵守[社区行为准则](CODE_OF_CONDUCT.md)。漏洞按[安全指引](SECURITY.md)私下处理。公开示例请使用虚构数据，移除账号、密钥、内部域名和真实剪贴板内容。

## 环境要求

- macOS 14.0+
- Xcode 16+ / Swift 6.0+ / macOS 15 SDK+

## 本地开发与构建

```bash
# 运行核心单元测试
swift test

# 构建本地 Peggy.app（产物位于 .build/Peggy.app）
./scripts/build.sh

# 单独检查真实窗口首帧和交互重绘，需要图形桌面
./scripts/build.sh --smoke-test --render-only
./scripts/build.sh --smoke-test --render-only --dark-appearance

# 完整冒烟测试会先在独立进程中运行浅色窗口绘制检查
./scripts/build.sh --smoke-test

# 本地打包通用架构 DMG（产物位于 .build/dist/）
PEGGY_UNIVERSAL=1 ./scripts/package-dmg.sh
```

> 重新构建前，请先从菜单栏退出正在运行的 Peggy 实例。

## 洞洞板界面规范

- 复用 [PeggyControls.swift](Sources/Peggy/PeggyControls.swift) 中的组件。工具图标用 `PegGlyph`，挂件库、快捷栏、单格卡片分别使用 24、30、38 pt。颜色由挂件决定，用户选择的强调色用于选中、固定和拖放反馈。
- 卡片使用 `pegCard`，圆角 15 pt。标题栏和编辑工具使用 `PeggyButtonStyle`。图标按钮用 `actionHint` 说明操作，保留键盘捷径。悬停和按压不改变布局，遵循系统的「减少动态效果」设置。
- 快捷栏工具位为 44 pt，两端操作沿排列方向各占 42 pt。内容放得下时不滚动。板面网格尺寸以 `BoardMetrics` 为准，拖放提示不能遮挡命中区域。
- 修改后用 `--smoke-test --appearance-only` 检查浅色、深色、主题切换和横竖快捷栏，用 `--smoke-test --layout-only` 检查选择、换位、缩放和撤销。

## 提交规范

- 请从 `main` 拉取功能或修复分支（如 `feat/xxx`、`fix/xxx`）。
- 推荐遵循 [Conventional Commits](https://www.conventionalcommits.org/) 风格，例如：
  - `feat: 支持自定义快捷栏图标间距`
  - `fix: 修复多屏切换时浮窗位置偏移`
  - `docs: 补充翻译接口配置说明`
- 提交代码 PR 前请确保 `swift test` 全部通过，且 `./scripts/build.sh` 可以正常构建。

## 提交与评审

- 外部贡献者请先 Fork，基于最新 main 创建分支。每个 PR 聚焦一个改动，目标分支选本仓库 main。
- 写明如何验证、结果和未测部分。界面改动可附脱敏截图。仅修改文档时检查链接和排版即可。
- 新增挂件时，在 [RenderSmoke.swift](Sources/Peggy/RenderSmoke.swift) 的 `Peg.allCases` 遍历中提供安全的打开方式和重绘操作。可调整大小的工具窗口默认改变宽度，浮层应模拟一次内容变化。使用合成数据和测试剪贴板，避免读取桌面、真实选区或调用在线服务。
- 窗口检查只读取测试窗口内容区。窗口未显示、内容区空白、操作后画面未变化或进程崩溃都会使测试失败。这项检查无法判断文字是否截断、颜色或排版是否正确，仍需结合专项测试和人工检查。CI 分别运行浅色和深色检查。
- 例如，修改设置页可运行 `./scripts/build.sh --smoke-test --settings-only`。测试会打开窗口，建议在单独的桌面进行。
- 用 `Refs #12` 引用有关讨论，完整解决时再用 `Closes #12`。合并与公开发布可能有时间差，请以 [Releases](https://github.com/ZhangChen0302/Peggy/releases) 为准。

## English quick start

Search open and closed issues before [filing a report](https://github.com/ZhangChen0302/Peggy/issues/new/choose). Discuss large changes first. Review the [roadmap](ROADMAP.md), [conduct guidelines](CODE_OF_CONDUCT.md) and [security policy](SECURITY.md). Never post secrets, real clipboard data or vulnerability details publicly.

Fork the repository and branch from main. On macOS 14+ with Xcode 16+ and the macOS 15 SDK or later, run `swift test` and `./scripts/build.sh`. Quit Peggy before rebuilding the local app. For documentation-only changes, check links and formatting. Open a focused PR against main with test steps, results, limitations and redacted UI examples where applicable.
