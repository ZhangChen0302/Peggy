import SwiftUI

extension Swatch {
    static func hex(_ string: String) -> Swatch? {
        var digits = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.first == "#" { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let n = Int(digits, radix: 16) else { return nil }
        return Swatch(r: n >> 16, g: n >> 8 & 255, b: n & 255)
    }
}

@MainActor
final class InkPalette {
    nonisolated static let presets = [
        "FF3B30","FF8500","FFD60A","28C76F","00B8C4","007AFF","7852EF","F02E86",
        "B71D18","BF5100","A17B00","087744","006879","1747A6","52229D","A31356",
        "FFFFFF","E0E3E8","AEB5BF","808895","525B68","333C49","161A20","000000"
    ].compactMap(Swatch.hex)
    private let defaults: UserDefaults
    private static let key = "annotation.colors.v1"
    var recent: [Swatch] { (defaults.stringArray(forKey: Self.key) ?? []).compactMap(Swatch.hex) }
    private(set) var current: Swatch
    private(set) var panel: NSPanel?
    private var monitor: Any?
    var changed: (Swatch) -> Void = { _ in }

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        current = defaults.stringArray(forKey: Self.key)?.first.flatMap(Swatch.hex) ?? Self.presets[0]
    }

    func reflect(_ value: Swatch) { current = value }

    func choose(_ value: Swatch) {
        current = value
        let colors = [value] + recent.filter { $0 != value }
        defaults.set(colors.prefix(8).map { $0.value(.hex) }, forKey: Self.key)
        close()
        changed(value)
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        self.panel = nil
    }

    func toggle(from button: NSButton, restore: NSView) {
        present(InkPicker(current: current, recent: recent) { [weak self] in self?.choose($0) },
                from: button, restore: restore)
    }

    func widths(from button: NSButton, restore: NSView, kind: InkSize, current: CGFloat,
                choose: @escaping (CGFloat) -> Void) {
        let picker = WidthPicker(kind: kind, current: current) { [weak self] width in
            self?.close()
            choose(width)
        }
        present(picker, from: button, restore: restore)
    }

    private func present<Picker: View>(_ picker: Picker, from button: NSButton, restore: NSView) {
        guard panel == nil else { close(); return }
        guard let parent = button.window, let screen = parent.screen else { return }
        let host = NSHostingView(rootView: picker)
        let size = host.fittingSize
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let anchor = parent.convertToScreen(button.convert(button.bounds, to: nil))
        let x = min(area.maxX - size.width, max(area.minX, anchor.midX - size.width / 2))
        let below = anchor.minY - size.height - 12
        let y = below >= area.minY ? below : min(area.maxY - size.height, anchor.maxY + 12)
        let box = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let popup = PalettePanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        popup.level = .init(rawValue: parent.level.rawValue + 1)
        popup.isOpaque = false
        popup.backgroundColor = .clear
        popup.hidesOnDeactivate = false
        popup.hasShadow = true
        popup.contentView = host
        popup.initialFirstResponder = host
        panel = popup
        guard parent.isVisible else { return }
        parent.addChildWindow(popup, ordered: .above)
        popup.makeKeyAndOrderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self, weak restore] event in
            guard let self, let panel = self.panel else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event }
            } else if event.window === panel { return event }
            self.close()
            restore?.window?.makeKey()
            return nil
        }
    }
}

private final class PalettePanel: TranslationWindow, CaptureHelper {
    override var canBecomeKey: Bool { true }
}

struct InkPicker: View {
    let recent: [Swatch]
    let choose: (Swatch) -> Void
    @State private var hex: String
    @State private var hue: CGFloat
    @State private var saturation: CGFloat
    @State private var brightness: CGFloat

    init(current: Swatch, recent: [Swatch], choose: @escaping (Swatch) -> Void) {
        self.recent = recent
        self.choose = choose
        _hex = State(initialValue: current.value(.hex))
        _hue = State(initialValue: current.color.hueComponent)
        _saturation = State(initialValue: current.color.saturationComponent)
        _brightness = State(initialValue: current.color.brightnessComponent)
    }

    private var value: Swatch? { Swatch.hex(hex) }

    private func update() {
        let color = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
        func byte(_ c: CGFloat) -> Int { Int((c * 255).rounded()) }
        hex = Swatch(r: byte(color.redComponent), g: byte(color.greenComponent), b: byte(color.blueComponent)).value(.hex)
    }

    private var hexInput: Binding<String> {
        Binding(get: { hex }, set: { text in
            hex = text
            guard let color = Swatch.hex(text)?.color else { return }
            if color.saturationComponent > 0 { hue = color.hueComponent }
            saturation = color.saturationComponent
            brightness = color.brightnessComponent
        })
    }

    private func row(_ colors: [Swatch]) -> some View {
        HStack(spacing: 8) {
            ForEach(colors, id: \.selfKey) { item in
                Button { choose(item) } label: {
                    Circle().fill(Color(nsColor: item.color))
                        .overlay(Circle().stroke(.black.opacity(0.14)))
                        .overlay {
                            if item == value {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(item.r * 3 + item.g * 6 + item.b > 1530 ? Color.black : .white)
                            }
                        }.frame(width: 22, height: 22)
                }.buttonStyle(.plain).actionHint(item.value(.hex)).accessibilityLabel(item.value(.hex))
            }
        }
    }

    private var marker: some View {
        Circle().stroke(.white, lineWidth: 2).frame(width: 12, height: 12).shadow(radius: 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("标注颜色").font(.headline)
            ForEach(0..<3) { i in row(Array(InkPalette.presets[(8*i)..<(8*i+8)])) }
            if !recent.isEmpty {
                Text("最近使用").font(.caption).foregroundStyle(.secondary)
                row(recent)
            }
            Divider().padding(.vertical, 2)
            ZStack {
                Color(hue: hue, saturation: 1, brightness: 1)
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
            }.frame(width: 232, height: 94).clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .topLeading) { marker.offset(x: saturation * 232 - 6, y: (1 - brightness) * 94 - 6) }
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    saturation = min(1, max(0, drag.location.x / 232))
                    brightness = 1 - min(1, max(0, drag.location.y / 94))
                    update()
                })
            LinearGradient(colors: (0...12).map { Color(hue: Double($0)/12, saturation: 1, brightness: 1) },
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 12).clipShape(Capsule())
                .overlay(alignment: .leading) { marker.offset(x: hue * 232 - 6) }
                .padding(.vertical, 4).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    hue = min(1, max(0, drag.location.x / 232))
                    update()
                })
            HStack {
                Circle().fill(Color(nsColor: value?.color ?? .clear)).frame(width: 22, height: 22)
                    .overlay(Circle().stroke(.secondary.opacity(0.4)))
                TextField("#RRGGBB", text: hexInput).font(.system(.body, design: .monospaced))
                    .foregroundStyle(value == nil ? Color.red : .primary)
                    .onSubmit { if let value { choose(value) } }
                Button { if let value { choose(value) } } label: {
                    Text("使用").fontWeight(.medium).foregroundStyle(.white)
                        .frame(width: 48, height: 25)
                        .background(Color.peggyFill, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).actionHint("使用自定义颜色").disabled(value == nil)
                    .opacity(value == nil ? 0.4 : 1)
            }
        }.frame(width: 232).padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.1)))
    }
}

private extension Swatch {
    var selfKey: String { value(.hex) }
}

enum InkSize: String {
    case line = "线条粗细", highlight = "荧光笔粗细", text = "文字大小", mosaic = "马赛克颗粒"

    init(_ tool: ShotTool) {
        self = tool == .text ? .text : tool == .mosaic ? .mosaic : .line
    }

    func points(_ width: CGFloat) -> CGFloat {
        switch self {
        case .highlight: width * 5
        case .line: width
        case .text: 12 + 3 * width
        case .mosaic: 4 + 2 * width
        }
    }

    func label(_ width: CGFloat) -> String {
        Double(points(width)).formatted(.number.precision(.fractionLength(0...1))) + " pt"
    }
}

struct WidthPicker: View {
    let kind: InkSize
    let current: CGFloat
    let choose: (CGFloat) -> Void
    private let widths: [CGFloat] = [1, 1.5, 3, 5, 7]

    @ViewBuilder private func sample(_ width: CGFloat) -> some View {
        switch kind {
        case .highlight:
            Capsule().opacity(0.35).frame(width: 82, height: kind.points(width))
        case .line:
            Capsule().frame(width: 82, height: width)
        case .text:
            Text("Aa").font(.system(size: kind.points(width), weight: .semibold))
        case .mosaic:
            let side = kind.points(width)
            HStack(spacing: 1) {
                ForEach(0..<4) { i in
                    Rectangle().opacity(i.isMultiple(of: 2) ? 0.45 : 1).frame(width: side, height: side)
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(kind.rawValue).font(.headline).padding(.leading, 10).padding(.vertical, 5)
            ForEach(widths, id: \.self) { width in
                let selected = current == width
                Button { choose(width) } label: {
                    HStack(spacing: 9) {
                        sample(width).frame(width: 84)
                        Text(kind.label(width)).monospacedDigit().frame(width: 51, alignment: .trailing)
                        Image(systemName: "checkmark").fontWeight(.semibold).opacity(selected ? 1 : 0)
                    }.frame(width: 190, height: kind == .text || kind == .highlight ? 42 : 30)
                        .foregroundStyle(selected ? Color.peggyAccent : Color.primary)
                        .background(Color.peggyAccent.opacity(selected ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).actionHint(kind.rawValue + " · " + kind.label(width))
            }
        }.padding(9).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.1)))
    }
}
