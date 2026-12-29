import AppKit
import PeggyCore
import Translation

@MainActor
func checkTranslation(_ hooks: Hooks) async {
    func check(_ ok: Bool, _ name: String) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { exit(1) }
    }
    func snapshot(_ panel: NSWindow, _ name: String) async {
        try? await Task.sleep(for: .milliseconds(250))
        guard let view = panel.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
    check(Hook.restore("translation") == .translate && Hook.restore("inputTranslation") == .typeTranslation, "restore translation actions")
    check(ShortcutBindings.presets["translation"] == Shortcut(17), "translation default")
    let translator = hooks.translator
    translator.defaults.removeObject(forKey: "translation.mode")
    defer { translator.defaults.removeObject(forKey: "translation.mode") }
    for mode in [true, false] { translator.defaults.removeObject(forKey: ReadPanel.sizeKey(mode)) }
    let center = NSScreen.screens[0].visibleFrame
    let point = CGPoint(x: center.midX, y: center.midY)
    check(!translator.showIcon && !translator.service.valid, "icon and external requests opt in")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let isolated = ClipStore(translator.defaults, board: board)
    board.setString("original", forType: .string)
    let copied = await SelectionCopy.capture(store: isolated, source: "com.stablyai.orca") {
        board.clearContents()
        board.setString("selected", forType: .string)
    }
    check(copied == "selected" && board.string(forType: .string) == "original", "temporary copy restores original")
    let stale = await SelectionCopy.capture(store: isolated, source: "com.stablyai.orca") {}
    check(stale == nil, "never reuse stale clipboard")
    board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
    var sent = false
    _ = await SelectionCopy.capture(store: isolated, source: "com.stablyai.orca") { sent = true }
    check(!sent, "leave confidential clipboard untouched")
    translator.present(TextSelection(text: "selected", confirm: true), at: point)
    check(translator.last?.model.editing == true && translator.last?.model.input == "selected" && translator.last?.model.query == nil, "fallback prefills without sending")
    translator.last?.close()
    hooks.launch(.typeTranslation)
    guard let entry = translator.last else { exit(2) }
    check(entry.model.editing && entry.model.input.isEmpty && entry.model.query == nil, "input starts empty")
    await snapshot(entry, "translation-input")
    // Leave room for the full title drag regardless of the user's pointer position.
    entry.setFrameOrigin(CGPoint(x: center.midX - entry.frame.width / 2 + 110,
                                 y: center.midY - entry.frame.height / 2 - 85))
    let original = entry.frame
    let start = CGPoint(x: 28, y: original.height - 29)
    guard let view = entry.contentView,
          let handle = view.hitTest(start) as? TranslationDragArea.Handle else {
        check(false, "translation title accepts mouse input")
        return
    }
    func event(_ type: NSEvent.EventType, at p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0,
                           windowNumber: entry.windowNumber, context: nil, eventNumber: 1,
                           clickCount: 1, pressure: 1)!
    }
    handle.mouseDown(with: event(.leftMouseDown, at: start))
    handle.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: start.x - 220, y: start.y + 170)))
    handle.mouseUp(with: event(.leftMouseUp, at: start))
    check(entry.frame.minX == original.minX - 220 && entry.frame.maxY == original.maxY + 170, "title drag moves window")
    let dragged = entry.frame
    entry.model.expanded = true
    entry.fit(305)
    check(entry.frame.minX == dragged.minX && entry.frame.maxY == dragged.maxY, "drag anchor preserved when expanded")
    entry.model.expanded = false
    entry.fit(110)
    check(entry.frame.minX == dragged.minX && entry.frame.maxY == dragged.maxY, "drag anchor preserved when collapsed")
    entry.model.input = "   "
    entry.model.submit()
    check(entry.model.query == nil, "skip whitespace")
    entry.model.input = "这是一个接口超时的错误。"
    entry.model.submit()
    check(entry.model.engine == nil && translator.mode == .ask, "no implicit transmission on first use")
    await snapshot(entry, "translation-choice")
    translator.mode = .youdao
    entry.model.submit()
    check(entry.model.engine == .dictionary, "Chinese sentence uses Youdao")
    guard let previous = entry.model.query else { exit(2) }
    check(previous.target == .english, "Chinese to English")
    entry.model.input = "Connection timed out."
    entry.model.submit()
    guard let query = entry.model.query else { exit(2) }
    check(query.target == .chinese, "English to Chinese")
    entry.model.accept(previous.id, output: "late", error: nil)
    check(entry.model.result == nil, "ignore obsolete replies")
    entry.model.accept(query.id, output: "连接超时。", error: nil)
    await snapshot(entry, "translation-mini")
    check(entry.frame.minX == dragged.minX && entry.frame.maxY == dragged.maxY, "drag anchor preserved after answer")
    for code in [1113, 1302, 1305, 1311, 1315] {
        let data = try! JSONSerialization.data(withJSONObject: ["error": ["code": String(code), "message": "private fixture"]])
        let failure = TranslationHTTP.failure(host: "open.bigmodel.cn", status: 429, data: data)
        check(failure.localizedDescription.contains(String(code)) && !failure.localizedDescription.contains("fixture"),
              "GLM error code without payload " + String(code))
    }
    let quota = ChatTranslation.Failure.glm(429, 1113).localizedDescription
    check(quota.contains("密钥类型") && !quota.contains("欠费"), "GLM 1113 does not assert account arrears")
    for _ in 0..<10 { entry.model.expanded.toggle() }
    check(entry.model.query?.id == query.id && entry.model.result == "连接超时。", "mode toggles preserve request")
    let sample = ReadingQuery("deploy", target: .auto)
    check(ReadingEngine.recommended(sample) == .dictionary && ReadingEngine.recommended(query) == .dictionary, "Youdao supports words and sentences")
    check(ReadingEngine.recommended(ReadingQuery("deploy", target: .french)) == .deepL, "skip bilingual dictionary for French")
    let post = try! ReadingEngine.deepL.request(query, key: "fixture:fx")
    let payload = try! JSONSerialization.jsonObject(with: post.httpBody!) as! [String: Any]
    check(post.url?.host == "api-free.deepl.com" && payload["text"] as? [String] == [query.text] &&
          payload["target_lang"] as? String == "ZH-HANS" && post.value(forHTTPHeaderField: "Authorization") == "DeepL-Auth-Key fixture:fx", "DeepL Free auth and JSON")
    check((try? ReadingEngine.deepL.request(query, key: "fixture"))?.url?.host == "api.deepl.com" &&
          (try? ReadingEngine.deepL.request(query)) == nil, "DeepL API requires an explicit credential")
    check(DeepLPage.readyForReuse([""]) && DeepLPage.readyForReuse(["", ""]), "DeepL accepts cleared editors with or without output")
    check(!DeepLPage.readyForReuse(nil) && !DeepLPage.readyForReuse([]) &&
          !DeepLPage.readyForReuse(["old", ""]) && !DeepLPage.readyForReuse(["", "旧译文"]),
          "DeepL rejects missing input or stale content")
    let page = DeepLPage.url(ReadingQuery("C++ & Swift / #?", target: .chinese))
    check(page?.host == "www.deepl.com" && page?.fragment?.removingPercentEncoding == "en/zh/C++ & Swift / #?",
          "DeepL web query is an encoded fragment")
    let sentence = Data(#"{"fanyi":{"type":"en2zh-CHS","tran":"连接超时。"}}"#.utf8)
    check((try? ReadingEngine.dictionary.parse(sentence)) == "连接超时。" &&
          (try? ReadingEngine.dictionary.parse(sentence, target: .english)) == nil, "Youdao sentences respect direction")
    let chinese = Data(##"{"ce":{"word":{"trs":[{"#text":"timeout"}]}}}"##.utf8)
    check((try? ReadingEngine.dictionary.parse(chinese, target: .english)) == "timeout", "Youdao Chinese word")
    for base in ["example.org", "https://example.org/v1/", "https://example.org/v1/chat/completions"] {
        check(ChatTranslation.endpoint(base) == "https://example.org/v1/chat/completions", "normalize provider address")
    }
    let dict = Data(#"{"ec":{"word":{"usphone":"a","trs":[{"pos":"v.","tran":"部署"}]}}}"#.utf8)
    check((try? ReadingEngine.dictionary.parse(dict)) == "美 /a/\nv. 部署", "dictionary pronunciation and sense")
    let translated = Data(#"{"translations":[{"text":"你好世界"}]}"#.utf8)
    check((try? ReadingEngine.deepL.parse(translated)) == "你好世界" && (try? ReadingEngine.deepL.parse(Data())) == nil, "parse DeepL and reject invalid response")
    entry.model.pinned = true
    translator.present(TextSelection(text: "Failed to connect to the upstream server. Check your network settings."), at: point)
    guard let second = translator.last, let next = second.model.query else { exit(2) }
    check(second !== entry && entry.isVisible && entry.model.result == "连接超时。", "pinned result survives next query")
    second.model.submit(using: .apple)
    second.model.accept(next.id, output: "obsolete", error: nil)
    check(second.model.engine == .apple && second.model.result == nil && translator.mode == .youdao, "manual switch invalidates old result and preserves default")
    second.model.accept(second.model.query!.id, output: "连接上游服务器失败。请检查网络设置。", error: nil)
    second.model.submit(using: .deepL)
    second.model.expanded = true
    second.model.accept(second.model.query!.id, output: "无法连接到上游服务器。请检查网络设置。", error: nil)
    let demo = ChatTranslation(address: "https://example.invalid/v1/chat/completions", model: "示例模型")
    second.model.service = demo
    second.model.submit(using: .ai)
    second.model.accept(second.model.query!.id, output: "连接上游服务器失败，请检查网络配置。", error: nil)
    await snapshot(second, "translation-full")
    second.model.submit(using: .apple)
    check(second.model.answers.count == 3 && second.model.result != nil, "reuse both results for same query")
    translator.mode = .ai
    second.model.submit()
    check(second.model.engine == .ai && !second.model.requesting, "AI default needs no secondary click")
    translator.mode = .youdao
    translator.defaults.set(true, forKey: "translation.compareAI")
    second.model.submit()
    translator.defaults.removeObject(forKey: "translation.compareAI")
    check(second.model.engine == .dictionary && second.model.requesting && second.model.expanded, "automatic AI comparison")
    second.model.input = "deploy"
    second.model.submit()
    check(second.model.answers.isEmpty && second.model.engine == .dictionary, "discard comparisons on new text")
    second.model.accept(second.model.query!.id, output: "美 /dɪˈplɔɪ/\nv. 部署，调度；利用", error: nil)
    second.model.expanded = false
    await snapshot(second, "translation-word")
    check(second.styleMask.contains(.resizable) && second.minSize.width >= 360, "native resizable translation panel")
    let custom = CGSize(width: 548, height: 356)
    second.setFrame(CGRect(origin: CGPoint(x: point.x - 274, y: point.y - 178), size: custom), display: true)
    NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: second)
    let manual = second.frame
    func sendCorner(_ type: NSEvent.EventType, _ screenPoint: CGPoint) {
        let event = NSEvent.mouseEvent(with: type, location: second.convertPoint(fromScreen: screenPoint),
            modifierFlags: [], timestamp: 0, windowNumber: second.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!
        second.sendEvent(event)
    }
    for x in [-1.0, 1.0] {
        for y in [-1.0, 1.0] {
            let corner = CGPoint(x: x < 0 ? manual.minX : manual.maxX, y: y < 0 ? manual.minY : manual.maxY)
            for (dx, dy) in [(10.0, 10.0), (17, 17), (26, 9), (9, 26)] {
                let down = CGPoint(x: corner.x - x * dx, y: corner.y - y * dy)
                sendCorner(.leftMouseDown, down)
                sendCorner(.leftMouseDragged, CGPoint(x: down.x + x * 40, y: down.y + y * 30))
                second.fit(550)
                let end = CGPoint(x: down.x + x * 64, y: down.y + y * 48)
                sendCorner(.leftMouseDragged, end)
                sendCorner(.leftMouseUp, end)
                let expected = CGRect(x: manual.minX - (x < 0 ? 64 : 0), y: manual.minY - (y < 0 ? 48 : 0),
                                      width: custom.width + 64, height: custom.height + 48)
                check(second.frame == expected, "corner resize fixed opposite point \(x),\(y) inset \(dx),\(dy)")
                sendCorner(.leftMouseDown, end)
                sendCorner(.leftMouseDragged, down)
                sendCorner(.leftMouseUp, down)
                guard second.frame == manual else { check(false, "corner shrink"); return }
            }
        }
    }
    second.fit(700)
    check(second.frame == manual && second.frame.size == custom, "manual size survives content updates")
    second.model.expanded = true
    check(second.frame.width == 474, "expanded size independent of compact size")
    second.model.expanded = false
    check(second.frame.size == custom, "restore compact size")
    await snapshot(second, "translation-resized")
    translator.present(TextSelection(hint: "未读到选中文字，请输入或粘贴。"), at: point)
    check(!second.isVisible && second.model.query == nil && translator.last?.model.input == "", "empty selection replaces unpinned result without clipboard")
    check(translator.last?.frame.size == custom, "restore size on new input panel")
    translator.last?.resetSize()
    check(translator.last?.frame.size == CGSize(width: 382, height: 252), "restore automatic input size")
    translator.last?.close()
    entry.close()
    check(translator.last == nil, "release translation panels")
    let malformed = ChatTranslation(address: "https://open.bigmodel.cn/api/coding/paas/v4/chat/completion/chat/completions", model: "glm-5.3-flash")
    check(malformed.resolvedAddress == "https://open.bigmodel.cn/api/coding/paas/v4/chat/completions" &&
          malformed.codingPlan && (try? malformed.request(query, key: "fixture", explain: false)) == nil,
          "correct duplicate path and identify coding plan")
    check(ChatTranslation.endpoint("open.bigmodel.cn") == ChatTranslation.standardGLM + "/chat/completions", "standard GLM domain")
    translator.defaults.set(malformed.address, forKey: "translation.url")
    translator.defaults.set(malformed.model, forKey: "translation.model")
    translator.settings()
    translator.defaults.removeObject(forKey: "translation.url")
    translator.defaults.removeObject(forKey: "translation.model")
    if let preferences = translator.preferences { await snapshot(preferences, "translation-settings") }
    if let window = translator.preferences {
        check(window.styleMask.contains(.resizable), "translation settings is resizable")
        window.setContentSize(CGSize(width: 560, height: 430))
        check(window.contentView?.frame.size == CGSize(width: 560, height: 430), "translation settings follows window")
        let editor = PasteProbe()
        window.contentView?.addSubview(editor)
        window.makeFirstResponder(editor)
        let paste = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "v",
            charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9)!
        check(window.performKeyEquivalent(with: paste) && editor.string == "fixture", "command V reaches field editor")
        editor.removeFromSuperview()
    }
    translator.closeSettings()
    check(translator.preferences == nil, "release translation settings")
    let frame = Translator.position(size: CGSize(width: 382, height: 252), at: center.origin, rect: nil)
    check(center.contains(frame), "card stays on screen")
    check(!ChatTranslation(address: "http://example.invalid", model: "demo").valid, "reject insecure remote provider")
    let req = try! demo.request(query, key: "fixture", explain: false)
    let body = try! JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    check(messages.count == 2 && messages[1]["content"] == query.text && !String(decoding: req.httpBody!, as: UTF8.self).contains("fixture"), "only query text and instruction in messages")
    let data = Data(#"{"choices":[{"message":{"content":"连接超时。"}}]}"#.utf8)
    check((try? demo.parse(data)) == "连接超时。" && (try? demo.parse(Data())) == nil, "parse compatible response and reject invalid data")
    if #available(macOS 15, *) {
        let state = await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "zh-Hans"))
        print("English to Chinese language pair", state)
        #if compiler(>=6.2)
        if #available(macOS 26, *), state == .installed {
            let session = TranslationSession(installedSource: Locale.Language(identifier: "en"), target: Locale.Language(identifier: "zh-Hans"))
            let translated = try? await session.translate("Good morning")
            check(translated?.targetText.isEmpty == false, "installed Apple translation")
        }
        #endif
    }
}


private final class PasteProbe: NSTextView {
    override func paste(_ sender: Any?) { string = "fixture" }
}
