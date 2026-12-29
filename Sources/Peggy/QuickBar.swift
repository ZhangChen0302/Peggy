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
    @State private var hovered: String?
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
                    Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 30, height: 30)
                        .background((hook.isTranslation ? Color.indigo : hook == .canvas ? Color.teal : Color.peggyFill).gradient, in: RoundedRectangle(cornerRadius: 8))
                } else if hook.isTodo {
                    TodoBadge(store: hooks.todos)
                } else if hook.isClipboard {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 30, height: 30)
                        .background(Color.blue.gradient, in: RoundedRectangle(cornerRadius: 8))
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
                .background(Color.tile.opacity(hovered == hook.id ? 0.93 : 0.45), in: RoundedRectangle(cornerRadius: 12))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .modifier(HookDrop(hook: hook, hooks: hooks))
        .onHover { inside in
            hovered = inside ? hook.id : nil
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
                VStack(spacing: 4) {
                    ForEach(0..<2) { row in
                        HStack(spacing: 4) {
                            ForEach(0..<3) { column in
                                Circle().fill(row == 0 && column == 2 ? orange : ink).frame(width: 5, height: 5)
                            }
                        }
                    }
                }.frame(width: 44, height: 42).contentShape(Rectangle())
            }.actionHint("展开洞洞板").accessibilityLabel("展开洞洞板")
            if !items.isEmpty {
                ScrollView(vertical ? .vertical : .horizontal) {
                    stack { ForEach(items) { item($0) } }
                }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            }
            Button(action: settings) {
                Image(systemName: "gearshape").font(.system(size: 16, weight: .medium))
                    .frame(width: 44, height: 42).contentShape(Rectangle())
            }.actionHint("快捷栏设置").accessibilityLabel("快捷栏设置")
        }
        .buttonStyle(.plain).foregroundStyle(ink).padding(6)
        .background { BoardFinish() }.tint(Color.peggyAccent)
        .overlay(RoundedRectangle(cornerRadius: BoardView.cornerRadius, style: .circular).strokeBorder(Color.rim.opacity(0.75)))
        .clipShape(RoundedRectangle(cornerRadius: BoardView.cornerRadius, style: .circular))
    }
}

private struct TodoBadge: View {
    @ObservedObject var store: TodoStore
    var body: some View {
        let count = store.items.lazy.filter { !$0.completed }.count
        Image(systemName: "checklist")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(Color.peggyFill.gradient, in: RoundedRectangle(cornerRadius: 8))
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
