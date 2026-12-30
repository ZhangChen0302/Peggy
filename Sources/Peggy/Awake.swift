import IOKit.pwr_mgt
import SwiftUI
import PeggyCore

@MainActor
final class Awake: ObservableObject {
    static let choices = [15, 30, 60, 120, 240, 0]
    static func title(_ minutes: Int) -> String {
        minutes == 0 ? "直到手动关闭" : minutes < 60 ? "\(minutes) 分钟" : "\(minutes / 60) 小时"
    }

    private let defaults: UserDefaults
    private var assertion: IOPMAssertionID?
    private var timer: Task<Void, Never>?
    @Published private(set) var active = false
    @Published private(set) var deadline: ContinuousClock.Instant?
    @Published private(set) var minutes: Int
    @Published private(set) var display: Bool

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        let saved = defaults.object(forKey: "awake.minutes") as? Int ?? 60
        minutes = Self.choices.contains(saved) ? saved : 60
        display = defaults.bool(forKey: "awake.display")
    }

    var remaining: String {
        guard let deadline else { return "手动关闭" }
        let seconds = ContinuousClock.now.duration(to: deadline).components.seconds
        return seconds < 60 ? "不足1分" : "\(1 + seconds / 60) 分钟"
    }

    func toggle() { active ? stop() : start(minutes) }

    func start(_ value: Int) {
        guard Self.choices.contains(value) else { return }
        let end = value == 0 ? nil : ContinuousClock.now.advanced(by: .seconds(60 * value))
        guard install(until: end, display: display) else { return }
        minutes = value
        defaults.set(value, forKey: "awake.minutes")
    }

    // Only an explicit update launch can carry a running timer across versions.
    func resumeForUpdate(_ expiry: String?) {
        guard !active, let expiry, let timestamp = Double(expiry) else { return }
        let seconds = timestamp - Date().timeIntervalSince1970
        guard seconds > 0, seconds <= 4 * 3600 else { return }
        install(until: .now.advanced(by: .seconds(seconds)), display: display)
    }

    func changeDisplay() {
        guard !active || install(until: deadline, display: !display) else { return }
        display.toggle()
        defaults.set(display, forKey: "awake.display")
    }

    // Replace only after success. The system timeout also protects against a stalled UI.
    @discardableResult
    func install(until end: ContinuousClock.Instant?, display: Bool) -> Bool {
        let timeout = end.map { max(1, Double(ContinuousClock.now.duration(to: $0).components.seconds + 1)) } ?? 0
        let kind = display ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription(kind as CFString, "Peggy · 防休眠" as CFString,
            nil, nil, nil, timeout, kIOPMAssertionTimeoutActionRelease as CFString, &id)
        guard result == kIOReturnSuccess else {
            let alert = NSAlert()
            alert.messageText = "无法开启防休眠"
            alert.informativeText = "系统电源管理返回错误 \(result)，当前设置保持不变。"
            alert.runModal()
            return false
        }
        release()
        assertion = id
        deadline = end
        active = true
        if let end {
            timer = Task { [weak self] in
                try? await Task.sleep(until: end, clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.stop()
            }
        }
        return true
    }

    private func release() {
        timer?.cancel()
        timer = nil
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
    }

    func stop() {
        release()
        deadline = nil
        active = false
    }
}

struct AwakeMenu: View {
    @ObservedObject var awake: Awake
    var body: some View {
        if awake.active { Button("关闭防休眠 · " + awake.remaining, action: awake.stop) }
        Menu(awake.active ? "重新计时" : "开启防休眠") {
            ForEach(Awake.choices, id: \.self) { value in
                Button(Awake.title(value)) { awake.start(value) }
            }
        }
        Toggle("保持屏幕常亮", isOn: Binding(get: { awake.display }, set: { _ in awake.changeDisplay() }))
        Divider()
    }
}

struct AwakeTile: View {
    @ObservedObject var awake: Awake
    let size: TileSize?
    var body: some View {
        let active = awake.active
        let compact = size == nil
        let wide = (size?.columns ?? 0) > 1
        let side: CGFloat = compact ? 30 : 36
        let layout = wide ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(spacing: 3))
        layout {
            Image(systemName: active ? "cup.and.saucer.fill" : "cup.and.saucer")
                .font(.system(size: side * 0.57, weight: .medium))
                .foregroundStyle(.white).frame(width: side, height: side)
                .background((active ? Color.peggyFill : Peg.awake.tint).gradient, in: RoundedRectangle(cornerRadius: side * 0.27))
            if !compact {
                VStack(alignment: wide ? .leading : .center, spacing: 3) {
                    if wide || !active { Text("防休眠").font(.system(size: wide ? 13 : 11, weight: .medium)) }
                    if awake.deadline != nil {
                        TimelineView(.periodic(from: .now, by: 15)) { _ in
                            Text(awake.remaining).monospacedDigit()
                        }
                    } else if active { Text("手动关闭") }
                    else if wide { Text(Awake.title(awake.minutes)) }
                    if (size?.rows ?? 0) >= 2 { Text(awake.display ? "屏幕常亮" : "允许熄屏").foregroundStyle(.secondary) }
                }.font(.system(size: 11)).lineLimit(1)
            }
        }
        .frame(maxWidth: compact ? side : .infinity, maxHeight: compact ? side : .infinity)
        .background(compact ? Color.clear : active ? Color.peggyAccent.opacity(0.18) : Color.tile.opacity(0.7), in: RoundedRectangle(cornerRadius: 15))
        .contentShape(Rectangle())
    }
}
