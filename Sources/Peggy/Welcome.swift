import SwiftUI
import PeggyCore

struct WelcomePlan {
    static let flag = "welcome.finished.v1"
    static func isNew(_ defaults: UserDefaults) -> Bool {
        [flag, "shortcuts.ocrAdded", "shortcuts.v1", "board.v2", "hooks", "boardMode", "clipboard.policy.v1", "todo.local.v1"]
            .allSatisfy { defaults.object(forKey: $0) == nil }
    }

    enum Preset: String, CaseIterable {
        case office = "日常办公", developer = "开发者", design = "设计与讨论", custom = "自定义"
        var pegs: [Peg] {
            switch self {
            case .office: [.screenshot, .clipboard, .todo, .shelf]
            case .developer: [.screenshot, .translation, .pickColor, .scratch, .clipboard, .qr]
            case .design: [.screenshot, .canvas, .pickColor, .liveInk]
            case .custom: []
            }
        }
    }
    var preset: Preset
    var selected: [Peg]
    var edge: PeggyCore.Edge?
    var mode: BoardMode
    var dock: Bool

    @MainActor init(_ hooks: Hooks, _ settings: BoardSettings) {
        let fresh = hooks.defaults.object(forKey: Self.flag) == nil
        preset = fresh ? .office : .custom
        selected = preset.pegs.filter(hooks.enabled)
        edge = settings.edge
        mode = settings.mode
        dock = settings.showDock
    }

    @MainActor func additions(_ hooks: Hooks) -> [Peg] {
        selected.filter { hooks.enabled($0) && !hooks.items.contains($0.hooks[0]) }
    }

    @MainActor func apply(_ hooks: Hooks, _ settings: BoardSettings) {
        guard hooks.editor == nil else { return }
        let extra = additions(hooks)
        var layout = hooks.layout
        for peg in extra {
            let hook = peg.hooks[0]
            layout.insert([hook], size: hook.isWidget ? .large : .single)
        }
        hooks.save(layout)
        if hooks.defaults.object(forKey: Self.flag) == nil && !extra.isEmpty && hooks.quickIDs == nil {
            hooks.restoreQuick(Set(extra.prefix(4).map { $0.id }))
        }
        if settings.edge != edge { settings.edge = edge }
        if settings.mode != mode { settings.mode = mode }
        if settings.showDock != dock { settings.showDock = dock }
    }
}

struct Welcome: View {
    @ObservedObject var hooks: Hooks
    @ObservedObject var settings: BoardSettings
    @ObservedObject var keys: HotKeys
    @ObservedObject var route: SettingsRoute
    @State private var plan: WelcomePlan
    private let labels = ["欢迎", "选择挂件", "唤起方式", "权限", "开始使用"]
    private var step: Int { route.guide ?? 0 }
    private var adding: [Peg] { plan.additions(hooks) }
    private var chosen: Set<Peg> {
        Set(plan.selected + hooks.items.compactMap { Peg.owner($0.id) }).filter(hooks.enabled)
    }

    init(hooks: Hooks, settings: BoardSettings, keys: HotKeys, route: SettingsRoute) {
        self.hooks = hooks
        self.settings = settings
        self.keys = keys
        self.route = route
        _plan = State(initialValue: WelcomePlan(hooks, settings))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ForEach(labels.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        Text(index < step ? "✓" : String(index + 1)).font(.caption.bold())
                            .frame(width: 21, height: 21)
                            .background(index <= step ? Color.peggyAccent : Color.secondary.opacity(0.13), in: Circle())
                            .foregroundStyle(index <= step ? Color.onAccent : Color.secondary)
                        Text(labels[index]).foregroundStyle(index == step ? Color.primary : Color.secondary)
                    }
                    if index < 4 { Divider().frame(height: 12) }
                }
            }.padding(.vertical, 22)
            Divider()
            GeometryReader { area in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch step {
                        case 0: introduction
                        case 1: tools
                        case 2: launch
                        case 3:
                            title("按需开启权限", "只列出板上挂件相关的权限。每项都可跳过。已授权的项目和记录开关不会随跳过撤销。")
                            PermissionList(store: hooks.history.store, selected: chosen, clipboardEnabled: hooks.enabled(.clipboard))
                                .padding(18).background(.background, in: RoundedRectangle(cornerRadius: 14))
                        default: summary
                        }
                    }.frame(width: 640).padding(.vertical, 22)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                }
            }
            Divider()
            HStack {
                Button("跳过引导") { leave(false) }.buttonStyle(.plain).foregroundStyle(.secondary)
                Spacer()
                if hooks.editor != nil { Text("请先结束板面编辑").foregroundStyle(.orange) }
                if step > 0 { Button("上一步") { advance(-1) } }
                Button(step == 4 ? "应用并打开洞洞板" : "继续") {
                    if step == 4 { leave(true) } else { advance(1) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(step == 4 && hooks.editor != nil)
            }.controlSize(.large).padding(.horizontal, 32).padding(.vertical, 16)
        }.background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
    }

    private func advance(_ amount: Int) {
        keys.recording = nil
        keys.feedback = nil
        route.guide = step + amount
    }
    private func leave(_ apply: Bool) {
        keys.recording = nil
        keys.feedback = nil
        if apply { plan.apply(hooks, settings) }
        route.finishGuide(apply)
    }

    private func title(_ heading: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.title.bold())
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var introduction: some View {
        VStack(spacing: 15) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            Text("欢迎使用 Peggy").font(.system(size: 32, weight: .bold))
            Text("随手挂在屏幕边缘的洞洞板").font(.title3).foregroundStyle(.secondary)
            HStack(spacing: 30) {
                Label("鼠标触边唤起", systemImage: "cursorarrow.motionlines")
                Label("按需添加挂件", systemImage: "square.grid.2x2")
                Label("随时调整布局", systemImage: "slider.horizontal.3")
            }.padding(20).background(Color.peggyAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            Text("可随时从「设置 → 通用」重新打开引导。已有挂件和布局会保留。").foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    private var tools: some View {
        Group {
            title("把常用工具挂上板", "选择一组搭配，或逐个勾选。已在板上的入口会保留，停用的挂件可在挂件管理中恢复。")
            Picker("搭配", selection: Binding(get: { plan.preset }, set: { value in
                plan.preset = value
                plan.selected = value.pegs.filter(hooks.enabled)
            })) {
                ForEach(WelcomePlan.Preset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(Peg.allCases) { peg in
                    let existing = hooks.items.contains(peg.hooks[0])
                    let checked = existing || plan.selected.contains(peg)
                    Button {
                        plan.preset = .custom
                        if checked { plan.selected.removeAll { $0 == peg } } else { plan.selected.append(peg) }
                    } label: {
                        HStack {
                            Image(nsImage: peg.hooks[0].icon).renderingMode(.template).foregroundStyle(peg.symbolTint).frame(width: 24)
                            Text(peg.title)
                            Spacer()
                            if !hooks.enabled(peg) { Text("已停用").font(.caption) }
                            else if existing { Text("已添加").font(.caption) }
                            else { Image(systemName: checked ? "checkmark.circle.fill" : "circle").foregroundStyle(checked ? Color.peggyAccent : Color.secondary) }
                        }.padding(12).background(checked ? Color.peggyAccent.opacity(0.1) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain).disabled(existing || !hooks.enabled(peg)).actionHint(peg.detail)
                }
            }
            Text("将新增 \(adding.count) 个入口，添加剪贴板不会开启记录。").foregroundStyle(.secondary)
        }
    }

    private var launch: some View {
        Group {
            title("怎样叫出 Peggy？", "停靠与程序坞选项在最后应用。快捷键和登录项修改后立即生效。")
            VStack(alignment: .leading, spacing: 14) {
                Picker("停靠位置", selection: $plan.edge) {
                    Text("自动").tag(nil as PeggyCore.Edge?)
                    ForEach(PeggyCore.Edge.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }.pickerStyle(.segmented)
                Picker("显示方式", selection: $plan.mode) {
                    ForEach(BoardMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Divider()
                HStack {
                    Text("显示或收起洞洞板")
                    Spacer()
                    Button(keys.recording == "board" ? "请按组合键…" : keys.bindings.values["board"]?.title ?? "录制快捷键") {
                        keys.feedback = nil
                        keys.recording = keys.recording == nil ? "board" : nil
                    }.actionHint("点击后按下组合键，Esc 取消")
                    Button("清除") { keys.assign(nil, to: "board") }.disabled(keys.bindings.values["board"] == nil)
                }
                if let issue = keys.feedback ?? keys.issues["board"] { Text(issue).foregroundStyle(.orange) }
                Toggle("在程序坞显示 Peggy", isOn: $plan.dock)
                LoginSetting().disabled(!hooks.history.store.isLive)
            }.padding(20).background(.background, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var summary: some View {
        Group {
            title("准备打开洞洞板", "已有挂件的位置和大小保持不变。点击下方按钮后，试着从板上打开一个工具。")
            VStack(alignment: .leading, spacing: 14) {
                Label(adding.isEmpty ? "保留现有入口" : "新增 " + adding.map(\.title).joined(separator: "、"), systemImage: "square.grid.2x2")
                Label((plan.edge?.title ?? "自动选择外侧边缘") + " · " + plan.mode.title, systemImage: "rectangle.split.3x1")
                Label(plan.dock ? "在程序坞显示" : "隐藏程序坞图标", systemImage: "dock.rectangle")
                if let key = keys.bindings.values["board"], keys.issues["board"] == nil {
                    Label("按 \(key.title) 随时显示或收起整板", systemImage: "keyboard")
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.background, in: RoundedRectangle(cornerRadius: 14))
            Text(settings.paused ? settings.reason : plan.mode == .persistent ? "快捷栏会留在屏幕边缘，点击整板按钮即可展开。" : "将鼠标移到停靠边缘，停留 \(settings.delay) 毫秒即可唤起。")
                .foregroundStyle(.secondary)
        }
    }
}
