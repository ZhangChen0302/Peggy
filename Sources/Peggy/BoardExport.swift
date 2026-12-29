import SwiftUI
import UniformTypeIdentifiers
import PeggyCore

struct BoardExport {
    enum Layout: String, CaseIterable { case original = "原布局", row = "横排", column = "竖排" }
    enum Background: String, CaseIterable { case paper = "点阵", white = "纯白", clear = "透明" }
    enum Format: String, CaseIterable {
        case png = "PNG", jpeg = "JPEG", pdf = "PDF"
        var type: UTType {
            switch self { case .png: .png; case .jpeg: .jpeg; case .pdf: .pdf }
        }
    }
    var layout = Layout.original
    var background = Background.paper
    var format = Format.png
    var padding: CGFloat = 16
    var gap: CGFloat = 20

    func data(_ image: CGImage) throws -> Data {
        switch format {
        case .png:
            if let data = image.shotPNG { return data }
        case .jpeg:
            if let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.92]) { return data }
        case .pdf:
            let data = NSMutableData()
            var page = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            if let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil) {
                context.beginPDFPage(nil)
                context.draw(image, in: page)
                context.endPDFPage()
                context.closePDF()
                return data as Data
            }
        }
        throw CocoaError(.fileWriteUnknown)
    }
}

struct ExportOptions: View {
    @ObservedObject var board: ShotBoard
    @Binding var visible: Bool
    @State private var options = BoardExport()
    @State private var selected = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("拼图导出").font(.headline)
            if board.selectedCount > 0 {
                Toggle("仅导出选中的 \(board.selectedCount) 张", isOn: $selected)
            }
            Picker("布局", selection: $options.layout) {
                ForEach(BoardExport.Layout.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            Picker("背景", selection: $options.background) {
                ForEach(BoardExport.Background.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            slider("边距", $options.padding)
            if options.layout != .original {
                slider("间距", $options.gap)
                Text("重新排列只影响导出，独立于图片的标注不会出现在拼图中。").font(.caption).foregroundStyle(.secondary)
            }
            Picker("格式", selection: $options.format) {
                ForEach(BoardExport.Format.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            if options.format == .jpeg && options.background == .clear {
                Text("JPEG 不支持透明背景，保存时改用纯白。").font(.caption)
            }
            HStack {
                Button("取消") { visible = false }
                Spacer()
                Button("复制 PNG") { export(false) }
                Button("保存…") { export(true) }.buttonStyle(.borderedProminent)
            }
        }.padding(18).frame(width: 350)
        .onAppear { selected = board.selectedCount > 1 }
    }
    private func slider(_ title: String, _ value: Binding<CGFloat>) -> some View {
        HStack {
            Text(title)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: 0...96)
            Text("\(Int(value.wrappedValue)) pt").monospacedDigit().frame(width: 48)
        }
    }
    private func export(_ save: Bool) {
        visible = false
        board.exportAll(save: save, selectedOnly: selected, options: options)
    }
}
