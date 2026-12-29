# Contributing to Peggy

感谢你关注并参与 **Peggy** 的开发！

## 环境要求

- macOS 14.0+
- Xcode 16+ / Swift 6.0+ / macOS 15 SDK+

## 本地开发与构建

```bash
# 运行核心单元测试
swift test

# 构建本地 Peggy.app（产物位于 .build/Peggy.app）
./scripts/build.sh

# 运行内置冒烟测试（使用独立临时标识，不影响个人配置）
./scripts/build.sh --smoke-test

# 本地打包通用架构 DMG（产物位于 .build/dist/）
PEGGY_UNIVERSAL=1 ./scripts/package-dmg.sh
```

> 重新构建前，请先从菜单栏退出正在运行的 Peggy 实例。

## 提交规范

- 请从 `main` 拉取功能或修复分支（如 `feat/xxx`、`fix/xxx`）。
- 推荐遵循 [Conventional Commits](https://www.conventionalcommits.org/) 风格，例如：
  - `feat: 支持自定义快捷栏图标间距`
  - `fix: 修复多屏切换时浮窗位置偏移`
  - `docs: 补充翻译接口配置说明`
- 提交 PR 前请确保 `swift test` 全部通过，且 `./scripts/build.sh` 可以正常构建。

## 问题反馈

提交 Bug 时请尽量附上：
1. macOS 版本与芯片类型（Apple Silicon / Intel）
2. Peggy 版本号
3. 复现步骤与相关权限状态（屏幕录制 / 辅助功能）
