import SwiftUI
import PeggyCore

enum BoardMode: String, CaseIterable {
    case board, quick, persistent

    var title: String {
        switch self {
        case .board: "触边展开整板"
        case .quick: "触边显示快捷栏"
        case .persistent: "常驻快捷栏"
        }
    }
}

struct QuickBar: View {
    @ObservedObject var hooks: Hooks
    let vertical: Bool
    let hoverWidget: (Bool, Hook) -> Void
    let openClipboard: () -> Void
    let todoOpen: () -> Void
    let expand: () -> Void
    let settings: () -> Void
    private let ink = Color.peggyInk
    private var orange: Color { .peggyAccent }

    static func size(count: Int, vertical: Bool, visible: CGSize) -> CGSize {
        let limit = (vertical ? visible.height : visible.width) - 20
        let length = min(limit, 96 + CGFloat(count) * 44)
        return vertical ? CGSize(width: 56, height: length) : CGSize(width: length, height: 56)
    }

    private func item(_ hook: Hook) -> some View {
        Button { if hook.isClipboard { openClipboard() } else if hook.isTodo { todoOpen() } else { hooks.launch(hook) } } label: {
            Group {
                if hook == .awake { AwakeTile(awake: hooks.awake, size: nil) }
                else if let symbol = hook.toolSymbol {
                    PegGlyph(symbol: symbol, tint: hook.toolTint, side: 30)
                } else if hook.isTodo {
                    TodoBadge(store: hooks.todos)
                } else if hook.isClipboard {
                    PegGlyph(symbol: "doc.on.clipboard", tint: hook.toolTint, side: 30)
                } else {
                    Image(nsImage: hook.icon).resizable().frame(width: 34, height: 34)
                        .overlay(alignment: .bottomTrailing) {
                            if hook.action != .open {
                                Image(systemName: hook.action == .terminalFolder ? "folder.fill" :
                                        hook.action == .privateSafariWindow ? "lock.fill" : "plus")
                                    .font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 14, height: 14).background(orange, in: Circle())
                            }
                        }
                }
            }
                .frame(width: 40, height: 40)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .modifier(HookDrop(hook: hook, hooks: hooks))
        .onHover { inside in
            if hook.isWidget && hook != .shelf { hoverWidget(inside, hook) }
        }
        .accessibilityLabel(hook.name)
        .actionHint((hook.folder?.path ?? hook.name) + (hooks.shortcutTitles[hook.id].map { " · " + $0 } ?? ""))
        .contextMenu {
            if hook == .awake { AwakeMenu(awake: hooks.awake) }
            Button("从快捷栏移除") { hooks.setQuick(hook, enabled: false) }
            Button("展开洞洞板", action: expand)
        }
    }

    var body: some View {
        let stack = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let items = hooks.quickItems
        stack {
            Button(action: expand) {
                PeggyMark().frame(width: vertical ? 44 : 42, height: vertical ? 42 : 44).contentShape(Rectangle())
            }.actionHint("展开洞洞板").accessibilityLabel("展开洞洞板")
            if !items.isEmpty {
                ViewThatFits(in: vertical ? .vertical : .horizontal) {
                    stack { ForEach(items) { item($0) } }
                    ScrollView(vertical ? .vertical : .horizontal) {
                        stack { ForEach(items) { item($0) } }
                    }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                }
            }
            Button(action: settings) {
                Image(systemName: "gearshape").font(.system(size: 16, weight: .medium))
                    .frame(width: vertical ? 44 : 42, height: vertical ? 42 : 44).contentShape(Rectangle())
            }.actionHint("快捷栏设置").accessibilityLabel("快捷栏设置")
        }
        .buttonStyle(PeggyButtonStyle(kind: .shortcut)).foregroundStyle(ink).padding(6)
        .background { BoardFinish() }.tint(Color.peggyAccent)
        .overlay(RoundedRectangle(cornerRadius: BoardView.cornerRadius, style: .circular).strokeBorder(Color.rim.opacity(0.75)))
        .clipShape(RoundedRectangle(cornerRadius: BoardView.cornerRadius, style: .circular))
    }
}

private struct TodoBadge: View {
    @ObservedObject var store: TodoStore
    var body: some View {
        let count = store.items.lazy.filter { !$0.completed }.count
        PegGlyph(symbol: "checklist", tint: Peg.todo.tint, side: 30)
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    Text(count > 99 ? "99+" : String(count))
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 4).frame(minWidth: 14, minHeight: 14)
                        .background(Color.red, in: Capsule()).offset(x: 5, y: -4)
                }
            }
    }
}
