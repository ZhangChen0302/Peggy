import SwiftUI
import Vision
import ImageIO

struct CapturedLine: Codable {
    let text: String
    let box: CGRect
    var row = 0

    // Vision can emit separate observations for a log label, value and status.
    static func ordered(_ fragments: [CapturedLine]) -> [CapturedLine] {
        var rows = [[CapturedLine]]()
        for var part in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first,
               first.box.midY - part.box.midY <= max(first.box.height, part.box.height) * 0.45 {
                part.row = rows.count - 1
                rows[part.row].append(part)
            } else {
                part.row = rows.count
                rows.append([part])
            }
        }
        return rows.flatMap { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    static func joined(_ lines: [CapturedLine]) -> String {
        var previous: Int?
        var text = ""
        for line in lines {
            if let previous { text += previous == line.row ? " " : "\n" }
            text += line.text
            previous = line.row
        }
        return text
    }
}

// Keep Vision's model cache out of the resident menu-bar process. Both ends
// exchange only the rendered crop and its recognition results over private pipes.
enum OCRWorker {
    static func perform() throws {
        let bytes = FileHandle.standardInput.readDataToEndOfFile()
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        let lines = try LocalReader.recognize(image)
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(lines))
    }

    static func run(_ image: CGImage) throws -> [CapturedLine] {
        guard let executable = Bundle.main.executableURL, let bytes = image.shotPNG else { throw CocoaError(.fileReadUnknown) }
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = ["--ocr-worker"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        do {
            try input.fileHandleForWriting.write(contentsOf: bytes)
            try input.fileHandleForWriting.close()
        } catch {
            try? input.fileHandleForWriting.close()
            throw error
        }
        let response = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
        return try JSONDecoder().decode([CapturedLine].self, from: response)
    }
}

private enum LocalReader {
    static func recognize(_ image: CGImage) throws -> [CapturedLine] {
        let request = VNRecognizeTextRequest()
        // Revision 2 supports Chinese and English with lower first-use latency on the test Mac.
        request.revision = VNRecognizeTextRequestRevision2
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return CapturedLine.ordered((request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return CapturedLine(text: text, box: observation.boundingBox)
        })
    }
}

// Present above floating tools while in use, then let other applications cover it.
final class OCRResultPanel: TranslationWindow {
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        if toolAccessory?.pinned != true { level = .normal }
    }
}

@MainActor
final class TextCapture: NSObject, NSWindowDelegate {
    private let pasteboard: NSPasteboard
    private let queue = DispatchQueue(label: "peggy.ocr", qos: .userInitiated)
    private var work: DispatchWorkItem?
    private var generation = UUID()
    private var toast: NSPanel?
    private var timeout: Task<Void, Never>?
    private var reviews = [NSPanel]()
    var review: NSPanel? { reviews.last }
    private(set) var busy = false
    var sendText: (String, TextAction) -> Void = { _, _ in }
    init(_ pasteboard: NSPasteboard) { self.pasteboard = pasteboard }

    func closeWindows() {
        cancel()
        for window in reviews { window.close() }
    }

    func cancel() {
        generation = UUID()
        work?.cancel()
        work = nil
        busy = false
        dismissToast()
    }
    func read(_ image: CGImage, quick: Bool = false, forTranslation: Bool = false) {
        run(quick: quick, forTranslation: forTranslation) { image }
    }
    func readFile(_ url: URL) {
        readDrop(.file(url))
    }
    func readDrop(_ input: DroppedImage) {
        run(quick: false) { try input.preview() }
    }
    private func run(quick: Bool, forTranslation: Bool = false, source: @escaping () throws -> CGImage) {
        cancel()
        busy = true
        let id = generation
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        let count = pasteboard.changeCount
        show("正在本机取字…", button: "取消", seconds: nil) { [weak self] in self?.cancel() }
        let job = DispatchWorkItem { [weak self] in
            let result = Result {
                let image = try source()
                return (image, try OCRWorker.run(image))
            }
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.busy = false
                self.work = nil
                guard case let .success((image, lines)) = result else { self.show("取字失败，请检查图片或重新框选"); return }
                guard !lines.isEmpty else { self.show("没有识别到文字，请重新框选"); return }
                let text = CapturedLine.joined(lines)
                if forTranslation {
                    self.dismissToast()
                    self.sendText(text, .translate)
                    return
                }
                let copied = quick && self.pasteboard.changeCount == count && self.copy(text)
                self.open(image, lines, screen: screen, protectedClipboard: quick && !copied)
            }
        }
        work = job
        queue.async(execute: job)
    }

    private func copy(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
    private func dismissToast() {
        timeout?.cancel()
        toast?.orderOut(nil)
        toast = nil
    }
    private func show(_ title: String, button: String? = nil, seconds: Int? = 5, action: @escaping () -> Void = {}) {
        dismissToast()
        let panel = CaptureHelperPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSHostingView(rootView: HStack(spacing: 12) {
            Image(systemName: "text.viewfinder").foregroundStyle(Color.peggyAccent)
            Text(title).font(.system(size: 13, weight: .medium))
            if let button {
                Button(button) { [weak self] in self?.dismissToast(); action() }.buttonStyle(.plain).foregroundStyle(Color.peggyAccent)
            }
        }.padding(.horizontal, 16).padding(.vertical, 12).background(.regularMaterial, in: Capsule()).fixedSize())
        panel.contentView = view
        let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let size = view.fittingSize
        panel.setFrame(CGRect(x: area.midX - size.width/2, y: area.maxY - size.height - 32, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        toast = panel
        if let seconds {
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                self?.dismissToast()
            }
        }
    }

    private func open(_ image: CGImage, _ lines: [CapturedLine], screen: NSScreen?, protectedClipboard: Bool) {
        dismissToast()
        let window = OCRResultPanel(contentRect: CGRect(x: 0, y: 0, width: 800, height: 440),
                                       styleMask: [.titled, .closable, .resizable, .miniaturizable, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = protectedClipboard ? "取字 · 未改写剪贴板" : "取字"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: TextReview(image: image, lines: lines,
            copy: { [weak self] in self?.copy($0) == true }, send: { [weak self] in self?.sendText($0, $1) }))
        window.peggyLabel = "取字结果"
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.prepareTool(.ocr, screen: screen, cascade: CGFloat(reviews.count % 5) * 18)
        reviews.append(window)
        window.recallPeggyWindow()
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSPanel else { return }
        window.peggyLabel = nil
        window.contentView = nil
        reviews.removeAll { $0 === window }
    }
}

private struct TextReview: View {
    let image: CGImage
    let lines: [CapturedLine]
    let copy: (String) -> Bool
    let send: (String, TextAction) -> Void
    @State private var selected = Set<Int>()
    @State private var text = ""
    @State private var status = ""
    @State private var edited = false
    private func refresh() {
        text = CapturedLine.joined(lines.indices.filter { selected.isEmpty || selected.contains($0) }.map { lines[$0] })
        edited = false
        status = ""
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Label("本机识别", systemImage: "text.viewfinder").font(.headline)
                Text(selected.isEmpty ? "共 \(Set(lines.map(\.row)).count) 行" : "已选 \(selected.count) 处").foregroundStyle(.secondary)
                Spacer()
                if edited || !selected.isEmpty { Button("恢复全文") { selected.removeAll(); refresh() } }
                Button("合并换行") { text = text.replacingOccurrences(of: "\n", with: " "); edited = true; status = "" }.actionHint("将换行替换为空格")
            }
            HStack(spacing: 12) {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .overlay {
                        GeometryReader { proxy in
                            ForEach(lines.indices, id: \.self) { i in
                                let b = lines[i].box
                                let chosen = selected.contains(i)
                                Button {
                                    if chosen { selected.remove(i) } else { selected.insert(i) }
                                    refresh()
                                } label: {
                                    RoundedRectangle(cornerRadius: 3).fill(Color.peggyAccent.opacity(chosen ? 0.32 : 0.06))
                                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.peggyAccent.opacity(chosen ? 1 : 0.4)))
                                }.buttonStyle(.plain).actionHint(lines[i].text).disabled(edited)
                                    .frame(width: b.width * proxy.size.width, height: b.height * proxy.size.height)
                                    .position(x: b.midX * proxy.size.width, y: (1 - b.midY) * proxy.size.height)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                TextEditor(text: Binding(get: { text }, set: { text = $0; edited = true; status = "" }))
                    .font(.system(size: 15)).scrollContentBackground(.hidden).padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Text(status.isEmpty ? (edited ? "恢复全文后可重新选字" : "点击原图选字，可多选") : status).foregroundStyle(.secondary)
                Spacer()
                Menu("更多") {
                    Button("新建草稿") { send(text, .draft) }
                    Button("生成二维码") { send(text, .code) }
                }.fixedSize().disabled(text.isEmpty).actionHint("用当前文字新建草稿或生成二维码")
                Button("送到翻译…") { send(text, .translate) }.actionHint("翻译当前文字").disabled(text.isEmpty)
                Button("复制文字") { status = copy(text) ? "已复制" : "复制失败" }.actionHint("复制当前文字到剪贴板").buttonStyle(.borderedProminent).disabled(text.isEmpty)
            }
        }.padding(18).frame(minWidth: 620, minHeight: 320).background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
            .onAppear { refresh() }
    }
}
