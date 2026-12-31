<div align="center">
  <img src="assets/app-icon.png" alt="Peggy App Icon" width="128" height="128" />
  <h1>Peggy · 洞洞板</h1>
  <p><strong>随手挂在屏幕边缘的洞洞板 · Everything you need, pegged at the edge.</strong></p>
  <p>
    <a href="https://github.com/ZhangChen0302/Peggy/releases"><img src="https://img.shields.io/github/v/release/ZhangChen0302/Peggy?include_prereleases&label=Release" alt="Release" /></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-6.0%2B-F05138?logo=swift&logoColor=white" alt="Swift 6.0+" />
    <a href="LICENSE"><img src="https://img.shields.io/github/license/ZhangChen0302/Peggy" alt="License: GPL-3.0" /></a>
    <a href="https://github.com/ZhangChen0302/Peggy/actions/workflows/ci.yml"><img src="https://github.com/ZhangChen0302/Peggy/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  </p>
  <p><a href="https://github.com/ZhangChen0302/Peggy/releases"><strong>下载 Mac 预览版 · macOS 14+ · 支持 Apple Silicon 和 Intel</strong></a></p>
  <p>
    <strong>简体中文</strong> · <a href="README_en.md">English</a>
  </p>
</div>

---

把鼠标移到屏幕边缘，找回刚才复制的代码，钉一张截图，或接着写一页草稿。你可以自己挑选工具、摆放位置、调整大小。Peggy 使用 Swift、SwiftUI 和 AppKit 原生开发，无第三方依赖。

### 为什么叫 Peggy？

想象一下工作台前的洞洞板（**pegboard**）。常用的剪刀挂在手边，卷尺挪到顺手的位置，空出来的地方留给下一件工具。

板上用来挂东西的小钉子叫 **peg**，加个亲切的 *-y*，就有了 **Peggy**。在这块屏幕边缘的洞洞板上，截图、取字、草稿纸是「挂件」，用来启动常用 App 的入口叫「挂钩」。

**设计原则**　常驻轻量，按需加载，用完释放。哪些工具要开启、用什么快捷键，都由你决定。[查看路线图](ROADMAP.md)

<div align="center">
  <table>
    <tr>
      <td align="center">
        <img src="assets/preview-light.png" alt="Peggy 浅色模式" width="320" /><br />
        <sub>浅色外观（暖白默认主题）</sub>
      </td>
      <td align="center">
        <img src="assets/preview-dark.png" alt="Peggy 深色模式" width="320" /><br />
        <sub>深色外观</sub>
      </td>
    </tr>
  </table>
</div>

## 🎬 看看 Peggy 怎么用

### 标出报错位置

按 ⌃⌥S 框选，画框、加箭头、打码，按回车复制。遇到超出一屏的日志，选「长截图」后向下滚动，点「完成」直接复制整张长图。需要继续标注时选「编辑」。

<p align="center"><img src="assets/screenshot.gif" width="828" alt="在截图中框出 API 报错，添加箭头、说明和马赛克" /></p>

### 把两张图放在一起讲清楚

把截图加入画板，保留左图全貌，放大右图细节，再用箭头连接两处。讨论结束后，复制当前视野，或导出包含视野外内容的完整画布。

<p align="center"><img src="assets/board.gif" width="980" alt="画板上两张卡片独立缩放，跨图箭头连接细节" /></p>

### 找回刚才复制的 SQL

开启剪贴板记录后，按 ⌃⌥V，输入 SELECT 缩小范围。按空格预览，回车确认。默认只复制到剪贴板。

<p align="center"><img src="assets/clipboard.gif" width="680" alt="在示例剪贴板记录中搜索 SELECT 并预览 SQL" /></p>

## ✨ 核心特点

- **边缘触发展开 + 快捷栏**：支持停靠屏幕四边，可选「触边展开整板」「触边显示快捷栏」「常驻快捷栏」三种交互方式，也能通过全局快捷键直接调用。
- **自由网格编排**：支持 4–8 列自适应网格，每个挂件可独立调整宽高，多套洞洞板模板按场景一键切换；应用、文件与文件夹可直接拖入挂上板面。
- **14 个开箱即用的内置挂件**：覆盖截图、画板、剪贴板、取字、翻译、待办、文件中转、取色、草稿纸、JSON 工具、文本对比、二维码、屏幕标注、防休眠。
- **跨挂件无缝联动 & 拖放**：截图可直接钉屏、取字翻译、识别二维码或送入画板拼图；剪贴板图片/文字可直接拖到洞洞板对应挂件触发动作。
- **原生轻量 & 隐私优先**：纯原生构建，无后台账号体系、不强制云同步；剪贴板、OCR 识别、待办、文件中转均在本地完成。

## 🧩 内置挂件一览

| 挂件 | 默认快捷键 | 主要能力 |
| --- | :---: | --- |
| **截图 & 长截图** | `⌃⌥S` | 框选截图、滚动长截图、矩形/箭头/画笔/马赛克/文字/序号标注、钉屏浮窗 |
| **画板** | 可自定 | 多画板标签切换、清屏与撤销、多图自由摆放、独立缩放、图内/连线标注、自动排版、导出 PNG / JPEG / PDF 拼图 |
| **剪贴板历史** | `⌃⌥V` | 文本/图片/链接/色值历史、关键词搜索、空格预览、收藏分组、队列粘贴、应用排除 |
| **本地取字 (OCR)** | `⌃⌥O` | 本机离线识别中英文、交互式校对窗、一键送入翻译/草稿/二维码 |
| **划词翻译** | `⌃⌥T` | 划词或输入翻译，支持有道/Apple/DeepL 及 OpenAI 兼容 AI 接口并行对照 |
| **屏幕标注** | `⌃⌥D` | 实时在桌面任意窗口上绘图批注，支持穿透操作下层窗口与一键截屏 |
| **待办清单** | 可自定 | 板面内编辑、自然语言时间提醒（如「明天下午三点开会」）、快捷栏悬停预览 |
| **文件中转** | `⌃⌥F` | 分批收集文件/文件夹/图片/链接，整批拖出、预览、打包 ZIP |
| **取色与色板** | `⌃⌥I` | 逐像素微调取色、单次/连续取色、收藏色板并复制 CSS 变量 |
| **JSON 工具** | 可自定义 | 多标签编辑、树形浏览、字段搜索、JSONPath、格式化、转义和脑图导出 |
| **文本对比** | 可自定义 | 左右对照、行内高亮、差异跳转、忽略行首尾空白 |
| **草稿纸** | `⌃⌥N` | 临时多页文本草稿、置顶、JSON 格式化/压缩、时间戳转本地时间 |
| **二维码** | `⌃⌥Q` | 文字/网址生成 PNG 二维码，支持框选/粘贴/拖入一图多码识别 |
| **防休眠** | `⌃⌥K` | 一键防休眠、定时时长、可选保持屏幕常亮 |

### 跨挂件联动

| 起点 | 支持直接流转到 |
| --- | --- |
| 截图工具条「…」 | 取字并翻译、识别二维码、放入文件中转 |
| 画板右键「使用原图」 | 取字校对、取字并翻译、识别二维码、钉屏、放入文件中转 |
| 剪贴板历史右键图片 | 取字校对、取字并翻译、识别二维码、钉屏、加入画板、继续标注 |
| 剪贴板历史右键文字 | 送到翻译、JSON 工具、文本对比、新建草稿、生成二维码 |
| 拖放图片 / 文字到洞洞板 | 拖到画板追加图片、拖到取字/二维码即时识别、拖到草稿纸新建页、拖到翻译预填 |

### 编辑内容恢复

在「设置 → 数据管理 → 编辑内容恢复」管理草稿纸、JSON 标签和文本对比。默认编辑后约 0.6 秒开始保存本机副本。异常退出后，下次启动会询问是否恢复，提示中不显示正文。最近尚未写入的修改可能丢失。恢复包含草稿名称、页序、当前页、JSON 原文和对比选项，不含撤销记录或脑图布局。

正常退出默认删除副本，也可开启下次自动恢复。恢复文件以明文存放在 `~/Library/Application Support/Peggy/Recovery/session.json`，限制为当前用户读写，不随配置导出。处理敏感内容前可关闭恢复，删除副本并停止写入，窗口中的编辑内容仍然保留。

### JSON 工具

单栏直接编辑。点「＋」或按 ⌘T 新建标签。当前页有内容时，从剪贴板历史、拖放或草稿纸送入的文本会另开一页。代码视图带行号和当前行高亮。点击行号或旁边的箭头，可折叠和展开多行对象或数组。嵌套折叠会保留，复制全文包含隐藏内容。修改原文后自动展开。单行 JSON 可先点「格式化」。工具栏可直接格式化或压缩，转义、反转义与缩进选项在「更多」里。⌘Z 可撤销编辑。

按 ⌘F 搜索字段名，不区分大小写。也可以输入 JSONPath，例如 `$.items[0]`、`$.items[*].name`、`$..id` 或 `$["a.b"]`。点击匹配项定位到树中的节点，行尾可复制路径或 JSON 值。支持常用 JSONPath 子集。

| 查询 | 结果 |
| --- | --- |
| `$.items[?(@.price >= 10 && @.active == true)].name` | 价格至少为 10 且已启用的商品名 |
| `$.items[?(@.sku)]` | 存在 sku 字段的商品，包括值为 null 的情况 |
| `$.items[1:5:2]` | 下标 1 和 3 的商品 |
| `$.items[-3:]` / `$.items[::-1]` | 最后三项 / 倒序排列 |

在右上角切换「代码」「树形」「脑图」，查看同一标签的不同视图。滚轮或捏合围绕指针缩放，拖空白或根节点平移画布。拖动其他节点可移动整条分支，连线自动跟随。⌘Z 撤销拖动，「自动布局」恢复默认排布。每个标签独立记住布局、折叠、视野、选中节点和撤销记录。切回代码、格式化或只修改字段值后，重新打开脑图会恢复布局。在代码里改变节点路径、顺序或容器类型时重新排布。清空内容、关闭标签或退出 Peggy 会清除记录。点击倍率恢复 100%，「适应窗口」回到全图。点节点右侧的 ± 收放单个分支，也可以从「层级」批量展开。点击节点会将 JSONPath 写入剪贴板，底栏可复制该节点的 JSON 值。按 Esc 返回。

双击节点或点底栏「编辑」可改字段名、修改值或切换字符串、数字、布尔和空值类型。节点编辑窗口可拖动标题栏移动，也可拖动边缘调整大小。窗口按内容自动调整，手动缩放后点「适应内容」恢复自动调整。回车换行，⌘↩ 保存，Esc 取消。字符串无需外层引号。对象和数组可改字段名，内部内容通过子节点编辑。保存会同步更新代码、树形视图和 JSONPath，保留手动布局并清除脑图搜索。⌘Z 按顺序撤销编辑和拖动。

在脑图中按 ⌘F 搜索字段名或值，也可以输入 JSONPath，例如 `$.items[?(@.price > 100)].name`。匹配节点会自动展开所在分支并居中。按 ⌘G 跳到下一个，⇧⌘G 返回上一个。搜索不会复制内容，导出图片不带高亮。

长字段自动换行，超过 1024 个字符的节点可选中后点「查看全文」。大文档默认折叠深层分支。超过 40 项的数组或对象按页展开，可在页码菜单跳页或「显示全部」。搜索会自动翻页，数组下标沿用原文。

复制脑图或保存 PNG 包含视野外的已展开节点，分页分支只导出当前页。图片过大时可先折叠分支或切换分页。普通截图保留屏幕上的 Peggy 窗口，包括抽屉、快捷栏、提示和剪贴板历史。长截图仅排除本次拼接的边框、工具条和预览。屏幕标注导出时单独合成笔迹。分享前请检查敏感内容。

处理过程在本机完成，关闭窗口保留标签，默认正常退出后清空。输入上限为 2 MB，树形索引最多 5 万节点、200 层，超长内容请分段处理。

<p align="center"><img src="assets/json-tool.png" width="850" alt="Peggy JSON" /></p>
<p align="center"><img src="assets/json-tree.png" width="850" alt="Peggy JSON tree" /></p>

<p align="center"><img src="assets/json-map.png" width="850" alt="Interactive JSON mind map" /></p>
<p align="center"><img src="assets/json-node-edit.png" width="850" alt="JSON node editor" /></p>
<p align="center"><img src="assets/json-paged.png" width="850" alt="JSON array pagination" /></p>
<p align="center"><img src="assets/json-card.png" width="460" alt="JSON mind map" /></p>

### 文本对比

在左右两侧直接输入或粘贴，差异会自动标在原文和新版上。两侧始终可以编辑、撤销，垂直滚动同步。也可以在剪贴板历史中右键两条文本，依次选「送到文本对比」，或从草稿纸「文本工具」发送选区或全文。按 ⌘G 和 ⇧⌘G 在改动间跳转。关闭窗口保留文本，默认正常退出后清空。

切换到 **JSON**，按字段路径比较，忽略排版和对象键顺序，数组按下标对齐。数字按十进制精确比较，遇到重复字段名会提示切换到文本对比。「忽略大小写」在 JSON 模式下仅作用于字符串值，键名保持精确匹配。JSON 模式直接高亮原文里的增删字段和修改值，长行自动换行，点击「差异列表」按路径跳转。点击「格式化」可同时整理两侧 JSON，新版按原文的字段顺序排列，新增字段排在同级末尾。数组顺序不变。缺失字段和长行换行产生的对齐留白不会写入文本。可在两侧分别按 ⌘Z 撤销格式化。

点击行号旁的箭头可折叠或展开多行对象、数组。两侧同一路径联动，折叠后会标出隐藏的差异，跳转时自动展开对应节点。单行 JSON 可先点「格式化」。文本模式可勾选「仅显示差异」查看差异行。两侧复制按钮始终复制原始输入。

<p align="center"><img src="assets/text-diff.png" width="850" alt="两份配置的文本对比，显示增删行和字符级改动" /></p>

<p align="center"><img src="assets/json-diff.png" width="740" alt="JSON 在左右编辑框内高亮字段差异" /></p>

[查看联动折叠效果](assets/json-folded-diff.png)

## 📦 安装

### 方式一：下载安装包（推荐）

前往 [Releases](https://github.com/ZhangChen0302/Peggy/releases) 页面下载最新版本的 `Peggy-x.x.x-universal.dmg`（兼容 Apple Silicon 与 Intel 芯片，要求 **macOS 14.0+**），双击挂载后将 **Peggy.app** 拖入 **Applications** 即可。

建议先将 DMG 和同名的 .sha256 文件下载到同一目录，在该目录校验后再安装。以 beta.3 为例。

```bash
shasum -a 256 -c Peggy-0.1.0-beta.3-universal.dmg.sha256
```

当前安装包使用临时签名，尚未经过 Apple 公证。校验失败或系统提示文件损坏时请停止安装。若提示无法验证开发者，请参考 [Apple 的说明](https://support.apple.com/zh-cn/102445)。

**从旧版升级**　先退出 Peggy，再替换旧版。早期本地开发版与公开版的应用标识不同，切换前可在「设置 → 数据管理」导出配置，切换后再导入布局和快捷键。密钥和隐私偏好不会随配置迁移。请勿同时运行两个版本。

### 方式二：从源码构建

需要 **macOS 14+** 与Xcode 16+（Swift 6，macOS 15 SDK 或更新版本）：

```bash
git clone https://github.com/ZhangChen0302/Peggy.git
cd Peggy
swift test
./scripts/build.sh
open .build/Peggy.app
```

如需本地打包 DMG 安装包：

```bash
PEGGY_UNIVERSAL=1 ./scripts/package-dmg.sh
# 产物位于 .build/dist/
```

## 🔐 系统权限说明

Peggy 默认常驻菜单栏（六点图标），按需申请系统权限，拒绝权限时其余挂件仍可正常使用：

- **屏幕录制**：用于截图、长截图、取字（OCR）、取色、二维码框选识别。
- **辅助功能**：用于划词翻译自动读取选区、直接粘贴以及应用快捷动作（如新建便笺/窗口）。
- **通知**：仅在为待办事项设置提醒时间时按需申请。

## ⌨️ 默认快捷键速查

<details>
<summary>点击展开默认全局快捷键列表（可在「设置 → 全局快捷键」自由修改）</summary>

| 动作 | 默认快捷键 |
| --- | :---: |
| 显示或收起洞洞板 | `⌃⌥P` |
| 框选截图 | `⌃⌥S` |
| 屏幕标注 | `⌃⌥D` |
| 剪贴板历史 | `⌃⌥V` |
| 本机取字 (OCR) | `⌃⌥O` |
| 划词翻译 | `⌃⌥T` |
| 取色 | `⌃⌥I` |
| 文件中转 | `⌃⌥F` |
| 草稿纸 | `⌃⌥N` |
| 二维码 | `⌃⌥Q` |
| 防休眠 | `⌃⌥K` |

</details>

## 🛡️ 隐私与数据

- **零账号登录、零遥测上报**，无任何内置数据统计。
- **剪贴板历史**默认关闭，需要手动开启记录；支持设置排除应用与自动清理期限，仅保存在本机。
- **OCR 取字与二维码识别**均使用 macOS 系统原生 Vision 框架在本机离线完成。
- **联网场景透明**：在线翻译由你触发，不保存翻译历史。「设置 → 关于」可在浏览器中打开 GitHub 表单，默认预填 Peggy 版本、macOS 版本和芯片类型，可在打开前关闭预填。提交前请检查表单。

## 🤝 社区与反馈

[反馈 Bug](https://github.com/ZhangChen0302/Peggy/issues/new?template=bug_report.yml) · [改进体验](https://github.com/ZhangChen0302/Peggy/issues/new?template=experience.yml) · [提出功能建议](https://github.com/ZhangChen0302/Peggy/issues/new?template=feature_request.yml)

请先[搜索已有反馈](https://github.com/ZhangChen0302/Peggy/issues?q=is%3Aissue)。Issue 对所有人可见，请使用模拟数据或打码后的截图。不要公开密钥、剪贴板正文或漏洞细节。涉及安全问题请阅读[私密报告指引](SECURITY.md)。

[产品路线图](ROADMAP.md) · [参与贡献](CONTRIBUTING.md) · [社区行为准则](CODE_OF_CONDUCT.md)

## 📄 开源协议

本项目基于 [GNU General Public License v3.0 (GPL-3.0)](LICENSE) 协议开源。你可以自由使用、修改和商用本软件，但在分发修改后的版本时须以相同协议开源。
