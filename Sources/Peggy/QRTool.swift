import SwiftUI
import CoreImage
import Vision
import UniformTypeIdentifiers

enum QRCodec {
    static func generate(_ text: String) -> CGImage? {
        guard !text.isEmpty, text.utf8.count <= 2331,
              let qr = CIFilter(name: "CIQRCodeGenerator", parameters: [
                "inputMessage": Data(text.utf8), "inputCorrectionLevel": "M"
              ])?.outputImage else { return nil }
        // Integer module scale and four extra white modules on every edge.
        let n = Int(qr.extent.width)
        let scale = max(4, 900 / (n + 8))
        let side = (n + 8) * scale
        guard let bitmap = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(qr, from: qr.extent),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.interpolationQuality = .none
        ctx.draw(bitmap, in: CGRect(x: scale * 4, y: scale * 4, width: n * scale, height: n * scale))
        return ctx.makeImage()
    }

    static func decode(_ image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        var seen = Set<String>()
        return (request.results ?? []).compactMap(\.payloadStringValue).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

private final class QRPanel: TranslationWindow {
    var pasteImage: () -> Bool = { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, event.modifierFlags.intersection([.command,.shift,.option,.control]) == .command {
            if event.keyCode == 9 && pasteImage() { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class QRTool: NSObject, ObservableObject, NSWindowDelegate {
    private let board: NSPasteboard
    let scan: () -> Void
    private(set) var panel: NSPanel?
    @Published private(set) var text = ""
    @Published private(set) var image: CGImage?
    @Published private(set) var results: [String] = []
    @Published private(set) var message = ""
    @Published private(set) var reading = false
    private var work: Task<Void, Never>?

    init(board: NSPasteboard, scan: @escaping () -> Void) {
        self.board = board
        self.scan = scan
    }

    func open() {
        if panel == nil {
            let win = QRPanel(contentRect: CGRect(x: 0, y: 0, width: 630, height: 348),
                              styleMask: [.titled,.closable,.resizable], backing: .buffered, defer: false)
            win.title = "二维码"
            win.peggyLabel = "二维码"
            win.isReleasedWhenClosed = false
            win.isRestorable = false
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
            win.delegate = self
            win.pasteImage = { [weak self] in self?.pasteImage() == true }
            win.contentView = NSHostingView(rootView: QRCard(tool: self))
            win.prepareTool(.qr)
            panel = win
        }
        panel?.recallPeggyWindow()
    }

    func windowWillClose(_ notification: Notification) {
        work?.cancel()
        work = nil
        panel = nil
        text = ""
        image = nil
        results = []
        message = ""
        reading = false
    }

    func update(_ value: String, fromScan: Bool = false) {
        work?.cancel()
        reading = false
        if !fromScan { results = [] }
        text = value
        image = nil
        message = ""
        guard !value.isEmpty else { return }
        guard value.utf8.count <= 2331 else { message = "内容太长，请缩短后再生成"; return }
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(130))
            guard !Task.isCancelled else { return }
            let code = await Task.detached { QRCodec.generate(value) }.value
            guard !Task.isCancelled else { return }
            self?.image = code
            if code == nil { self?.message = "生成失败，请缩短内容" }
        }
    }

    func choose() {
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = [.image]
        dialog.allowsMultipleSelection = false
        NSApp.activate()
        if dialog.runModal() == .OK, let url = dialog.url { readFile(url) }
    }

    func pasteImage() -> Bool {
        if board.types?.contains(.fileURL) == true, let file = NSURL(from: board) as URL?, file.isFileURL {
            readFile(file)
            return true
        }
        guard let data = board.data(forType: .png) ?? board.data(forType: .tiff) else { return false }
        recognize { NSBitmapImageRep(data: data)?.cgImage }
        return true
    }

    func readFile(_ file: URL) { readDrop(.file(file)) }
    func readDrop(_ input: DroppedImage) { recognize { try? input.preview(maxPixelSize: 4096) } }
    func read(_ source: CGImage) { recognize { source } }

    private func recognize(_ source: @escaping @Sendable () -> CGImage?) {
        open()
        work?.cancel()
        reading = true
        message = "正在识别…"
        results = []
        image = nil
        work = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { () -> [String]? in
                guard let input = source() else { return nil }
                return try? QRCodec.decode(input)
            }.value
            guard let self, !Task.isCancelled else { return }
            results = found ?? []
            if let first = results.first { update(first, fromScan: true) }
            else {
                update(text)
                message = found == nil ? "无法读取图片，请换一张重试" : "未找到二维码，请保留完整边缘"
            }
        }
    }

    var link: URL? {
        guard !text.contains(where: { $0.isWhitespace }), let url = URL(string: text),
              ["https","http"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    func copyImage() {
        guard let image else { return }
        message = Screenshot.copy(image, to: board) ? "已复制二维码" : "复制失败"
    }
    func copyText() {
        guard !text.isEmpty else { return }
        board.clearContents()
        message = board.setString(text, forType: .string) ? "已复制文字" : "复制失败"
    }
    func save() {
        guard let image, let panel else { return }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.nameFieldStringValue = "二维码.png"
        dialog.beginSheetModal(for: panel) { [weak self] result in
            guard result == .OK, let url = dialog.url else { return }
            do { try Screenshot.save(image, at: url); self?.message = "已保存 PNG" }
            catch { self?.message = "保存失败，请检查目录权限" }
        }
    }
}

private struct QRCard: View {
    @ObservedObject var tool: QRTool
    @FocusState private var editing: Bool
    @State private var targeted = false
    var body: some View {
        VStack(spacing: 15) {
            HStack(spacing: 12) {
                Label("二维码", systemImage: "qrcode").font(.title3.bold())
                Spacer()
                Button(action: tool.choose) { Label("打开图片", systemImage: "photo") }.actionHint("从图片识别二维码")
                Button(action: tool.scan) { Label("框选识别", systemImage: "viewfinder") }.actionHint("框选屏幕识别二维码")
            }
            HStack(spacing: 18) {
                VStack(spacing: 10) {
                    HStack {
                        Text(tool.results.isEmpty ? "文字或网址" : "识别结果").font(.headline)
                        if tool.results.count > 1 {
                            Picker("", selection: Binding(get: { tool.text }, set: { tool.update($0, fromScan: true) })) {
                                ForEach(tool.results.indices, id: \.self) { i in
                                    Text("第 \(i+1) / \(tool.results.count) 个").tag(tool.results[i])
                                }
                            }.labelsHidden().fixedSize()
                        }
                        Spacer()
                        Button("清空") { tool.update(""); editing = true }.buttonStyle(.plain).actionHint("清空二维码内容").foregroundStyle(.secondary)
                    }.frame(height: 23)
                    TextEditor(text: Binding(get: { tool.text }, set: { tool.update($0) }))
                        .font(.system(size: 15)).focused($editing).scrollContentBackground(.hidden)
                        .padding(9).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(alignment: .topLeading) {
                            if tool.text.isEmpty {
                                Text("输入内容生成二维码，或粘贴图片识别").foregroundStyle(.tertiary).padding(14).allowsHitTesting(false)
                            }
                        }
                    HStack {
                        Text("\(tool.text.utf8.count) 字节").foregroundStyle(.secondary).font(.caption)
                        Spacer()
                        if let url = tool.link { Button("打开网址") { NSWorkspace.shared.open(url) }.actionHint(url.absoluteString) }
                        Button("复制文字", action: tool.copyText).actionHint("复制二维码内容").disabled(tool.text.isEmpty)
                    }
                }
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14).fill(.white)
                        if tool.reading { ProgressView() }
                        else if let image = tool.image {
                            Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit().padding(5)
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "qrcode.viewfinder").font(.system(size: 52)).foregroundStyle(Color.peggyAccent)
                                Text("拖入图片识别").foregroundStyle(.gray)
                            }
                        }
                    }.frame(width: 214, height: 214)
                    HStack {
                        Button("保存 PNG", action: tool.save).actionHint("保存二维码图片")
                        Button("复制二维码", action: tool.copyImage).actionHint("复制二维码图片").buttonStyle(.borderedProminent)
                    }.disabled(tool.image == nil || tool.reading)
                }
            }
            HStack {
                Text(tool.message.isEmpty ? "本机处理 · 关闭窗口后清空" : tool.message)
                Spacer()
                Text("⌘V 粘贴文字或图片")
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(minWidth: 570, minHeight: 345)
            .background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.peggyAccent, lineWidth: targeted ? 3 : 0))
            .dropDestination(for: DroppedImage.self) { images, _ in
                guard images.count == 1, let first = images.first else { return false }
                tool.readDrop(first)
                return true
            } isTargeted: { targeted = $0 }
            .onAppear { editing = true }
    }
}
