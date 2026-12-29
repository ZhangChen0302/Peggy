import SwiftUI
import Translation

struct TranslationDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            guard let panel = window as? ReadPanel else { return }
            if event.clickCount == 2 { panel.resetSize() }
            else { panel.beginDrag(at: event.locationInWindow) }
        }
        override func mouseDragged(with event: NSEvent) { (window as? ReadPanel)?.moveDrag(to: event.locationInWindow) }
        override func mouseUp(with event: NSEvent) { (window as? ReadPanel)?.endDrag() }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

struct ReadCard: View {
    @ObservedObject var model: ReadModel
    @FocusState private var focused: Bool
    @State private var legacy = false
    @State private var copied = ""

    private func action(_ symbol: String, _ label: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).actionHint(label).accessibilityLabel(label)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "character.bubble.fill").foregroundStyle(.white).font(.system(size: 15, weight: .medium))
                        .frame(width: 28, height: 28).background(Color.peggyFill.gradient, in: RoundedRectangle(cornerRadius: 9))
                    Text(model.query.map { Locale(identifier: "zh-Hans").localizedString(forLanguageCode: $0.source) ?? "自动检测" } ?? "输入翻译")
                        .font(.headline).lineLimit(1).fixedSize()
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                }.overlay(TranslationDragArea())
                Menu {
                    ForEach(ReadingLanguage.allCases, id: \.self) { item in
                        Button((model.target == item ? "✓  " : "") + item.rawValue) {
                            model.target = item
                            if !model.editing { model.submit() }
                        }
                    }
                } label: {
                    Text(model.query?.target.rawValue ?? (model.target == .auto ? "自动互译" : model.target.rawValue))
                }.fixedSize().menuStyle(.borderlessButton).actionHint("选择目标语言")
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .overlay(TranslationDragArea()).help("拖动翻译窗口，双击恢复自动大小")
                action(model.pinned ? "pin.fill" : "pin", "固定此结果") { model.pinned.toggle() }
                action("gearshape", "翻译设置") { model.owner?.settings() }
                action("xmark", "关闭") { model.panel?.close() }
            }
            if model.editing {
                TextField("输入或粘贴需要翻译的内容", text: $model.input, axis: .vertical)
                    .lineLimit(3...50).textFieldStyle(.plain).font(.system(size: 15)).focused($focused)
                    .onSubmit { model.submit() }
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.shift) || (model.panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return .ignored }
                        model.submit()
                        return .handled
                    }
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .padding(10).background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .onAppear { DispatchQueue.main.async { focused = true } }
                if let hint = model.hint { Text(hint).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                HStack {
                    if !AXIsProcessTrusted() {
                        Button("辅助功能权限…") { AccessibilityAccess.show() }
                    } else { Text(model.owner?.mode.rawValue ?? "选择服务").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("翻译  ↵") { model.submit() }.actionHint("翻译当前输入 · 回车").buttonStyle(.borderedProminent)
                }
            } else if let query = model.query {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top) {
                            Text(query.text).font(.system(size: 15)).foregroundStyle(.secondary).textSelection(.enabled)
                                .lineLimit(model.expanded ? nil : 2).frame(maxWidth: .infinity, alignment: .leading)
                            action("square.and.pencil", "编辑原文") { model.stop(); model.editing = true; model.panel?.resize() }
                        }
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Menu {
                                    if ReadingEngine.recommended(query) == .dictionary { engineButton(.dictionary) }
                                    engineButton(.deepL)
                                    engineButton(.apple)
                                    if model.service.valid {
                                        engineButton(.ai)
                                        Divider()
                                        engineButton(.explain)
                                    }
                                } label: {
                                    Text(model.engine.map(title) ?? "选择翻译服务").lineLimit(1)
                                }.fixedSize().menuStyle(.borderlessButton).actionHint("切换翻译服务")
                                Spacer()
                                if let result = model.result { copyButton(result, label: "local") }
                            }
                            if model.engine == nil {
                                let suggested = ReadingEngine.recommended(query)
                                Text("在线翻译会将原文发送给所选服务。")
                                    .font(.callout).foregroundStyle(.secondary)
                                Button("使用\(suggested.rawValue)并设为默认") {
                                    model.owner?.mode = suggested == .dictionary ? .youdao : .deepL
                                    model.submit(using: suggested)
                                }.buttonStyle(.borderedProminent)
                            } else if let result = model.result {
                                Text(result).font(.system(size: 17, weight: .medium)).lineSpacing(4).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if let failure = model.failure {
                                Text(failure).foregroundStyle(.secondary)
                                HStack {
                                    Button("重试") { model.submit(using: model.engine) }
                                    if model.engine == .ai || model.engine == .explain {
                                        Button("检查配置…") { model.owner?.settings() }
                                    }
                                    if model.engine == .deepL {
                                        Button("用网页版打开 ↗") {
                                            if let url = DeepLPage.url(query) { NSWorkspace.shared.open(url) }
                                        }
                                    }
                                }
                            } else if model.testing || model.engine != .apple {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    if model.engine == .deepL && model.owner?.hasDeepL == false {
                                        Text("正在通过 DeepL 网页翻译…").foregroundStyle(.secondary)
                                        if ReadingEngine.recommended(query) == .dictionary {
                                            Button("改用有道") { model.submit(using: .dictionary) }
                                        }
                                    }
                                }
                            } else if #available(macOS 15, *) {
                                NativeTranslation(model: model, query: query).id(query.id)
                            } else if #available(macOS 14.4, *) {
                                Button("打开系统翻译") { legacy = true }
                                    .translationPresentation(isPresented: $legacy, text: query.text)
                                    .onAppear { legacy = true }
                            } else {
                                Text("此系统版本可在展开对照后按需使用已配置的服务。")
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(.background, in: RoundedRectangle(cornerRadius: 12))
                        if model.expanded {
                            ForEach([ReadingEngine.dictionary, .deepL, .apple, .ai, .explain], id: \.self) { engine in
                                if engine != model.engine, let answer = model.answers[engine] {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(title(engine)).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                                            Spacer()
                                            copyButton(answer, label: engine.rawValue)
                                        }
                                        Text(answer).textSelection(.enabled)
                                    }.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                            if model.requesting || model.onlineError != nil {
                                HStack {
                                    if model.requesting { ProgressView().controlSize(.small) }
                                    Text(model.onlineError ?? "正在翻译 · " + model.service.model)
                                        .foregroundStyle(.secondary)
                                    if model.onlineError != nil { Button("检查配置…") { model.owner?.settings() } }
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.background, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }.padding(.trailing, 3)
                        .background(GeometryReader { proxy in
                            Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in
                                DispatchQueue.main.async {
                                    if model.query?.id == query.id { model.panel?.fit(height) }
                                }
                            }
                        })
                }.id(query.id)
                HStack {
                    Text("\(query.text.count) 字符").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.expanded ? "收起" : "展开") { model.expanded.toggle() }.actionHint(model.expanded ? "切换到精简窗口" : "显示完整翻译窗口")
                        .buttonStyle(.plain).foregroundStyle(Color.peggyAccent)
                }
            }
        }.padding(15).frame(minWidth: ReadPanel.minimum.width, maxWidth: .infinity, minHeight: ReadPanel.minimum.height, maxHeight: .infinity, alignment: .topLeading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).stroke(.secondary.opacity(0.2), lineWidth: 1))
            .tint(Color.peggyAccent)
    }

    private func title(_ engine: ReadingEngine) -> String {
        engine == .ai ? String(model.service.model.prefix(25)) : engine.rawValue
    }

    private func engineButton(_ engine: ReadingEngine) -> some View {
        Button((engine == model.engine ? "✓  " : "") + title(engine)) {
            if engine != model.engine || model.failure != nil { model.submit(using: engine) }
        }
    }

    private func copyButton(_ text: String, label: String) -> some View {
        action(copied == label ? "checkmark" : "doc.on.doc", "复制结果") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = label
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { copied = "" }
        }
    }

}

@available(macOS 15, *)
private struct NativeTranslation: View {
    @ObservedObject var model: ReadModel
    let query: ReadingQuery
    @State private var needsLanguage = false
    @State private var config: TranslationSession.Configuration?
    private var source: Locale.Language { .init(identifier: query.source) }
    private var target: Locale.Language { .init(identifier: query.target.identifier) }
    var body: some View {
        VStack(alignment: .leading) {
            if needsLanguage {
                Text("首次使用这组语言，需要安装系统语言包。").font(.callout).foregroundStyle(.secondary)
                Button("下载语言包并翻译…") {
                    needsLanguage = false
                    config = .init(source: source, target: target)
                }
            } else { HStack { ProgressView().controlSize(.small); Text("正在翻译…") } }
        }.task {
            let status = await LanguageAvailability().status(from: source, to: target)
            guard !Task.isCancelled else { return }
            switch status {
            case .installed: config = .init(source: source, target: target)
            case .supported: needsLanguage = true
            default: model.accept(query.id, output: nil, error: "系统暂不支持这组语言，请切换目标语言或展开对照。")
            }
        }.translationTask(config) { session in
            do {
                let result = try await session.translate(query.text)
                await MainActor.run { model.accept(query.id, output: result.targetText, error: nil) }
            } catch {
                await MainActor.run { model.accept(query.id, output: nil, error: "系统翻译未完成，请检查语言包后重试。") }
            }
        }
    }
}
