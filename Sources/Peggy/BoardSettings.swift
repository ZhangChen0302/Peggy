import UniformTypeIdentifiers
import SwiftUI
import PeggyCore
import Combine

@MainActor
final class BoardSettings: ObservableObject {
    private let defaults: UserDefaults
    private var expiration: Task<Void, Never>?
    private var activation: AnyCancellable?
    private var wake: AnyCancellable?
    var changed: () -> Void = {}
    var positionChanged: () -> Void = {}

    @Published var edge: PeggyCore.Edge? {
        didSet {
            guard oldValue != edge else { return }
            defaults.set(edge?.rawValue, forKey: "edge")
            positionChanged()
        }
    }
    @Published var mode: BoardMode {
        didSet { defaults.set(mode.rawValue, forKey: "boardMode"); changed() }
    }
    @Published var delay: Int {
        didSet { defaults.set(delay, forKey: "showDelay"); changed() }
    }
    @Published var hideDelay: Int {
        didSet { defaults.set(hideDelay, forKey: "hideDelay"); changed() }
    }
    @Published var showDock: Bool {
        didSet { defaults.set(showDock, forKey: "showDock"); changed() }
    }
    @Published var showIcon: Bool {
        didSet { defaults.set(!showIcon, forKey: "hideStatusIcon"); changed() }
    }
    @Published var clickSettings: Bool {
        didSet { defaults.set(clickSettings, forKey: "clickSettings"); changed() }
    }
    @Published private(set) var excluded: [String: String] {
        didSet { defaults.set(excluded, forKey: "excludedApps"); changed() }
    }
    @Published private(set) var manualUntil: Date?
    @Published private var activeID: String?

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        edge = defaults.string(forKey: "edge").flatMap(PeggyCore.Edge.init(rawValue:))
        mode = defaults.string(forKey: "boardMode").flatMap(BoardMode.init(rawValue:)) ?? .quick
        delay = defaults.object(forKey: "showDelay") as? Int ?? 150
        hideDelay = defaults.object(forKey: "hideDelay") as? Int ?? 400
        showDock = defaults.bool(forKey: "showDock")
        showIcon = !defaults.bool(forKey: "hideStatusIcon")
        clickSettings = defaults.bool(forKey: "clickSettings")
        excluded = defaults.dictionary(forKey: "excludedApps") as? [String: String] ?? [:]
        manualUntil = defaults.object(forKey: "pauseUntil") as? Date
        schedule()
    }

    func observeWorkspace() {
        let workspace = NSWorkspace.shared
        activate(workspace.frontmostApplication?.bundleIdentifier)
        activation = workspace.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                self?.activate((note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier)
            }
        wake = workspace.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.schedule() }
    }

    func activate(_ id: String?) {
        guard activeID != id else { return }
        let wasPaused = paused
        activeID = id
        if wasPaused != paused { changed() }
    }

    var excludedName: String? { activeID.flatMap { excluded[$0] } }
    var paused: Bool { manualUntil != nil || excludedName != nil }
    var reason: String {
        if let until = manualUntil {
            return until == .distantFuture ? "已暂停，直到手动恢复" : "暂停至 " + until.formatted(date: .omitted, time: .shortened)
        }
        return excludedName.map { "正在使用「" + $0 + "」，触边已暂停" } ?? "触边唤起已开启"
    }

    func exclude(_ id: String, name: String?) {
        guard !id.isEmpty, id != Bundle.main.bundleIdentifier else { return }
        excluded[id] = name
    }

    func pause(until: Date?) {
        manualUntil = until
        schedule()
        changed()
    }

    private func schedule() {
        expiration?.cancel()
        if let date = manualUntil, date <= Date() { manualUntil = nil; changed() }
        defaults.set(manualUntil, forKey: "pauseUntil")
        guard let until = manualUntil, until != .distantFuture else { return }
        expiration = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) }
            catch { return }
            self?.schedule()
        }
    }
}

enum SettingsPage: String, CaseIterable {
    case general = "通用", drawer = "洞洞板", quick = "快捷栏", pegs = "挂件管理", keys = "全局快捷键", privacy = "隐私与权限", data = "数据管理", appearance = "外观", about = "关于"
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .drawer: "square.grid.3x3"
        case .quick: "sidebar.right"
        case .pegs: "square.grid.2x2"
        case .keys: "keyboard"
        case .privacy: "hand.raised"
        case .data: "internaldrive"
        case .appearance: "paintpalette"
        case .about: "info.circle"
        }
    }
}

final class SettingsRoute: ObservableObject {
    @Published var page: SettingsPage = .pegs
    @Published var guide: Int?
    var finishGuide: (Bool) -> Void = { _ in }
    @Published var expanded: Peg?
    @Published var keyFilter = ""
}

@MainActor
final class BoardSettingsWindow: NSWindow {
    private let keys: HotKeys
    let route = SettingsRoute()

    init(settings: BoardSettings, hooks: Hooks, keys: HotKeys) {
        self.keys = keys
        super.init(contentRect: NSRect(x: 0, y: 0, width: 850, height: 620),
                   styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = "Peggy 设置"
        peggyLabel = "Peggy 设置"
        isReleasedWhenClosed = false
        contentMinSize = NSSize(width: 750, height: 490)
        contentView = NSHostingView(rootView: BoardSettingsView(settings: settings, hooks: hooks, keys: keys, route: route))
        prepareTool(.settings)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keys.recording == nil && handleToolKey(event) { return true }
        if keys.recording == nil && handleEditingKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func resignKey() {
        keys.recording = nil
        keys.feedback = nil
        super.resignKey()
    }

    override func sendEvent(_ event: NSEvent) {
        guard let action = keys.recording, event.type == .keyDown else { super.sendEvent(event); return }
        guard !event.isARepeat else { return }
        if event.keyCode == 53 {
            keys.recording = nil
            keys.feedback = nil
            return
        }
        var flags: UInt32 = 0
        if event.modifierFlags.contains(.command) { flags |= Shortcut.command }
        if event.modifierFlags.contains(.option) { flags |= Shortcut.option }
        if event.modifierFlags.contains(.control) { flags |= Shortcut.control }
        if event.modifierFlags.contains(.shift) { flags |= Shortcut.shift }
        keys.assign(Shortcut(UInt32(event.keyCode), flags), to: action)
    }
}

private struct BoardSettingsView: View {
    @ObservedObject var settings: BoardSettings
    @ObservedObject var hooks: Hooks
    @ObservedObject var keys: HotKeys
    @ObservedObject var route: SettingsRoute

    private func chooseApps() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowsMultipleSelection = true
        picker.prompt = "添加"
        guard picker.runModal() == .OK else { return }
        for url in picker.urls {
            if let id = Bundle(url: url)?.bundleIdentifier {
                settings.exclude(id, name: Hook(url).appName)
            }
        }
    }

    var body: some View {
        if route.guide != nil {
            Welcome(hooks: hooks, settings: settings, keys: keys, route: route)
        } else {
            GeometryReader { geometry in
                center(compact: geometry.size.height < 550)
            }
        }
    }

    private func center(compact: Bool) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: 44, height: 44).accessibilityHidden(true)
                    Text("Peggy").font(.title2.bold())
                }.padding(.leading, 4).padding(.bottom, 11)
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    if page == .pegs || page == .privacy { Divider().padding(.vertical, 9) }
                    Button { route.page = page } label: {
                        HStack(spacing: 10) {
                            Image(systemName: page.icon).frame(width: 22).foregroundStyle(route.page == page ? Color.peggyAccent : .secondary)
                            Text(page.rawValue).fontWeight(route.page == page ? .semibold : .regular)
                            Spacer()
                            if page == .keys && !keys.issues.isEmpty { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                        }.padding(.horizontal, 10).frame(height: 35)
                            .background(Color.peggyAccent.opacity(route.page == page ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).actionHint(page.rawValue)
                }
                Spacer()
                if !compact {
                    Text("Peggy " + AboutPeggy.version)
                        .font(.caption).foregroundStyle(.secondary).padding(.leading, 10)
                }
            }.padding(.horizontal, 12).padding(.vertical, compact ? 9 : 24).frame(width: 182).background(.thinMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(route.page.rawValue).font(.title2.bold())
                    Spacer()
                    if route.page == .pegs {
                        Text("已启用 \(Peg.allCases.filter(hooks.enabled).count) / \(Peg.allCases.count)").foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 22).padding(.vertical, 20)
                switch route.page {
                case .appearance: AppearanceSettings()
                case .about: AboutPeggy()
                case .data: DataCenter(hooks: hooks, settings: settings, keys: keys, store: hooks.history.store, shelf: hooks.shelf)
                case .pegs: PegManager(hooks: hooks, keys: keys, route: route)
                case .keys: ShortcutView(keys: keys, hooks: hooks, query: $route.keyFilter)
                default: preferences
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
            .onChange(of: route.page) { _, page in
                keys.recording = nil
                keys.feedback = nil
                if page != .keys { route.keyFilter = "" }
             }
    }

    private var preferences: some View {
        Form {
            switch route.page {
            case .drawer:
                Section("停靠与触边") {
                    Picker("显示方式", selection: $settings.mode) {
                        ForEach(BoardMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                    }
                    Picker("停靠位置", selection: $settings.edge) {
                        Text("自动 · 外侧边缘").tag(nil as PeggyCore.Edge?)
                        ForEach(PeggyCore.Edge.allCases, id: \.self) { edge in
                            Text(edge.title).tag(Optional(edge))
                        }
                    }.disabled(hooks.editor != nil)
                    if hooks.editor != nil { Text("完成布局编辑后可更改停靠位置。").foregroundStyle(.secondary) }
                    Stepper("触边停留　\(settings.delay) 毫秒", value: $settings.delay, in: 50...1000, step: 50)
                    Stepper("离开收起　\(settings.hideDelay) 毫秒", value: $settings.hideDelay, in: 100...2000, step: 100)
                }
                Section("暂停触边") {
                    HStack {
                        Image(systemName: settings.paused ? "pause.circle" : "checkmark.circle")
                            .foregroundStyle(settings.paused ? Color.peggyAccent : .green)
                        Text(settings.reason)
                        Spacer()
                        if settings.manualUntil != nil {
                            Button("恢复") { settings.pause(until: nil) }
                        } else {
                            Menu("暂停") {
                                Button("15 分钟") { settings.pause(until: Date().addingTimeInterval(900)) }
                                Button("1 小时") { settings.pause(until: Date().addingTimeInterval(3600)) }
                                Button("直到手动恢复") { settings.pause(until: .distantFuture) }
                            }.fixedSize()
                        }
                    }
                    HStack {
                        Text("以下应用在前台时自动暂停")
                        Spacer()
                        Button("添加应用…", action: chooseApps)
                    }
                    ForEach(settings.excluded.keys.sorted(), id: \.self) { id in
                        HStack {
                            Text(settings.excluded[id] ?? id).help(id)
                            Spacer()
                            Button { settings.exclude(id, name: nil) } label: {
                                Image(systemName: "minus.circle")
                            }.buttonStyle(.plain).actionHint("移除规则")
                        }
                    }
                    Text("暂停只影响鼠标触边，仍可使用全局快捷键和菜单栏。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            case .quick:
                Section("快捷栏图标 · 已选 \(hooks.quickItems.count) 个") {
                    HStack {
                        Text("按整板顺序排列").foregroundStyle(.secondary)
                        Spacer()
                        Button("自动取前四个") { hooks.useFirstFour() }.disabled(hooks.quickIDs == nil)
                    }
                    ForEach(hooks.items.filter { hooks.allows($0.id) }) { hook in
                        Toggle(isOn: Binding(get: { hooks.quickItems.contains(hook) },
                                             set: { hooks.setQuick(hook, enabled: $0) })) {
                            HStack {
                                Image(nsImage: hook.icon).resizable().frame(width: 24, height: 24)
                                Text(hook.name).lineLimit(1)
                            }
                        }.actionHint(hook.folder?.path ?? hook.name)
                    }
                    if hooks.quickItems.isEmpty { Text("未选择时仅显示整板和设置入口。") }
                }
                Text("在挂件管理中把动作放到板面后，可在这里勾选。停用的挂件会自动隐藏。").foregroundStyle(.secondary)
            case .general:
                Section("使用引导") {
                    HStack {
                        Text("选择挂件、设置唤起方式并检查权限").foregroundStyle(.secondary)
                        Spacer()
                        Button("重新打开引导…") { route.guide = 0 }.disabled(hooks.editor != nil)
                    }
                }
                Section("菜单栏") {
                    Toggle("显示菜单栏图标", isOn: $settings.showIcon)
                    if settings.showIcon {
                        Toggle("单击图标时打开设置", isOn: $settings.clickSettings)
                    } else {
                        Text("在访达或聚焦搜索中再次打开 Peggy 即可回到设置。")
                            .foregroundStyle(.secondary)
                    }
                }
                Section("程序坞") {
                    Toggle("在程序坞显示 Peggy", isOn: $settings.showDock)
                    Text("开启后可用 ⌘Tab 切换到 Peggy，右键程序坞图标可找回已打开的窗口。").foregroundStyle(.secondary)
                }
                Section("启动") { LoginSetting() }
                Section("常用入口") {
                    Button("管理挂件与板面动作") { route.page = .pegs }
                    Button("配置全局快捷键") { route.page = .keys }
                }
            case .privacy:
                Section("按需授权") {
                    PermissionList(store: hooks.history.store, selected: Set(Peg.allCases), clipboardEnabled: hooks.enabled(.clipboard))
                }
                Section("剪贴板") { ClipControls(history: hooks.history, enabled: hooks.enabled(.clipboard)) }
            default: EmptyView()
            }
        }.formStyle(.grouped)
    }
}
