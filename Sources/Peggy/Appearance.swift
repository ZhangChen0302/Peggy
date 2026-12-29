import SwiftUI
import Observation

struct Look: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case system, light, dark
        var title: String { switch self { case .system: "跟随系统"; case .light: "浅色"; case .dark: "深色" } }
        var symbol: String { switch self { case .system: "circle.lefthalf.filled"; case .light: "sun.max"; case .dark: "moon" } }
    }
    enum Accent: String, Codable, CaseIterable {
        case orange, rose, violet, blue, teal, green
        var title: String { switch self {
        case .orange: "暖橙"; case .rose: "玫红"; case .violet: "紫罗兰"; case .blue: "湖蓝"; case .teal: "青碧"; case .green: "松绿"
        } }
        var fill: Color {
            switch self {
            case .orange: Color(rgb: 0xD85610)
            case .rose: Color(rgb: 0xBF325E)
            case .violet: Color(rgb: 0x7543C7)
            case .blue: Color(rgb: 0x1664BD)
            case .teal: Color(rgb: 0x007976)
            case .green: Color(rgb: 0x28773E)
            }
        }
        var color: Color { switch self {
        case .orange: .paired(0xCE4D0A, 0xFF9954)
        case .rose: .paired(0xBC305D, 0xFF86A6)
        case .violet: .paired(0x7543C7, 0xBCA1FF)
        case .blue: .paired(0x1664BD, 0x76B8FF)
        case .teal: .paired(0x007976, 0x54D6CD)
        case .green: .paired(0x28773E, 0x7DD496)
        } }
    }
    enum Surface: String, Codable, CaseIterable {
        case warm, neutral, tinted
        var title: String { switch self { case .warm: "暖调"; case .neutral: "中性"; case .tinted: "主题色" } }
    }
    var mode = Mode.system
    var accent = Accent.orange
    var surface = Surface.warm
    var transparency = 20
    var dots = 5
    var valid: Bool { (0...65).contains(transparency) && (0...15).contains(dots) }
}

@Observable final class Appearance {
    static let shared = Appearance()
    static let key = "appearance.v1"
    static let changed = Notification.Name("PeggyAppearanceChanged")
    private var defaults: UserDefaults?
    var look = Look() {
        didSet {
            guard oldValue != look else { return }
            defaults?.set(try? JSONEncoder().encode(look), forKey: Self.key)
            if oldValue.mode != look.mode { applyMode() }
            if oldValue.mode != look.mode || oldValue.accent != look.accent {
                NotificationCenter.default.post(name: Self.changed, object: nil)
            }
        }
    }

    static func saved(_ defaults: UserDefaults) -> Look {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(Look.self, from: data),
              value.valid else { return Look() }
        return value
    }

    func start(_ defaults: UserDefaults) {
        self.defaults = defaults
        look = Self.saved(defaults)
        applyMode()
    }

    private func applyMode() {
        MainActor.assumeIsolated {
            switch look.mode {
            case .system: NSApp.appearance = nil
            case .light: NSApp.appearance = NSAppearance(named: .aqua)
            case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
            }
        }
    }
}

extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static var peggyFill: Color { Appearance.shared.look.accent.fill }
    static func paired(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static var peggyAccent: Color { Appearance.shared.look.accent.color }
    static let onAccent = paired(0xFFFFFF, 0x19191D)
    static let peggyInk = paired(0x40352D, 0xF2F0ED)
    static let paper = paired(0xFFFAF3, 0x29292D)
    static let tile = paired(0xFFFFFF, 0x414147)
    static let rim = paired(0xFFFFFF, 0x606067)
}

struct BoardFinish: View {
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    var body: some View {
        let look = Appearance.shared.look
        ZStack {
            if look.surface == .warm { Color.paired(0xFFF0DC, 0x272423) }
            else {
                Color.paired(0xF5F6F8, 0x222328)
                if look.surface == .tinted { Color.peggyAccent.opacity(0.14) }
            }
        }.opacity(reduceTransparency ? 1 : 1 - Double(look.transparency) / 100)
    }
}

struct BoardDots: View {
    var body: some View {
        let strength = Appearance.shared.look.dots
        Canvas { context, size in
            guard strength > 0 else { return }
            var holes = Path()
            for x in stride(from: 10.0, to: size.width, by: 20) {
                for y in stride(from: 10.0, to: size.height, by: 20) {
                    holes.addEllipse(in: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2))
                }
            }
            context.fill(holes, with: .color(.primary.opacity(Double(strength) / 100)))
        }.allowsHitTesting(false)
    }
}

struct AppearanceSettings: View {
    @Bindable private var style = Appearance.shared
    @Environment(\.accessibilityReduceTransparency) private var reduced

    var body: some View {
        Form {
            Section {
                Picker("显示模式", selection: $style.look.mode) {
                    ForEach(Look.Mode.allCases, id: \.self) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode)
                    }
                }.pickerStyle(.segmented)
                HStack(spacing: 13) {
                    Text("主题色")
                    Spacer()
                    ForEach(Look.Accent.allCases, id: \.self) { choice in
                        Button { style.look.accent = choice } label: {
                            Circle().fill(choice.color).frame(width: 24, height: 24)
                                .overlay {
                                    if choice == style.look.accent {
                                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color.onAccent)
                                    }
                                }
                        }.buttonStyle(.plain).actionHint(choice.title).accessibilityLabel(choice.title)
                            .accessibilityAddTraits(style.look.accent == choice ? .isSelected : [])
                    }
                }.padding(.vertical, 3)
            }
            Section("洞洞板与快捷栏") {
                preview
                Picker("板面底色", selection: $style.look.surface) {
                    ForEach(Look.Surface.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                slider("背景透明度", $style.look.transparency, max: 65).disabled(reduced)
                if reduced { Text("系统已开启「降低透明度」，板面暂时使用实色。").foregroundStyle(.secondary) }
                slider("孔纹浓度", $style.look.dots, max: 15)
            }
            HStack {
                Text("实时生效。标注、图片和取色结果保留原色。").foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认外观") { style.look = Look() }.disabled(style.look == Look())
            }
        }.formStyle(.grouped)
    }
    private func slider(_ name: String, _ binding: Binding<Int>, max: Int) -> some View {
        HStack {
            Text(name).frame(width: 90, alignment: .leading)
            Slider(value: Binding(get: { Double(binding.wrappedValue) }, set: { binding.wrappedValue = Int($0.rounded()) }),
                   in: 0...Double(max)).accessibilityLabel(name)
            Text("\(binding.wrappedValue)%").monospacedDigit().frame(width: 42, alignment: .trailing)
        }
    }
    private var preview: some View {
        ZStack {
            LinearGradient(colors: [Color(rgb: 0x425B87), Color(rgb: 0x9EA8CE), Color(rgb: 0xF1B79D)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: "circle.grid.3x3.fill").foregroundStyle(Color.peggyAccent)
                    Text("Peggy").font(.headline)
                    Spacer()
                    Image(systemName: "pin.fill").foregroundStyle(Color.peggyAccent)
                    Image(systemName: "gearshape")
                }
                HStack(spacing: 8) {
                    ForEach([Peg.screenshot, .translation, .canvas, .scratch]) { peg in
                        HookTile(hook: peg.hooks[0], size: .single)
                            .frame(width: 66, height: 66)
                    }
                }
            }.foregroundStyle(Color.peggyInk).padding(13).frame(width: 314).background { BoardFinish(); BoardDots().padding(.top, 35) }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.rim.opacity(0.65)))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        }.frame(height: 148).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
