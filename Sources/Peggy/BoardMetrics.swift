import SwiftUI
import PeggyCore

struct BoardTools: View {
    @ObservedObject var editor: BoardEditor
    let draft: SlotLayout<Hook>
    let accent: Color

    private func dimension(_ title: String, value: Int, limits: ClosedRange<Int>,
                           change: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 2) {
            Button { change(value - 1) } label: { Image(systemName: "minus").frame(width: 24, height: 30).contentShape(Rectangle()) }
                .actionHint("减少" + title).disabled(value <= limits.lowerBound)
            Text("\(value) " + title).monospacedDigit().frame(minWidth: 38)
            Button { change(value + 1) } label: { Image(systemName: "plus").frame(width: 24, height: 30).contentShape(Rectangle()) }
                .actionHint("增加" + title).disabled(value >= limits.upperBound)
        }.background(Color.tile.opacity(0.7), in: RoundedRectangle(cornerRadius: 9))
    }

    var body: some View {
        HStack(spacing: 6) {
            if let selected = editor.selected, draft[selected] != nil {
                let size = editor.resizing ?? draft.size(at: selected)
                dimension("列", value: size.columns, limits: 1...draft.columns) {
                    editor.resize(selected, to: TileSize(columns: $0, rows: size.rows))
                }
                dimension("行", value: size.rows, limits: 1...TileSize.maxRows) {
                    editor.resize(selected, to: TileSize(columns: size.columns, rows: $0))
                }
                Button { editor.resize(selected, to: .single) } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 26, height: 30)
                }.actionHint("恢复为 1×1").disabled(size == .single)
                Spacer(minLength: 2)
                Button { editor.remove(selected) } label: {
                    Image(systemName: "minus.circle").frame(width: 26, height: 30)
                }.actionHint("摘下挂钩")
            } else if editor.source != nil {
                Text(editor.hint)
            } else {
                dimension("列", value: draft.columns, limits: 4...8) {
                    editor.setBoard(columns: $0, rows: draft.minimumRows)
                }
                let rows = max(1, draft.rows(editing: false))
                dimension("行", value: draft.minimumRows == 0 ? rows : draft.minimumRows, limits: 1...6) {
                    editor.setBoard(columns: draft.columns, rows: min(6, $0))
                }.help("设置最少保留的行数，挂件增多时自动扩展")
                Button("自动") { editor.setBoard(columns: draft.columns, rows: 0) }
                    .foregroundStyle(draft.minimumRows == 0 ? accent : .secondary)
                    .actionHint("高度跟随内容，屏幕放不下时滚动")
                Spacer(minLength: 0)
                Button { editor.openLibrary(at: nil) } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 18)).foregroundStyle(accent)
                }.actionHint("挂件库")
            }
        }.buttonStyle(PeggyButtonStyle()).frame(maxWidth: .infinity).font(.system(size: 13, weight: .medium)).padding(.horizontal, 10)
            .frame(height: 38).background(Color.tile.opacity(0.6), in: RoundedRectangle(cornerRadius: 11))
    }
}
