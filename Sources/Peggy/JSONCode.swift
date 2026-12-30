import SwiftUI

enum JSONCode {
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
        let palette: [Int] = dark
            ? [0x88caff, 0x9ce5bd, 0xffbe85, 0xe1adff]
            : [0x1059a3, 0x10754a, 0xb1440c, 0x8537ad]
        let colors = palette.map { rgb in
            let red = CGFloat(rgb >> 16) / 255
            let green = CGFloat((rgb >> 8) & 255) / 255
            let blue = CGFloat(rgb & 255) / 255
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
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

}

struct JSONEditor: NSViewRepresentable {
    let page: JSONPage
    @Environment(\.colorScheme) var scheme
    func makeNSView(context: Context) -> NSScrollView {
        let view = page.scroll
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window, !(window.firstResponder is NSTextView) else { return }
            window.makeFirstResponder(view?.documentView)
        }
        return view
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if page.darkEditor != (scheme == .dark) {
            page.darkEditor = scheme == .dark
            page.highlight()
        }
    }
}
