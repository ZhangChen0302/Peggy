import AppKit
import ApplicationServices

@MainActor
enum AccessibilityAccess {
    static var menuTitle: String {
        AXIsProcessTrusted() ? "辅助功能 · 已授权" : "辅助功能 · 未授权…"
    }

    static func show() {
        let trusted = AXIsProcessTrusted()
        let alert = NSAlert()
        alert.messageText = trusted ? "当前 Peggy 已获授权" : "当前 Peggy 尚未获得辅助功能权限"
        alert.informativeText = trusted
            ? "新建动作可使用目标应用的菜单，划词翻译可读取选中文字。普通打开和全局快捷键不需要这个权限。"
            : """
              新建动作和划词翻译需要访问目标应用。请在系统设置中允许 Peggy。

              如果开关已经打开但这里仍显示未授权，请移除旧的 Peggy 条目，再添加下面的应用。可用 ⇧⌘G 输入路径。

              \(Bundle.main.bundlePath)
              """
        alert.addButton(withTitle: trusted ? "好" : "打开系统设置")
        if !trusted {
            alert.addButton(withTitle: "在访达中显示")
            alert.addButton(withTitle: "取消")
        }
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn where !trusted:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        default: break
        }
    }
}
