import SwiftUI

struct HookLibrary: View {
    @ObservedObject var hooks: Hooks
    @ObservedObject var editor: BoardEditor
    let choose: (Int?) -> Void
    let accent: Color
    private struct AppGroup: Identifiable {
        let app: Hook
        let actions: [Hook]
        var id: URL { app.url }

        init(_ url: URL) {
            let primary = Hook(url)
            app = primary
            actions = [primary] + HookAction.options(for: url).filter { $0 != primary.action }
                .map { Hook(url, action: $0) }
        }
    }

    @State private var apps: [AppGroup] = []
    @State private var expanded: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func addButton(_ hook: Hook, nested: Bool) -> some View {
        let added = editor.edit?.draft.slots.contains(hook) == true
        return Button { editor.addHook(hook) } label: {
            HStack {
                if !nested { Image(nsImage: hook.icon).resizable().frame(width: 32, height: 32) }
                Text(nested && hook.action == .open ? "打开" + hook.appName : hook.name)
                    .lineLimit(1).font(.system(size: nested ? 12 : 13))
                Spacer()
                Image(systemName: added ? "checkmark" : "plus.circle")
                    .foregroundStyle(added ? Color.secondary : accent)
            }
            .padding(.leading, nested ? 40 : 10).padding(.trailing, 10)
            .frame(height: nested ? 34 : 44).contentShape(Rectangle())
        }.actionHint("添加" + hook.name).modifier(HookDrag(hook: hook)).disabled(added)
    }

    private func group(_ item: AppGroup) -> some View {
        let open = expanded == item.id
        return VStack(spacing: 0) {
            if item.actions.count == 1 {
                addButton(item.app, nested: false)
            } else {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        expanded = open ? nil : item.id
                    }
                } label: {
                    HStack {
                        Image(nsImage: item.app.icon).resizable().frame(width: 32, height: 32)
                        Text(item.app.appName).lineLimit(1)
                        Spacer()
                        Text("\(item.actions.count) 个动作").font(.caption).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.bold())
                            .rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(accent)
                    }.padding(.horizontal, 10).frame(height: 44).contentShape(Rectangle())
                }.actionHint(open ? "收起动作" : "选择要挂上的动作")
                if open {
                    Divider().padding(.horizontal, 10)
                    ForEach(item.actions) { action in addButton(action, nested: true) }
                }
            }
        }.background(Color.tile.opacity(open ? 0.85 : 0.6), in: RoundedRectangle(cornerRadius: 11))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("挂件库").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button {
                    editor.libraryOpen = false
                    editor.preferred = nil
                } label: { Image(systemName: "xmark").frame(width: 24, height: 26) }.actionHint("收起挂件库")
            }
            Text("点按添加或拖到空位").font(.caption).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            ForEach([Hook.todo, Hook.clipboard]) { hook in
                                let attached = editor.edit?.draft.slots.contains(hook) == true
                                Button { editor.addHook(hook) } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: hook.isTodo ? "checklist" : "doc.on.clipboard")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white).frame(width: 24, height: 24)
                                            .background((hook.isTodo ? accent : Color.blue).gradient, in: RoundedRectangle(cornerRadius: 8))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(hook.name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.9)
                                            Text("4×2").font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: attached ? "checkmark" : "plus").font(.caption)
                                            .foregroundStyle(attached ? Color.secondary : accent)
                                    }.padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 32)
                                        .background(Color.tile.opacity(0.8), in: RoundedRectangle(cornerRadius: 11))
                                }.actionHint("添加" + hook.name).draggable(hook.id).disabled(attached || !hooks.allows(hook.id))
                            }
                        }
                        HStack(spacing: 4) {
                            HStack(spacing: 0) {
                                let main = Hook.screenshot(.screenshot)
                                let attached = editor.edit?.draft.slots.contains(main) == true
                                Button { editor.addHook(main) } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "viewfinder").font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(.white).frame(width: 24, height: 24)
                                            .background(accent.gradient, in: RoundedRectangle(cornerRadius: 8))
                                        Text("截图").font(.system(size: 12, weight: .medium)).fixedSize()
                                        Spacer(minLength: 0)
                                        Image(systemName: attached ? "checkmark" : "plus").font(.caption).foregroundStyle(accent)
                                    }.padding(.leading, 6).frame(height: 32).contentShape(Rectangle())
                                }.actionHint("添加" + main.name).draggable(main.id).disabled(attached || !hooks.enabled(.screenshot))
                                Menu {
                                    ForEach(ShotAction.allCases.dropFirst().filter { !$0.isOCR && !$0.isColor && $0 != .scanQR && $0 != .liveInk }, id: \.self) { action in
                                        let hook = Hook.screenshot(action)
                                        Button(action.title) { editor.addHook(hook) }.disabled(editor.edit?.draft.slots.contains(hook) == true)
                                    }
                                } label: { Image(systemName: "chevron.down.circle").frame(width: 19) }
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                    .actionHint("挂上其他截图动作").disabled(!hooks.enabled(.screenshot))
                            }.padding(.trailing, 3).frame(width: 108).background(Color.tile.opacity(0.8), in: RoundedRectangle(cornerRadius: 11))
                            let placed = editor.edit?.draft.slots.contains(.canvas) == true
                            Button { editor.addHook(.canvas) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white).frame(width: 24, height: 24)
                                        .background(Color.teal.gradient, in: RoundedRectangle(cornerRadius: 8))
                                    Text("画板").font(.system(size: 12, weight: .medium)).fixedSize()
                                    Spacer(minLength: 0)
                                    Image(systemName: placed ? "checkmark" : "plus").font(.caption).foregroundStyle(accent)
                                }.padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 32)
                                    .background(Color.tile.opacity(0.8), in: RoundedRectangle(cornerRadius: 11))
                            }.actionHint("添加" + Hook.canvas.name).draggable(Hook.canvas.id).disabled(placed || !hooks.enabled(.canvas))
                        }
                        ForEach([[Hook.translate, Hook.typeTranslation], [.screenshot(.ocr), .screenshot(.ocrReview)], [.screenshot(.pickColor), .screenshot(.pickSeries)], [.shelf, .awake], [.scratch, .qr], [.screenshot(.liveInk), .diff], [.json]], id: \.first?.id) { pair in
                            HStack(spacing: 4) {
                                ForEach(pair) { hook in
                                    let placed = editor.edit?.draft.slots.contains(hook) == true
                                    Button { editor.addHook(hook) } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: hook.toolSymbol!).font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(.white).frame(width: 24, height: 24)
                                                .background((hook == .awake ? Color.brown : hook == .shelf || hook == .scratch ? accent : hook.isTranslation ? Color.indigo : hook.shotAction?.isColor == true ? Color.pink : Color.blue).gradient, in: RoundedRectangle(cornerRadius: 8))
                                            Text(hook.name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                                            Spacer(minLength: 0)
                                            Image(systemName: placed ? "checkmark" : "plus").font(.caption).foregroundStyle(accent)
                                        }.padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 32)
                                            .background(Color.tile.opacity(0.8), in: RoundedRectangle(cornerRadius: 11))
                                    }.actionHint("添加" + hook.name).draggable(hook.id).disabled(placed || !hooks.allows(hook.id))
                                }
                            }
                        }
                        ForEach(apps) { item in group(item).id(item.id) }
                    }
                }
                .onChange(of: expanded) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Button { choose(editor.preferred) } label: {
                Label("选取应用、文件或文件夹…", systemImage: "folder.badge.plus")
                    .font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 38)
                    .background(Color.tile.opacity(0.75), in: RoundedRectangle(cornerRadius: 11))
            }
        }
        .padding(16).frame(width: 240)
        .background(Color.tile.opacity(0.36))
        .onAppear {
            apps = ["Notes", "Stickies", "finder", "Terminal", "iCal", "TextEdit", "Preview", "Music", "Safari", "calculator"]
                .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple." + $0) }
                .map { url in
                    let safari = URL(fileURLWithPath: "/Applications/Safari.app")
                    if url.lastPathComponent == "Safari.app",
                       url.resolvingSymlinksInPath() == safari.resolvingSymlinksInPath() {
                        let existing = editor.edit?.draft.slots.compactMap { $0?.url }.first {
                            $0.lastPathComponent == "Safari.app" && $0.resolvingSymlinksInPath() == safari.resolvingSymlinksInPath()
                        }
                        return AppGroup(existing ?? safari)
                    }
                    return AppGroup(url)
                }
        }
    }
}

private struct HookDrag: ViewModifier {
    let hook: Hook
    func body(content: Content) -> some View {
        if hook.action == .terminalFolder { content }
        else if hook.id == hook.url.path { content.draggable(hook.url) }
        else { content.draggable(hook.id) }
    }
}
