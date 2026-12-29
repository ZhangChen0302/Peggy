import SwiftUI
import UserNotifications

struct PermissionList: View {
    @ObservedObject var store: ClipStore
    let selected: Set<Peg>
    let clipboardEnabled: Bool
    @State private var screen = false
    @State private var access = false
    @State private var notifications: UNAuthorizationStatus?
    @State private var warning = ""
    @State private var confirm = false
    @State private var revision = 0

    var capture: Bool { !selected.isDisjoint(with: [.screenshot, .liveInk, .ocr, .pickColor, .qr]) }
    var accessibility: Bool { !selected.isDisjoint(with: [.translation, .clipboard]) }
    var clipboard: Bool { selected.contains(.clipboard) && clipboardEnabled }
    var reminders: Bool { selected.contains(.todo) }

    private func open(_ path: String) {
        if let url = URL(string: "x-apple.systempreferences:" + path), NSWorkspace.shared.open(url) { return }
        warning = "请打开系统设置，检查对应权限。"
    }

    private func row(_ name: String, _ detail: String, _ allowed: Bool, _ status: String,
                     _ title: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: allowed ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title3).foregroundStyle(allowed ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(status).font(.callout).foregroundStyle(.secondary)
            Button(title, action: action).disabled(!store.isLive)
        }.padding(.vertical, 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if capture {
                row("屏幕录制", "用于框选截图、取字、取色和识码。", screen, screen ? "已授权" : "未授权", "系统设置…") {
                    if !screen && !CGRequestScreenCaptureAccess() {
                        warning = "授权后如仍未生效，请按系统提示重新打开 Peggy。"
                    }
                    open("com.apple.preference.security?Privacy_ScreenCapture")
                    revision += 1
                }
            }
            if accessibility {
                row("辅助功能", "用于划词翻译和直接粘贴。普通复制无需授权。", access, access ? "已授权" : "未授权", "系统设置…") {
                    if !access {
                        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                    }
                    open("com.apple.preference.security?Privacy_Accessibility")
                }
            }
            if reminders {
                let granted = notifications == .authorized || notifications == .provisional
                row("通知", "用于发送待办到期提醒。", granted,
                    granted ? "已允许" : notifications == .denied ? "已拒绝" : notifications == nil ? "待检查" : "未请求",
                    notifications == .notDetermined ? "允许通知…" : "系统设置…") {
                    if notifications == .notDetermined {
                        Task {
                            do { _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
                            catch { warning = error.localizedDescription }
                            revision += 1
                        }
                    } else { open("com.apple.Notifications-Settings.extension") }
                }
            }
            if clipboard {
                let on = store.policy.recording
                row("剪贴板记录", "本机保存开启后新复制的内容。关闭后保留已有记录。",
                    on && !store.accessDenied, store.accessDenied ? "系统已阻止" : on ? "记录中" : store.policy.resumeAt != nil ? "已暂停" : "未开启",
                    on ? "关闭记录" : "开启记录…") {
                    if on { store.record(false) } else { confirm = true }
                }
                if store.accessDenied {
                    Text("请在系统设置中允许 Peggy 从其他应用粘贴，再重新复制。").foregroundStyle(.orange)
                }
            }
            if capture || accessibility || reminders || clipboard {
                HStack {
                    Text("返回 Peggy 时自动检查").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("重新检查", systemImage: "arrow.clockwise") { revision += 1 }
                }
            } else {
                Label("所选挂件无需额外授权", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            if !warning.isEmpty { Text(warning).foregroundStyle(.orange) }
        }
        .task(id: revision) {
            guard store.isLive else { return }
            if capture {
                screen = CGPreflightScreenCaptureAccess()
                if screen && warning.hasPrefix("授权后") { warning = "" }
            }
            if accessibility { access = AXIsProcessTrusted() }
            if clipboard { store.refreshAccess() }
            if reminders {
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                if !Task.isCancelled { notifications = status }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in revision += 1 }
        .alert("开启本机剪贴板记录？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("开启记录") { store.record(true) }
        } message: {
            Text("仅保存之后复制的内容，可能包含敏感信息。可在剪贴板设置调整期限和排除应用。即使跳过引导，记录仍会继续。")
        }
    }
}
