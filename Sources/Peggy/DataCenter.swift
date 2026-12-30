import SwiftUI
import UniformTypeIdentifiers
import PeggyCore

struct DataCenter: View {
    let hooks: Hooks
    @ObservedObject var settings: BoardSettings
    @ObservedObject var keys: HotKeys
    @ObservedObject var store: ClipStore
    @ObservedObject var shelf: FileShelf
    @State private var usage = LocalStorage.Usage()
    @State private var refresh = UUID()
    @State private var scanning = true
    @State private var notice = ""
    @State private var pending: SettingsBackup?
    @State private var confirm = false
    @State private var cleanup: [URL] = []
    private let previous = LocalStorage.root.appending(path: "previous-settings.json")

    private func days(_ value: Int) -> String { value == 0 ? "不限期" : "\(value) 天" }

    private func size(_ bytes: Int) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    private var todos: Int { hooks.defaults.data(forKey: "todo.local.v1")?.count ?? 0 }
    private var colors: Int { hooks.defaults.data(forKey: "picker.groups")?.count ?? 0 }

    private func row(_ peg: Peg, _ detail: String, _ bytes: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: peg.hooks[0].toolSymbol ?? (peg == .clipboard ? "doc.on.clipboard" : "checklist"))
                .foregroundStyle(peg.symbolTint).frame(width: 24)
            Text(peg.title).frame(width: 68, alignment: .leading)
            Text(detail).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(scanning ? "…" : size(bytes)).monospacedDigit()
        }
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("挂件数据").font(.headline)
                    Text(scanning ? "正在统计…" : size(usage.clips + usage.board + usage.shelf + todos + colors))
                        .font(.headline).foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新", systemImage: "arrow.clockwise") { refresh = UUID() }.disabled(scanning)
                }
                row(.clipboard, "文本和文件 \(days(store.policy.textDays)) · 图片 \(days(store.policy.imageDays)) · 收藏保留", usage.clips)
                row(.canvas, "图片、布局与标注自动保存", usage.board)
                row(.shelf, "仅统计内部副本，不含原文件", usage.shelf)
                row(.todo, "本机长期保存", todos)
                row(.pickColor, "收藏色板长期保存", colors)
            } footer: {
                Text("按文件和记录大小估算。不含临时恢复文件。翻译不保存查询历史。")
            }
            RecoverySettings(model: hooks.recovery)
            Section("保留与清理") {
                HStack {
                    Text("剪贴板历史")
                    Spacer()
                    Button("调整保留期限与容量…") { hooks.history.open(); hooks.history.settings = true }
                        .disabled(!hooks.enabled(.clipboard))
                }
                Toggle("下次启动恢复文件中转托盘", isOn: $shelf.restore)
                HStack {
                    let files = shelf.unused(usage.candidates)
                    Text("未被托盘引用且创建超过 24 小时的副本").foregroundStyle(.secondary)
                    Spacer()
                    Button("清理缓存（\(files.count)）") {
                        pending = nil
                        cleanup = files
                        confirm = true
                    }.disabled(files.isEmpty || scanning)
                }
            }
            Section("配置备份") {
                HStack {
                    Button("导出配置…") { export() }
                    Button("导入配置…") { choose() }
                    Spacer()
                    Button("恢复上次导入前的配置…") { preview(previous) }
                        .disabled(!LocalStorage.regular(previous))
                }
                Text("仅包含外观、停靠与触边、内置挂件布局、快捷栏和内置快捷键。排除个人内容、路径、密钥及隐私设置。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
        .task(id: refresh) {
            scanning = true
            let result = await Task.detached(priority: .utility) { LocalStorage.scan(LocalStorage.root) }.value
            guard !Task.isCancelled else { return }
            usage = result
            scanning = false
        }
        .alert(pending == nil ? "清理临时副本？" : "导入配置？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button(pending == nil ? "清理" : "导入", role: .destructive) {
                if let backup = pending {
                    do {
                        try FileManager.default.createDirectory(at: LocalStorage.root, withIntermediateDirectories: true)
                        try backup.apply(hooks, settings, keys, previous: previous)
                        notice = "配置已导入，可恢复到导入前的设置。"
                    } catch { notice = error.localizedDescription }
                } else {
                    let removed = shelf.clearExpired(cleanup)
                    notice = "已清理 \(removed) 份副本，跳过 \(cleanup.count - removed) 份。"
                }
                refresh = UUID()
            }
        } message: {
            if let backup = pending {
                Text("将替换\(backup.appearance == nil ? "" : "外观、")停靠与触边设置、\(backup.columns) 列布局（\(backup.tiles.count) 个内置入口）、快捷栏及 \(backup.shortcuts.count) 个内置快捷键。保留本机挂钩和挂件启用状态，覆盖上一次恢复点。")
            } else {
                Text("将删除 \(cleanup.count) 份过期副本。保留托盘中的文件、剪贴板历史和画板。")
            }
        }
        .alert("数据管理", isPresented: Binding(get: { !notice.isEmpty }, set: { if !$0 { notice = "" } })) {
            Button("好") { notice = "" }
        } message: { Text(notice) }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Peggy-settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let backup = SettingsBackup(hooks, settings, keys)
            try JSONEncoder().encode(backup).write(to: url, options: .atomic)
            notice = "配置已导出。"
        } catch { notice = error.localizedDescription }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        preview(url)
    }

    private func preview(_ url: URL) {
        do {
            let backup = try SettingsBackup.read(url)
            _ = try backup.preview(hooks, keys)
            pending = backup
            confirm = true
        } catch { notice = error.localizedDescription }
    }
}
