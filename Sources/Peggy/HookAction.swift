import AppKit
import ApplicationServices

enum HookAction: String, Codable, CaseIterable {
    case open, newSticky, newFinderWindow
    case newNote, newTerminalWindow, terminalFolder, newSafariWindow, privateSafariWindow

    static let permissionMessage = "未获辅助功能权限 · 点此查看设置"
    private static let safariPath = URL(fileURLWithPath: "/Applications/Safari.app")
        .resolvingSymlinksInPath().path

    var title: String {
        switch self {
        case .open: "打开"
        case .newSticky: "新建便笺"
        case .newFinderWindow: "新建访达窗口"
        case .newNote: "新建备忘录"
        case .newTerminalWindow: "新建终端窗口"
        case .terminalFolder: "在指定目录打开"
        case .newSafariWindow: "新建 Safari 窗口"
        case .privateSafariWindow: "新建无痕窗口"
        }
    }

    static func options(for url: URL) -> [HookAction] {
        switch url.standardizedFileURL.path {
        case "/System/Applications/Stickies.app": [.open, .newSticky]
        case "/System/Library/CoreServices/Finder.app": [.open, .newFinderWindow]
        case "/System/Applications/Notes.app": [.open, .newNote]
        case "/System/Applications/Utilities/Terminal.app": [.open, .newTerminalWindow, .terminalFolder]
        case "/Applications/Safari.app", safariPath: [.open, .newSafariWindow, .privateSafariWindow]
        default: [.open]
        }
    }

    // One request per target, including the launch and menu readiness interval.
    @MainActor private static var inFlight = Set<String>()

    static func isFolder(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() != "app",
              let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return info.isDirectory == true && info.isPackage != true
    }

    @MainActor
    func perform(_ url: URL, folder: URL? = nil) async -> String? {
        let sticky = Self.options(for: url).contains(.newSticky)
        if self == .open && !sticky {
            if Self.isFolder(url) {
                // A nil selection opens the directory itself in one Finder operation.
                return NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
                    ? nil : "无法打开文件夹，请检查路径或访问权限"
            }
            return NSWorkspace.shared.open(url) ? nil : "无法打开，请检查原文件"
        }
        guard Self.options(for: url).contains(self),
              let id = Bundle(url: url)?.bundleIdentifier else { return "找不到对应应用" }
        guard Self.inFlight.insert(id).inserted else { return nil }
        defer { Self.inFlight.remove(id) }

        if self == .terminalFolder {
            guard let folder, folder.isFileURL, (folder.host ?? "").isEmpty || folder.host == "localhost",
                  Self.isFolder(folder) else { return "请选择可用的本地文件夹" }
            // Send the directory as a document. Never interpolate its path into a shell command.
            do {
                _ = try await NSWorkspace.shared.open([folder], withApplicationAt: url, configuration: .init())
                return nil
            } catch { return "终端无法打开该文件夹，请检查路径和访问权限" }
        }

        let app: NSRunningApplication
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path }) {
            // Reopening Finder via Launch Services can create a window by itself.
            app = running
        } else {
            // Both apps normally create a window at launch. Don't issue a second New Window command.
            let launchWindow = self == .newTerminalWindow || self == .newSafariWindow
            guard self == .open || launchWindow || AXIsProcessTrusted() else { return Self.permissionMessage }
            do {
                let config = NSWorkspace.OpenConfiguration()
                config.allowsRunningApplicationSubstitution = false
                config.activates = self != .privateSafariWindow
                app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            } catch { return "无法启动应用，请稍后重试" }
            if launchWindow { return nil }
        }
        guard app.bundleIdentifier == id, !app.isTerminated, !Task.isCancelled else { return "应用已退出" }
        guard self == .open || AXIsProcessTrusted() else { return Self.permissionMessage }

        if self == .open {
            app.unhide()
            app.activate()
            guard AXIsProcessTrusted() else {
                return "已打开便笺。若没有便条，按 ⌘N 新建"
            }
        }
        let pid = app.processIdentifier
        let result = await Task.detached(priority: .userInitiated) {
            if self == .open {
                switch Self.restoreSticky(pid: pid) {
                case .restored: return nil as String?
                case .empty: return HookAction.newSticky.pressNewItem(pid: pid)
                case .unknown: return "无法确认便条状态，请在便笺中按 ⌘N 新建"
                }
            }
            return self.pressNewItem(pid: pid)
        }.value
        if result == nil {
            // Ignore a second click arriving immediately after a successful press.
            try? await Task.sleep(for: .milliseconds(300))
        }
        return result
    }

    enum StickyState { case restored, empty, unknown }

    // Require a stable empty result, including during a cold launch.
    static func stickyState(read: () -> StickyState, wait: () -> Void) -> StickyState {
        for attempt in 0...8 {
            let state = read()
            if state != .empty { return state }
            if attempt < 8 { wait() }
        }
        return .empty
    }

    private static func restoreSticky(pid: pid_t) -> StickyState {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return stickyState {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &result) == .success,
                  let windows = result as? [AXUIElement] else { return .unknown }
            if !windows.isEmpty {
                func minimized(_ item: AXUIElement) -> Bool {
                    var flag: CFTypeRef?
                    AXUIElementCopyAttributeValue(item, kAXMinimizedAttribute as CFString, &flag)
                    return flag as? Bool == true
                }
                let window = windows.first(where: { !minimized($0) }) ?? windows[0]
                if minimized(window) {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success ? .restored : .unknown
            }
            return .empty
        } wait: { Thread.sleep(forTimeInterval: 0.1) }
    }

    // Users can reassign ⌘N to an unrelated action. Check the actual menu title.
    private func matches(_ title: String) -> Bool {
        let name = title.filter { !$0.isWhitespace && !"“”「」".contains($0) }
        switch self {
        case .newSticky:
            return ["NewNote", "新建便条", "新建便笺", "新建便笺条", "新增便條"].contains(name)
        case .newFinderWindow:
            return ["NewFinderWindow", "新建访达窗口", "新建Finder窗口", "新增Finder視窗"].contains(name)
        case .newNote:
            return ["NewNote", "新建备忘录", "新增備忘錄"].contains(name)
        case .newTerminalWindow, .newSafariWindow:
            return ["NewWindow", "新建窗口", "新增視窗"].contains(name)
        case .privateSafariWindow:
            return ["NewPrivateWindow", "新建无痕浏览窗口", "新增私密視窗"].contains(name)
        case .open, .terminalFolder: return false
        }
    }

    private func pressNewItem(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
            return result
        }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }

        // Read only this application's menu. Never post Cmd-N to the active app.
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        repeat {
            if let bar = attribute(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() {
                for group in children(bar as! AXUIElement) {
                    guard let menu = children(group).first else { continue }
                    for candidate in children(menu) {
                        guard let label = attribute(candidate, kAXTitleAttribute) as? String,
                              matches(label) else { continue }
                        let item: AXUIElement
                        if self == .newTerminalWindow, let profiles = children(candidate).first {
                            // Some Terminal versions put the default profile under New Window.
                            // Avoid selecting an arbitrary named profile or repeating a previous command.
                            guard let profile = children(profiles).first(where: {
                                (attribute($0, kAXMenuItemCmdCharAttribute) as? String)?.uppercased() == "N" &&
                                attribute($0, kAXMenuItemCmdModifiersAttribute) as? Int == 0
                            }) else { continue }
                            item = profile
                        } else {
                            item = candidate
                        }
                        guard attribute(item, kAXEnabledAttribute) as? Bool == true else {
                            return "「\(title)」暂不可用，请先关闭对话框"
                        }
                        // A timeout may still mean the command was delivered. Never retry a press.
                        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                            ? nil : "未能确认「\(title)」结果，请检查应用"
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.08)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return "未找到「\(title)」菜单，请检查应用状态或语言"
    }
}
