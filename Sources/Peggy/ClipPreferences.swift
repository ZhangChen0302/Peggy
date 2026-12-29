import SwiftUI
import UniformTypeIdentifiers
import PeggyCore

struct ClipPreferences: View {
    @ObservedObject var store: ClipStore
    @ObservedObject var history: ClipHistory

    private func setting<T>(_ key: WritableKeyPath<ClipPolicy, T>) -> Binding<T> {
        Binding(get: { store.policy[keyPath: key] }, set: { value in store.configure { $0[keyPath: key] = value } })
    }

    private func limit(_ title: String, _ key: WritableKeyPath<ClipPolicy, Int>, _ choices: [Int], _ unit: String) -> some View {
        Picker(title, selection: setting(key)) {
            Text("不限").tag(0)
            ForEach(choices, id: \.self) { Text("\($0) \(unit)").tag($0) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Toggle("记录新内容", isOn: Binding(get: { store.policy.recording }, set: { store.record($0) }))
                        .toggleStyle(.switch)
                    if let date = store.policy.resumeAt {
                        Text("恢复于 " + date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                        Button("取消定时") { store.record(false) }
                    }
                    Spacer()
                    Menu("暂停记录") {
                        Button("15 分钟") { store.record(false, pauseFor: 900) }
                        Button("1 小时") { store.record(false, pauseFor: 3600) }
                        Button("直到手动恢复") { store.record(false) }
                    }.fixedSize().disabled(!store.policy.recording)
                }
                Toggle("隐藏板面和快捷栏的剪贴板预览", isOn: setting(\.hidden))
                HStack {
                    Text("排除应用").fontWeight(.semibold)
                    Spacer()
                    Button("添加应用…") {
                        let picker = NSOpenPanel()
                        picker.allowedContentTypes = [.application]
                        picker.allowsMultipleSelection = true
                        picker.directoryURL = URL(fileURLWithPath: "/Applications")
                        guard let window = history.panel else { return }
                        picker.beginSheetModal(for: window) { result in
                            guard result == .OK else { return }
                            let ids = picker.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
                            store.configure { $0.excluded.formUnion(ids) }
                        }
                    }.foregroundStyle(Color.peggyAccent)
                }
                ForEach(store.policy.excluded.sorted(), id: \.self) { id in
                    HStack {
                        Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id)
                        Spacer()
                        Button("移除") { store.configure { $0.excluded.remove(id) } }
                    }
                }
                Text("按复制时的前台应用及来源标记过滤，无法识别所有敏感内容。处理机密资料前建议暂停。")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("确认记录后直接粘贴").fontWeight(.semibold)
                HStack {
                    Toggle("板面摘要", isOn: setting(\.pasteOnBoard))
                    Toggle("历史列表", isOn: setting(\.pasteInHistory))
                    if !AXIsProcessTrusted() { Button("辅助功能权限…") { AccessibilityAccess.show() }.foregroundStyle(Color.peggyAccent) }
                }
                Text("默认只复制。直接粘贴需要辅助功能和可验证的输入框。修改后重新打开列表生效。")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("本机保留规则").fontWeight(.semibold)
                HStack { limit("文本和文件", \.textDays, [1, 7, 14, 30, 90], "天"); limit("图片", \.imageDays, [1, 3, 7, 14, 30], "天") }
                HStack { limit("历史上限", \.count, [50, 100, 200, 500, 1000], "条"); limit("图片空间", \.imageMB, [50, 100, 200, 500, 1024], "MB") }
                Text("修改上限立即清理超出的记录，收藏除外。文件只保存路径，原文件不会删除。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    let bytes = store.items.reduce(0) { $0 + $1.bytes }
                    Text("\(store.items.count) 条 · 附件 " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                    Spacer()
                    if history.confirmingClear {
                        Button("取消") { history.confirmingClear = false }
                        Button("确认清理，保留收藏") {
                            store.clearHistory()
                            history.confirmingClear = false
                            history.refresh()
                        }.foregroundStyle(.red)
                    } else { Button("清理历史…") { history.confirmingClear = true }.foregroundStyle(.red) }
                }
            }.buttonStyle(.automatic).padding(14)
                .background(Color.tile.opacity(0.68), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
