import AppKit

enum ImageAction: String, CaseIterable {
    case extract = "取字并校对", translate = "取字并翻译…", scan = "识别二维码"
    case pin = "钉在屏幕上", board = "加入画板", annotate = "标注图片…", shelf = "放入文件中转"

    var required: [Peg] {
        switch self {
        case .extract: [.ocr]
        case .translate: [.ocr, .translation]
        case .scan: [.qr]
        case .pin, .annotate: [.screenshot]
        case .board: [.canvas]
        case .shelf: [.shelf]
        }
    }
}

enum TextAction: String, CaseIterable {
    case translate = "送到翻译…", draft = "新建草稿", compare = "送到文本对比…", json = "送到 JSON 工具…", code = "生成二维码"
    var peg: Peg {
        switch self {
        case .translate: .translation
        case .json: .json
        case .compare: .diff
        case .draft: .scratch
        case .code: .qr
        }
    }
}

extension Hooks {
    func send(_ text: String, to action: TextAction, from source: String) {
        guard !text.isEmpty else { return }
        guard enabled(action.peg) else { managePegs(); return }
        switch action {
        case .translate:
            translator.present(TextSelection(text: text, hint: "来自\(source)，确认服务后按回车翻译。", confirm: true),
                               at: NSEvent.mouseLocation)
        case .json: json.open(text)
        case .compare: diff.open(text)
        case .draft:
            scratch.create(text: text)
            scratch.open()
        case .code:
            screenshot.qr.update(text)
            screenshot.qr.open()
        }
    }

    func send(_ image: CGImage, to action: ImageAction) {
        guard action.required.allSatisfy({ enabled($0) }) else { managePegs(); return }
        switch action {
        case .extract: screenshot.reader.read(image)
        case .translate: screenshot.reader.read(image, forTranslation: true)
        case .scan: screenshot.qr.read(image)
        case .pin: screenshot.pinImported(image)
        case .annotate: screenshot.annotate(image)
        case .board:
            do { try canvas.add(image) }
            catch { canvas.notice = "加入画板失败，请检查磁盘空间"; canvas.open() }
        case .shelf:
            let item = NSPasteboardItem()
            guard let data = image.shotPNG, item.setData(data, forType: .png) else { NSSound.beep(); return }
            shelf.receive([item])
        }
    }
}
