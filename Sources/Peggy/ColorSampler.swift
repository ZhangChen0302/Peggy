import SwiftUI

enum SampleFormat: String, CaseIterable { case hex = "HEX", rgb = "RGB", hsl = "HSL" }

struct Swatch: Codable, Equatable {
    let r, g, b: Int
    var color: NSColor { NSColor(srgbRed: CGFloat(r)/255, green: CGFloat(g)/255, blue: CGFloat(b)/255, alpha: 1) }
    func value(_ format: SampleFormat) -> String {
        switch format {
        case .hex: return String(format: "#%02X%02X%02X", r, g, b)
        case .rgb: return "rgb(\(r), \(g), \(b))"
        case .hsl:
            let red = Double(r)/255, green = Double(g)/255, blue = Double(b)/255
            let hi = max(red, green, blue), lo = min(red, green, blue)
            let delta = hi - lo, light = (hi + lo)/2
            let saturation = delta == 0 ? 0 : delta / (1 - abs(2 * light - 1))
            var hue = 0.0
            if delta > 0 {
                if hi == red { hue = (green - blue) / delta }
                else if hi == green { hue = (blue - red) / delta + 2 }
                else { hue = (red - green) / delta + 4 }
            }
            return "hsl(\((Int((hue * 60).rounded()) + 360) % 360), \(Int((saturation * 100).rounded()))%, \(Int((light * 100).rounded()))%)"
        }
    }

    static func sample(_ image: CGImage, pixel: CGPoint) -> Self? {
        guard let crop = image.cropping(to: CGRect(origin: pixel, size: CGSize(width: 1, height: 1))),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return withExtendedLifetime(context) {
            Self(r: Int(bytes[0]), g: Int(bytes[1]), b: Int(bytes[2]))
        }
    }
}

@MainActor
final class ColorShelf: NSObject, ObservableObject, NSWindowDelegate {
    private let defaults: UserDefaults
    private let board: NSPasteboard
    private(set) var panel: NSPanel?
    @Published var format: SampleFormat { didSet { defaults.set(format.rawValue, forKey: "picker.format") } }
    @Published var recent = [Swatch]()
    @Published var groups: [String: [Swatch]] {
        didSet { defaults.set(try? JSONEncoder().encode(groups), forKey: "picker.groups") }
    }
    init(defaults: UserDefaults, board: NSPasteboard) {
        self.defaults = defaults
        self.board = board
        format = SampleFormat(rawValue: defaults.string(forKey: "picker.format") ?? "") ?? .hex
        groups = defaults.data(forKey: "picker.groups").flatMap { try? JSONDecoder().decode([String: [Swatch]].self, from: $0) } ?? [:]
    }
    func output(_ colors: [Swatch], css: Bool) -> String {
        if !css { return colors.map { $0.value(format) }.joined(separator: "\n") }
        let lines = colors.enumerated().map { "  --color-\($0.offset + 1): \($0.element.value(format));" }
        return ":root {\n" + lines.joined(separator: "\n") + "\n}"
    }
    @discardableResult func copy(_ colors: [Swatch], css: Bool = false) -> Bool {
        guard !colors.isEmpty else { return false }
        board.clearContents()
        return board.setString(output(colors, css: css), forType: .string)
    }
    func open() {
        if let panel { panel.recallPeggyWindow(); return }
        let window = TranslationWindow(contentRect: CGRect(x: 0, y: 0, width: 510, height: 390),
                                       styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "取色 · 色板"
        window.peggyLabel = "我的色板"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: PaletteView(shelf: self))
        window.prepareTool(.colors)
        panel = window
        window.recallPeggyWindow()
    }
    func windowWillClose(_ notification: Notification) { panel = nil }
}

private struct PaletteView: View {
    @ObservedObject var shelf: ColorShelf
    @State private var group = ""
    @State private var name = ""
    @State private var status = ""
    var colors: [Swatch] { group.isEmpty ? shelf.recent : shelf.groups[group] ?? [] }
    func copy(_ items: [Swatch], css: Bool = false) {
        status = shelf.copy(items, css: css) ? "已复制" : "复制失败"
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("色板", selection: $group) {
                    Text("最近取色").tag("")
                    ForEach(shelf.groups.keys.sorted(), id: \.self) { Text("收藏 · " + $0).tag($0) }
                }.labelsHidden()
                Spacer()
                Picker("格式", selection: $shelf.format) {
                    ForEach(SampleFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 180)
            }
            if colors.isEmpty {
                ContentUnavailableView("还没有颜色", systemImage: "eyedropper", description: Text("先从菜单栏选择取色或连续取色"))
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(colors.indices, id: \.self) { i in
                            let item = colors[i]
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: item.color)).frame(width: 50, height: 30)
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(.secondary.opacity(0.25)))
                                Text(item.value(shelf.format)).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                                Spacer()
                                Button { copy([item]) } label: { Image(systemName: "doc.on.doc") }.actionHint("复制颜色")
                                Menu {
                                    Button("默认收藏") { shelf.groups["默认收藏", default: []].append(item) }
                                    ForEach(shelf.groups.keys.sorted().filter { $0 != "默认收藏" && $0 != group }, id: \.self) { key in
                                        Button(key) { shelf.groups[key, default: []].append(item) }
                                    }
                                } label: { Image(systemName: "star") }.menuStyle(.borderlessButton).fixedSize().actionHint("收藏到分组")
                                Button {
                                    var next = colors
                                    next.remove(at: i)
                                    if group.isEmpty { shelf.recent = next }
                                    else if next.isEmpty { shelf.groups[group] = nil; group = "" }
                                    else { shelf.groups[group] = next }
                                } label: { Image(systemName: "minus.circle") }.actionHint("移除此颜色")
                            }.buttonStyle(.plain).padding(7).background(.background, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
            }
            HStack {
                TextField("新分组名称", text: $name).textFieldStyle(.roundedBorder)
                let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
                Button("整组收藏") {
                    shelf.groups[key] = colors
                    group = key
                    name = ""
                }.disabled(key.isEmpty || colors.isEmpty || shelf.groups[key] != nil)
            }
            HStack {
                Text(status.isEmpty ? "\(colors.count) 个颜色" : status).foregroundStyle(.secondary)
                Spacer()
                Button("复制整组") { copy(colors) }
                Button("复制 CSS 变量") { copy(colors, css: true) }.buttonStyle(.borderedProminent)
            }.disabled(colors.isEmpty)
        }.padding(16).frame(minWidth: 450, maxWidth: .infinity, minHeight: 290, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
            .onChange(of: group) { status = "" }
    }
}

final class ColorSampler: NSView {
    let image: CGImage
    let shelf: ColorShelf
    let continuous: Bool
    var finish: () -> Void = {}
    private(set) var pixel = CGPoint.zero
    private(set) var picked = [Swatch]() { didSet { needsLayout = true } }
    private let valueLabel = NSTextField(labelWithString: "")
    private let actionLabel = NSTextField(labelWithString: "")
    private let helpLabel = NSTextField(labelWithString: "F 切换格式   ·   Esc 取消")
    private var sample: Swatch?
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    init(frame: CGRect, image: CGImage, shelf: ColorShelf, continuous: Bool) {
        self.image = image
        self.shelf = shelf
        self.continuous = continuous
        super.init(frame: frame)
        valueLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        actionLabel.font = .systemFont(ofSize: 12)
        helpLabel.font = .systemFont(ofSize: 11)
        for label in [valueLabel, actionLabel, helpLabel] {
            label.textColor = .white
            label.alignment = .center
            addSubview(label)
        }
        needsLayout = true
    }

    // Let AppKit lay out text independently of the magnifier's drawing context.
    override func layout() {
        super.layout()
        let box = loupe
        sample = Swatch.sample(image, pixel: pixel)
        valueLabel.stringValue = sample?.value(shelf.format) ?? ""
        actionLabel.stringValue = continuous ? "已选 \(picked.count) · 空格取色 · 回车查看" : "点击或回车复制 · 方向键微调"
        valueLabel.frame = CGRect(x: box.minX + 33, y: box.minY + 48, width: box.width - 40, height: 18)
        actionLabel.frame = CGRect(x: box.minX, y: box.minY + 25, width: box.width, height: 18)
        helpLabel.frame = CGRect(x: box.minX, y: box.minY + 7, width: box.width, height: 17)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var scaleX: CGFloat { CGFloat(image.width) / bounds.width }
    private var scaleY: CGFloat { CGFloat(image.height) / bounds.height }
    private var target: CGRect {
        CGRect(x: (pixel.x + 0.5) / scaleX - 6, y: bounds.height - (pixel.y + 0.5) / scaleY - 6, width: 12, height: 12)
    }
    private var loupe: CGRect {
        let x = (pixel.x + 0.5) / scaleX, y = bounds.height - (pixel.y + 0.5) / scaleY
        return CGRect(x: x + 238 < bounds.width ? x + 18 : x - 238,
                      y: y > 241 ? y - 241 : y + 18, width: 220, height: 223).integral
    }
    func move(to point: CGPoint) {
        setPixel(floor(point.x * scaleX), floor((bounds.height - point.y) * scaleY))
    }
    private func setPixel(_ x: CGFloat, _ y: CGFloat) {
        setNeedsDisplay(loupe.insetBy(dx: -2, dy: -2))
        setNeedsDisplay(target.insetBy(dx: -3, dy: -3))
        needsLayout = true
        pixel = CGPoint(x: min(max(0, x), CGFloat(image.width - 1)), y: min(max(0, y), CGFloat(image.height - 1)))
        setNeedsDisplay(target.insetBy(dx: -3, dy: -3))
        setNeedsDisplay(loupe.insetBy(dx: -2, dy: -2))
    }
    override func mouseMoved(with event: NSEvent) { move(to: event.locationInWindow) }
    override func mouseDown(with event: NSEvent) { move(to: event.locationInWindow); take() }
    private func take() {
        guard let color = Swatch.sample(image, pixel: pixel) else { NSSound.beep(); return }
        if continuous {
            picked.append(color)
            setNeedsDisplay(loupe)
        } else {
            guard shelf.copy([color]) else { NSSound.beep(); return }
            shelf.recent = Array((shelf.recent + [color]).suffix(40))
            finish()
        }
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: finish()
        case 123: setPixel(pixel.x - 1, pixel.y)
        case 124: setPixel(pixel.x + 1, pixel.y)
        case 125: setPixel(pixel.x, pixel.y + 1)
        case 126: setPixel(pixel.x, pixel.y - 1)
        case 3:
            switch shelf.format { case .hex: shelf.format = .rgb; case .rgb: shelf.format = .hsl; case .hsl: shelf.format = .hex }
            needsLayout = true
            setNeedsDisplay(loupe)
        case 51: _ = picked.popLast(); setNeedsDisplay(loupe)
        case 49: take()
        case 36, 76:
            if !continuous { take() }
            else if !picked.isEmpty { shelf.recent = picked; finish(); shelf.open() }
            else { NSSound.beep() }
        default: break
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: bounds)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: target)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: target)
        let box = loupe
        guard box.intersects(dirtyRect), let color = sample else { return }
        NSColor(white: 0.09, alpha: 0.96).setFill()
        NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14).fill()
        let grid = CGRect(x: box.midX - 66, y: box.maxY - 144, width: 132, height: 132)
        let sample = CGRect(x: pixel.x - 5, y: pixel.y - 5, width: 11, height: 11)
        let clipped = sample.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if let region = image.cropping(to: clipped) {
            ctx.draw(region, in: CGRect(x: grid.minX + (clipped.minX - sample.minX) * 12,
                                        y: grid.minY + (sample.maxY - clipped.maxY) * 12,
                                        width: clipped.width * 12, height: clipped.height * 12))
        }
        ctx.setStrokeColor(NSColor.gray.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(0.5)
        for i in 0...11 {
            let d = CGFloat(i * 12)
            ctx.strokeLineSegments(between: [CGPoint(x: grid.minX + d, y: grid.minY), CGPoint(x: grid.minX + d, y: grid.maxY),
                                            CGPoint(x: grid.minX, y: grid.minY + d), CGPoint(x: grid.maxX, y: grid.minY + d)])
        }
        ctx.setLineWidth(2)
        let center = CGRect(x: grid.midX - 6, y: grid.midY - 6, width: 12, height: 12)
        ctx.setStrokeColor(NSColor.black.cgColor); ctx.stroke(center.insetBy(dx: -2, dy: -2))
        ctx.setStrokeColor(NSColor.white.cgColor); ctx.stroke(center)
        color.color.setFill()
        NSBezierPath(roundedRect: CGRect(x: box.minX + 12, y: box.minY + 48, width: 18, height: 18), xRadius: 5, yRadius: 5).fill()
        for (i, sample) in picked.suffix(5).enumerated() {
            sample.color.setFill()
            NSBezierPath(roundedRect: CGRect(x: box.maxX - 30, y: grid.maxY - 20 - CGFloat(i * 25), width: 18, height: 18), xRadius: 5, yRadius: 5).fill()
        }
    }
}
