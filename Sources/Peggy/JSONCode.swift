import SwiftUI

enum JSONCode {
    static let darkPaper = NSColor(srgbRed: 0.085, green: 0.11, blue: 0.17, alpha: 1)
    static let lightPaper = NSColor(srgbRed: 0.99, green: 0.99, blue: 1, alpha: 1)
    private static let tokens = try! NSRegularExpression(pattern: #""(?:[^"\\]++|\\.)*+"(\s*:)?|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false|null"#)

    static func styled(_ value: String, dark: Bool, size: CGFloat = 14) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.lineSpacing = 3
        let output = NSMutableAttributedString(string: value, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular),
            .foregroundColor: dark ? NSColor(white: 0.87, alpha: 1) : NSColor(white: 0.2, alpha: 1),
            .paragraphStyle: paragraph
        ])
        guard output.length < 120_000 else { return output }
        let colors = (dark ? [0x88caff,0x9ce5bd,0xffbe85,0xe1adff] : [0x1059a3,0x10754a,0xb1440c,0x8537ad]).map {
            NSColor(srgbRed: CGFloat($0 >> 16)/255, green: CGFloat(($0 >> 8) & 255)/255, blue: CGFloat($0 & 255)/255, alpha: 1)
        }
        let ns = value as NSString
        output.beginEditing()
        tokens.enumerateMatches(in: value, range: NSRange(location: 0, length: output.length)) { token, _, _ in
            guard let token else { return }
            var range = token.range
            let key = token.range(at: 1)
            let first = ns.character(at: range.location)
            let index = key.location != NSNotFound ? 0 : first == 34 ? 1 : first <= 57 ? 2 : 3
            if index == 0 { range.length -= key.length }
            output.addAttribute(.foregroundColor, value: colors[index], range: range)
        }
        output.endEditing()
        return output
    }

    @MainActor static func image(_ value: String, dark: Bool) -> CGImage? {
        guard !value.isEmpty, value.utf8.count <= 32000 else { return nil }
        let code = styled(value, dark: dark, size: 16)
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let width = min(900, max(400, ceil(code.size().width) + 10))
        let bounds = code.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: options)
        let w = width + 100, h = ceil(bounds.height) + 126
        guard h < 6000, w*h <= 4_000_000,
              let ctx = CGContext(data: nil, width: Int(w)*2, height: Int(h)*2, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: h*2)
        ctx.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let rect = NSRect(x: 0, y: 0, width: w, height: h)
        let start = dark ? NSColor(red: 0.28, green: 0.34, blue: 0.58, alpha: 1) : NSColor(red: 1, green: 0.85, blue: 0.69, alpha: 1)
        let end = dark ? NSColor(red: 0.21, green: 0.54, blue: 0.61, alpha: 1) : NSColor(red: 1, green: 0.7, blue: 0.56, alpha: 1)
        NSGradient(starting: start, ending: end)?.draw(in: rect, angle: 36)
        (dark ? darkPaper : lightPaper).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: 24, dy: 24), xRadius: 16, yRadius: 16).fill()
        for (i,color) in [NSColor.systemRed,.systemYellow,.systemGreen].enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 48+i*19, y: 45, width: 11, height: 11)).fill()
        }
        code.draw(with: NSRect(x: 50, y: 76, width: width, height: h-114), options: options)
        return ctx.makeImage()
    }
}

struct JSONEditor: NSViewRepresentable {
    @ObservedObject var model: JSONWindow
    let input: Bool
    @Environment(\.colorScheme) var scheme
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let text = scroll.documentView as! NSTextView
        text.isRichText = false
        text.isEditable = input
        text.isSelectable = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.usesFindPanel = true
        text.allowsUndo = input
        text.textContainerInset = NSSize(width: 12, height: 14)
        text.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        if input { text.delegate = model; model.editor = text }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        if input {
            if !text.hasMarkedText(), text.string != model.source { text.string = model.source }
        } else {
            let dark = scheme == .dark
            let value = model.output ?? ""
            let paper = dark ? JSONCode.darkPaper : JSONCode.lightPaper
            if text.string != value || text.backgroundColor != paper {
                text.backgroundColor = paper
                text.textStorage?.setAttributedString(JSONCode.styled(value, dark: dark))
            }
        }
    }
}
