import SwiftUI
import ServiceManagement

struct PegManager: View {
    @ObservedObject var hooks: Hooks
    @ObservedObject var keys: HotKeys
    @ObservedObject var route: SettingsRoute
    @State private var query = ""
    @State private var filter = Filter.all

    private enum Filter: String, CaseIterable {
        case all = "全部", placed = "已挂上", disabled = "已停用"
    }

    private var matches: [Peg] {
        Peg.allCases.filter { peg in
            if filter == .placed && !peg.hooks.contains(where: hooks.items.contains) { return false }
            if filter == .disabled && hooks.enabled(peg) { return false }
            let words = [peg.title, peg.detail, peg.id, peg == .ocr ? "OCR" : ""] + peg.actions.map(keys.name)
            return query.isEmpty || words.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                TextField("搜索挂件或动作", text: $query).textFieldStyle(.roundedBorder)
                Picker("筛选", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(matches) { peg in
                        VStack(spacing: 12) {
                            summary(peg)
                            if route.expanded == peg {
                                Divider()
                                details(peg)
                            }
                        }.padding(13).background(.background, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if matches.isEmpty {
                        ContentUnavailableView("没有匹配的挂件", systemImage: "magnifyingglass")
                    }
                }
            }.scrollBounceBehavior(.basedOnSize)
            Text(hooks.editor == nil ? "展开挂件可调整板面和快捷栏。停用会保留位置和按键，重新启用后恢复。" : "请先完成洞洞板编辑，再调整挂件。")
                .foregroundStyle(.secondary).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 22).padding(.bottom, 16)
    }

    private func summary(_ peg: Peg) -> some View {
        let on = hooks.enabled(peg)
        let count = peg.hooks.filter(hooks.items.contains).count
        let expanded = route.expanded == peg
        return HStack(spacing: 14) {
            Button { route.expanded = expanded ? nil : peg } label: {
                HStack(spacing: 12) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).foregroundStyle(.secondary).frame(width: 12)
                    Image(nsImage: peg.hooks[0].icon).renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 19, height: 19).foregroundStyle(.white).frame(width: 34, height: 34)
                        .background((on ? peg.tint : .gray).gradient, in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(peg.title).font(.headline)
                        Text(peg.detail).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !on || count > 0 {
                        Text(!on ? "已停用" : count > 1 ? "已挂上 \(count) 项" : "已挂上")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let key = keys.bindings.values[peg.id], on {
                        Text(key.title).foregroundStyle(keys.issues[peg.id] == nil ? Color.secondary : .red)
                            .padding(.horizontal, 6).padding(.vertical, 3).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).actionHint(expanded ? "收起动作" : "管理板面、快捷栏与快捷键")
            Toggle("启用" + peg.title, isOn: Binding(get: { hooks.enabled(peg) }, set: { hooks.setEnabled(peg, $0) }))
                .toggleStyle(.switch).labelsHidden().disabled(hooks.editor != nil).actionHint(on ? "停用" + peg.title : "启用" + peg.title)
        }
    }

    @ViewBuilder private func details(_ peg: Peg) -> some View {
        ForEach(peg.hooks) { hook in
            let placed = hooks.items.contains(hook)
            HStack(spacing: 18) {
                Text(keys.name(hook.id))
                Spacer()
                Toggle("板面", isOn: Binding(get: { hooks.items.contains(hook) }, set: { hooks.place(hook, onBoard: $0) }))
                    .disabled(!placed && !hooks.enabled(peg))
                Toggle("快捷栏", isOn: Binding(get: { hooks.quickItems.contains(hook) }, set: { hooks.setQuick(hook, enabled: $0) }))
                    .disabled(!placed || !hooks.enabled(peg))
            }.toggleStyle(.checkbox).disabled(hooks.editor != nil)
        }
        HStack {
            Button("配置快捷键…") { route.keyFilter = peg.title; route.page = .keys }
            Spacer()
            if hooks.enabled(peg) {
                switch peg {
                case .translation: Button("翻译设置…") { hooks.translator.settings() }
                case .clipboard: ClipControls(history: hooks.history, enabled: true)
                case .awake: Menu("防休眠选项") { AwakeMenu(awake: hooks.awake) }.fixedSize()
                case .shelf: ShelfControls(shelf: hooks.shelf)
                default: EmptyView()
                }
            }
        }.controlSize(.small)
    }
}

private struct ShelfControls: View {
    @ObservedObject var shelf: FileShelf
    var body: some View {
        Menu("托盘设置") {
            Toggle("拖到边缘唤起", isOn: $shelf.edge)
            Toggle("晃动唤起", isOn: $shelf.shake)
            Toggle("重启后恢复托盘", isOn: $shelf.restore)
        }.fixedSize()
    }
}

struct ClipControls: View {
    let history: ClipHistory
    let enabled: Bool
    @ObservedObject private var store: ClipStore

    init(history: ClipHistory, enabled: Bool) {
        self.history = history
        self.enabled = enabled
        store = history.store
    }

    var body: some View {
        HStack {
            Text(!enabled ? "挂件已停用" : store.policy.recording ? "记录已开启" : "记录已关闭").foregroundStyle(.secondary)
            Button("记录与隐私设置…") { history.open(); history.settings = true }.disabled(!enabled)
        }
    }
}

struct LoginSetting: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        Toggle("登录时启动 Peggy", isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: { on in
            busy = true
            error = nil
            Task { @MainActor in
                do {
                    if on { try SMAppService.mainApp.register() }
                    else { try await SMAppService.mainApp.unregister() }
                } catch { self.error = error.localizedDescription }
                status = SMAppService.mainApp.status
                busy = false
            }
        })).disabled(busy)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                status = SMAppService.mainApp.status
            }
        if status == .requiresApproval {
            Button("前往系统设置允许登录项…") { SMAppService.openSystemSettingsLoginItems() }
        }
        if let error { Text(error).foregroundStyle(.red) }
    }
}
