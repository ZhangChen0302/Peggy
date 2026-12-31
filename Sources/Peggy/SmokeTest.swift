import AppKit
import Carbon.HIToolbox
import PeggyCore

// Local opt-in integration check. Never posts input events or captures the desktop.
@MainActor
func smokeTest(_ drawers: [Drawer], hooks: Hooks, settings: BoardSettings) async {
    func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    func check(_ success: Bool, _ label: String) {
        print(success ? "PASS" : "FAIL", label)
        if !success { exit(1) }
    }
    func sample(_ name: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            print(name, "footprint MB", Double(info.phys_footprint) / 1e6)
            if name == "MEM idle 60" { print("MEM process peak MB", Double(info.ledger_phys_footprint_peak) / 1e6) }
        }
    }
    if CommandLine.arguments.contains("--node-only") {
        await checkNodeEditor(hooks, check)
        exit(0)
    }
    if CommandLine.arguments.contains("--hints-only") {
        await checkHints(check)
        exit(0)
    }
    if CommandLine.arguments.contains("--fold-only") {
        await checkJSONFolds(hooks, check)
        exit(0)
    }
    if CommandLine.arguments.contains("--editors-only") {
        func capture(_ window: NSWindow?, _ name: String) async {
            guard let window, let view = window.contentView else { exit(2) }
            window.setContentSize(window.contentMinSize)
            await wait(450)
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/editor-\(name).png"))
            check(window.isVisible && view.bounds.width >= window.contentMinSize.width, name + " minimum window")
        }
        Appearance.shared.look = Look(mode: .dark)
        hooks.recovery.start()
        hooks.json.open()
        let page = hooks.json.current
        let raw = "{\n  \"说明\": \"" + String(repeating: "验证长行换行", count: 15) + "\",\n  \"ok\": true\n}\n"
        page.replace(raw)
        await capture(hooks.json.panel, "json")
        check(page.source == raw && page.tree != nil, "wrapped lines and trailing newline keep raw source")
        let find = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: hooks.json.panel!.windowNumber, context: nil,
            characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3)!
        check(hooks.json.panel!.performKeyEquivalent(with: find), "open JSON search via command F")
        await wait(200)
        check((hooks.json.panel?.firstResponder as? NSTextView)?.isFieldEditor == true, "focus search input")
        page.treeMode = true
        page.render()
        page.leaveMap()
        check(page.treeMode && page.source == raw, "return from map preserves tree and source")
        hooks.json.panel?.close()
        hooks.diff.open()
        await capture(hooks.diff.panel, "diff")
        hooks.diff.panel?.close()
        hooks.scratch.create(text: "待核对的部署步骤")
        hooks.scratch.open()
        await wait(800)
        await capture(hooks.scratch.panel, "scratch")
        check(!hooks.recovery.saving && hooks.recovery.error.isEmpty, "autosave completed")
        hooks.scratch.sidebar = false
        await capture(hooks.scratch.panel, "focus")
        hooks.recovery.finish()
        Appearance.shared.look = Look()
        exit(0)
    }
    if CommandLine.arguments.contains("--recovery-only") {
        do { try await checkRecovery(check) }
        catch { print("FAIL", error); exit(1) }
        exit(0)
    }
    guard let first = drawers.first else { exit(2) }
    if ProcessInfo.processInfo.arguments.contains("--render-only") {
        await checkRendering(first, hooks: hooks)
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--json-only") {
        let raw = #"{"name":"Peggy","version":"0.1.0","active":true,"tools":["截图","画板","JSON"],"settings":{"theme":"orange","timeout":3000},"error":null}"#
        let tool = hooks.json
        check(Peg.owner("json") == .json && Hook.restore("json") == .json, "JSON entry")
        hooks.launch(.json)
        await wait(250)
        guard let panel = tool.panel, let view = panel.contentView else { exit(2) }
        check(panel.isVisible && panel.toolAccessory != nil && tool.current.editor.window === panel, "JSON editor and window")
        hooks.scratch.create(text: raw)
        hooks.scratch.sendToJSON()
        await wait(500)
        let page = tool.current
        check(page.source.contains("\n  \"name\"") && page.tree != nil, "draft to formatted result")
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
        view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/json-tool.png"))
        let board = NSPasteboard.withUniqueName()
        page.copy(page.source, to: board)
        check(board.string(forType: .string) == page.source, "copy result")
        for dark in [true,false] {
            page.dark = dark
            page.render()
            await wait(300)
            guard let image = page.map?.layout.image(), let data = image.shotPNG else { exit(4) }
            try! data.write(to: URL(fileURLWithPath: ".build/json-card-\(dark).png"))
            check(image.width >= 1000 && image.height > 400, "render JSON mind map")
            page.copyImage(to: board)
            check(board.data(forType: .png) == data, "copy PNG")
            await wait(350)
        }
        func canvasIn(_ root: NSView) -> JSONMapView? {
            if let canvas = root as? JSONMapView { return canvas }
            for child in root.subviews { if let found = canvasIn(child) { return found } }
            return nil
        }
        guard let canvas = canvasIn(view), let session = page.map else { exit(5) }
        canvas.board = board
        check(canvas.session === session && canvas.bounds.width > 600 && session.scale > 0, "interactive map fills editor")
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint, count: Int = 1) {
            let event = NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        func click(_ p: CGPoint) { mouse(.leftMouseDown, p); mouse(.leftMouseUp, p) }
        let anchor = CGPoint(x: canvas.bounds.midX+60, y: canvas.bounds.midY+20)
        let before = canvas.local(anchor)
        session.zoom(1.4, around: CGPoint(x: 60, y: 20))
        let after = canvas.local(anchor)
        check(hypot(before.x-after.x,before.y-after.y) < 0.01, "zoom anchored to pointer")
        let count = board.changeCount
        mouse(.leftMouseDown, anchor)
        mouse(.leftMouseDragged, CGPoint(x: anchor.x+32, y: anchor.y+12))
        mouse(.leftMouseUp, anchor)
        check(board.changeCount == count && abs(session.offset.x-8) < 0.01, "drag without clipboard changes")
        session.fit()
        func toolsHandle() -> CGPoint {
            let tools = session.layout.cards.first { session.tree.nodes[$0.id].key == "tools" }!
            let r = canvas.screenRect(tools.handle)
            return CGPoint(x: r.midX, y: r.midY)
        }
        let handle = toolsHandle()
        click(handle)
        check(session.layout.cards.count == 9 && abs(toolsHandle().y-handle.y) < 0.01, "collapse branch in place")
        click(handle)
        check(session.layout.cards.count == 12, "reopen branch")
        let leaf = session.layout.cards.first { session.tree.nodes[$0.id].path == "$.tools[1]" }!
        let rect = canvas.screenRect(leaf.frame)
        click(CGPoint(x: rect.midX, y: rect.midY))
        await wait(Int(NSEvent.doubleClickInterval*1000)+180)
        check(board.string(forType: .string) == "$.tools[1]", "click copies full JSONPath")
        check(session.layout.image()?.shotPNG == (try? Data(contentsOf: URL(fileURLWithPath: ".build/json-card-false.png"))), "export ignores viewport and handles")
        let oldSource = page.source, priorCount = board.changeCount
        let pos = CGPoint(x: rect.midX, y: rect.midY)
        click(pos)
        mouse(.leftMouseDown, pos, count: 2)
        mouse(.leftMouseUp, pos, count: 2)
        await wait(Int(NSEvent.doubleClickInterval*1000)+240)
        check(session.editing?.id == leaf.id, "double click opens editor")
        check(board.changeCount == priorCount, "double click leaves clipboard unchanged")
        check(canvas.nodePanel?.isVisible == true && canvas.nodePanel?.parent === panel, "double click presents child editor")
        session.editing = nil
        await wait(300)
        var entry = session.tree.edit(leaf.id)
        entry.text = "编辑后"
        try! page.applyNode(entry)
        check(page.source.contains("编辑后") && page.tree?.value(leaf.id) == #""编辑后""# && session.tree.value(leaf.id) == #""编辑后""#, "edit array value syncs code and tree")
        entry.text = "第二次"
        try! page.applyNode(entry)
        session.undo(page)
        check(session.tree.value(leaf.id) == #""编辑后""#, "undo only latest of consecutive edits")
        session.undo(page)
        check(page.source == oldSource && page.map === session, "undo node edit in map")
        await wait(250)
        captureJSON("json-map")
        func center(_ path: String) -> CGPoint {
            let card = session.layout.cards.first { session.tree.nodes[$0.id].path == path }!
            let r = canvas.screenRect(card.frame)
            return CGPoint(x: r.midX, y: r.midY)
        }
        func dragNode(_ path: String, _ delta: CGPoint) {
            let p = center(path)
            let end = CGPoint(x: p.x+delta.x, y: p.y+delta.y)
            mouse(.leftMouseDown, p)
            mouse(.leftMouseDragged, CGPoint(x: p.x+delta.x/2, y: p.y+delta.y/2))
            mouse(.leftMouseDragged, end)
            mouse(.leftMouseUp, end)
        }
        let branch = center("$.tools"), other = center("$.settings"), child = center("$.tools[1]")
        let savedCount = board.changeCount
        let width = session.layout.size.width
        dragNode("$.tools", CGPoint(x: 126, y: -25))
        check(abs(center("$.tools").x - branch.x - 126) < 0.01 && abs(center("$.tools[1]").y - child.y + 25) < 0.01, "drag branch and descendants at fit zoom")
        check(abs(center("$.settings").x - other.x) < 0.01 && savedCount == board.changeCount, "stationary sibling and untouched pasteboard")
        check((session.layout.image()?.width ?? 0) > Int(width*2), "expand PNG to include moved branch")
        dragNode("$.tools[1]", CGPoint(x: 65, y: 0))
        check(abs(center("$.tools[1]").x - child.x - 191) < 0.01 && abs(center("$.tools").x - branch.x - 126) < 0.01, "independent leaf move")
        click(toolsHandle())
        click(toolsHandle())
        session.theme(true)
        session.theme(false)
        check(abs(center("$.tools[1]").x - child.x - 191) < 0.01, "retain placement across folds and themes")
        session.undo()
        check(abs(center("$.tools[1]").x - child.x - 126) < 0.01, "undo whole drag")
        session.resetLayout()
        check(abs(center("$.tools").x - branch.x) < 0.01 && !session.manual, "restore automatic layout")
        session.undo()
        check(session.manual && session.layout.size.width > width, "undo layout reset")
        session.fit()
        await wait(220)
        captureJSON("json-moved")
        session.toggle(session.layout.cards.first { session.tree.nodes[$0.id].key == "settings" }!)
        session.zoom(1.3)
        session.pan(CGPoint(x: 27, y: -13))
        let frames = session.layout.cards.map(\.frame)
        page.leaveMap()
        await wait(250)
        check(page.map == nil && page.editor.window === panel, "return to JSON editor")
        page.render()
        await wait(300)
        guard let restored = page.map, let reopened = canvasIn(view) else { exit(5) }
        check(reopened.session === restored && restored.layout.cards.map(\.frame) == frames && restored.folded == session.folded, "restore node positions and folds")
        check(restored.offset == session.offset && restored.scale == session.scale && restored.selected == session.selected, "restore viewport and selection")
        check(restored.canUndo && restored.manual, "restore layout undo history")
        let priorCopies = board.changeCount
        reopened.board = board
        func findKey(_ key: String, _ code: UInt16, shift: Bool = false) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift,.command] : .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
            return panel.performKeyEquivalent(with: event)
        }
        let focused = findKey("f", 3)
        await wait(180)
        check(focused && (panel.firstResponder as? NSTextView)?.isFieldEditor == true, "focus map search via command F")
        func findNode(_ query: String) async {
            restored.search = query
            for _ in 0..<100 {
                if restored.searchStatus != "查找中…" { return }
                await wait(20)
            }
            check(false, "map query timed out")
        }
        restored.search = "name"
        await findNode("TIMEOUT")
        let timeout = restored.layout.cards.first { restored.tree.nodes[$0.id].key == "timeout" }
        check(timeout != nil && restored.hits == [timeout!.id] && restored.selected == timeout?.id, "find folded key and discard stale lookup")
        let centered = reopened.screenRect(timeout!.frame)
        check(abs(centered.midX-reopened.bounds.midX) < 0.01 && abs(centered.midY-reopened.bounds.midY) < 0.01, "center found node")
        await findNode("画板")
        check(restored.selected == leaf.id && restored.manual, "find value in moved branch")
        await findNode("$.tools[::-1]")
        check(restored.hits.count == 3 && restored.tree.nodes[restored.selected!].index == 2, "path search follows slice order")
        check(findKey("g", 5, shift: true), "reverse search shortcut")
        check(restored.hitIndex == 2 && restored.tree.nodes[restored.selected!].index == 0, "previous result wraps")
        check(findKey("g", 5), "forward search shortcut")
        check(restored.hitIndex == 0, "forward result wraps")
        restored.navigate(1)
        await wait(250)
        check(restored.selected == leaf.id, "navigate to second match")
        check(board.changeCount == priorCopies, "navigate without copying")
        captureJSON("json-map-search")
        await findNode("$[")
        check(restored.hits.isEmpty && restored.searchStatus.contains("JSONPath"), "invalid map query")
        await findNode("missing-field")
        check(restored.hits.isEmpty && restored.searchStatus == "没有匹配节点", "empty map search")
        restored.search = ""
        check(restored.highlights.isEmpty && restored.searchStatus.isEmpty && restored.manual, "clear search keeps layout")
        var rename = restored.tree.edit(restored.tree.nodes.first { $0.key == "tools" }!.id)
        rename.key = "items"
        try! page.applyNode(rename)
        check(restored.tree.nodes[leaf.id].path == "$.items[1]" && restored.manual && page.source.contains("items"), "rename container updates paths and retains placement")
        restored.undo(page)
        check(restored.tree.nodes[leaf.id].path == "$.tools[1]" && page.source == oldSource, "undo rename")
        page.leaveMap()
        page.replace(raw.replacingOccurrences(of: "Peggy", with: "New"))
        await wait(350)
        page.render()
        check(page.map?.manual == true && page.map?.tree.value(1) == #""New""#, "refresh changed values without losing layout")
        page.leaveMap()
        page.replace(#"{"other":[]}"#)
        await wait(350)
        page.render()
        check(page.map?.manual == false && page.map?.layout.cards.count == 2, "discard incompatible node IDs")
        page.leaveMap()
        page.replace(raw)
        page.refresh(.format)
        await wait(500)
        page.render()
        page.map?.depth(1)
        let folded = page.map?.layout.image()
        page.map = nil
        check((folded?.width ?? 0) < 1000 && folded != nil, "fold mind map branches")
        check(CaptureWindows(windows: NSApp.windows).tools.contains(CGWindowID(panel.windowNumber)), "JSON panel included in capture filter")
        let items = (0..<799).map { "\"示例节点 \($0)\"" }.joined(separator: ",")
        let title = String(repeating: "业务中断诊断与异常分析示例", count: 5)
        let large = JSONPage("Large")
        large.replace("{\"source\":\"\(title)\",\"categories\":{\"LINK_DOWN\":[\(items)]}}")
        for _ in 0..<100 {
            if !large.busy { break }
            await wait(20)
        }
        large.render()
        guard let graph = large.map else { exit(7) }
        graph.viewport = CGSize(width: 940, height: 430)
        graph.fit()
        let sourceCard = graph.layout.cards[1]
        check(sourceCard.detail.string.contains(title) && sourceCard.detailHeight > 30 && !sourceCard.shortened, "wrap long Chinese node without truncating")
        check(graph.layout.image() != nil && sourceCard.frame.maxY < graph.layout.cards[2].frame.minY, "wrapped cards have export space")
        let group = graph.layout.cards[3]
        try! graph.layout.image()!.shotPNG!.write(to: URL(fileURLWithPath: ".build/json-wrap.png"))
        graph.toggle(group)
        check(graph.paged == [group.id] && graph.layout.cards.count == JSONMindMap.batch+4, "expand 799 items on demand")
        graph.showPage(group.id, start: JSONMindMap.allItems)
        check(graph.layout.cards.count == 803 && graph.layout.cards.last?.id == 802, "display all 799 nodes beyond old cap")
        graph.showPage(group.id, start: 40)
        check(graph.tree.nodes[graph.layout.cards.last!.id].index == 79, "second page uses original indices")
        graph.search = "$.categories.LINK_DOWN[798]"
        for _ in 0..<100 {
            if graph.searchStatus != "查找中…" { break }
            await wait(20)
        }
        check(graph.starts[group.id] == 760 && graph.selected == graph.tree.nodes.last?.id, "search reveals last page")
        large.leaveMap()
        large.render()
        check(large.map?.starts[group.id] == 760 && large.map?.layout.cards.last?.id == graph.selected, "restore current branch page")
        tool.pages.append(large)
        tool.index = tool.pages.count-1
        await wait(350)
        captureJSON("json-paged")
        tool.close(large)
        await wait(200)
        let formatted = page.source
        page.refresh(.escape)
        await wait(300)
        check(page.source.hasPrefix("\""), "escape in place")
        page.refresh(.unescape)
        await wait(300)
        check(page.source == formatted, "escape roundtrip")
        page.replace("{")
        await wait(250)
        check(page.tree == nil && !page.failure.isEmpty, "invalid input clears stale tree")
        page.editor.undoManager?.undo()
        for _ in 0..<100 {
            if !page.busy { break }
            await wait(20)
        }
        check(page.source == formatted && page.tree != nil, "undo restores original")
        check(hooks.dropText([raw], on: .json), "text drop")
        let next = tool.current
        await wait(350)
        check(tool.pages.count == 2 && next !== page, "external text creates second tab")
        next.refresh(.compact)
        await wait(300)
        check(next.source == raw && page.source == formatted, "transform isolated per tab")
        page.treeMode = true
        tool.index = 0
        await wait(350)
        func captureJSON(_ name: String) {
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
        }
        captureJSON("json-tree")
        page.query = "TIME"
        await wait(250)
        check(page.matches.count == 1 && next.query.isEmpty, "field search isolated")
        page.query = "$.tools[?(@ == '画板')]"
        await wait(250)
        check(page.matches.count == 1, "JSONPath filter")
        page.query = "$.tools[::-1]"
        await wait(250)
        check(page.matches.first == page.tree?.nodes.first(where: { $0.index == 2 })?.id, "reverse slice")
        page.query = "$.tools[*]"
        await wait(250)
        check(page.matches.count == 3, "JSONPath results")
        captureJSON("json-query")
        panel.close()
        hooks.launch(.json)
        await wait(250)
        check(tool.current === page && page.matches.count == 3 && tool.panel !== panel, "reopen JSON")
        tool.close(page)
        check(tool.current === next && tool.pages.count == 1, "close one tab")
        tool.close(next)
        check(tool.current.source.isEmpty, "last tab leaves empty editor")
        hooks.setEnabled(.json, false)
        hooks.launch(.json)
        check(tool.panel == nil, "disable JSON")
        board.releaseGlobally()
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--diff-only") {
        let model = hooks.diff
        check(Hook.restore("diff") == .diff && Peg.owner("diff") == .diff, "diff registration")
        hooks.launch(.diff)
        await wait(250)
        guard let window = model.panel, let content = window.contentView else { exit(2) }
        check(window.isVisible && window.toolAccessory != nil, "diff window opens")
        let old = "server:\n  host: localhost\n  port: 8080\n  debug: true\n  trace: true\n\nclient:\n  timeout: 3000\n  retries: 2\n  mode: safe"
        let new = "server:\n  host: localhost\n  port: 8090\n  debug: false\n\nclient:\n  timeout: 5000\n  retries: 2\n  mode: safe\n  cache: true"
        hooks.scratch.create(text: old)
        hooks.scratch.sendToDiff()
        check(model.left == old && model.right.isEmpty, "scratch sends original")
        hooks.send(new, to: .compare, from: "剪贴板")
        await wait(500)
        check(model.result?.groups.count == 3 && model.result?.modified == 3, "auto compare in same window")
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { exit(3) }
        content.cacheDisplay(in: content.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/diff-view.png"))
        check(hooks.dropText(["third"], on: .diff) && model.pending == "third" && model.right == new, "protect both sides on drop")
        model.pending = nil
        await wait(150)
        guard let left = model.leftView, let right = model.rightView else { exit(2) }
        check(left.string == old && right.string == new, "alignment leaves source buffers intact")
        window.makeFirstResponder(right)
        right.setSelectedRange(NSRange(location: 0, length: 0))
        right.insertText("测试", replacementRange: right.selectedRange())
        right.insertText("🌍", replacementRange: right.selectedRange())
        let caret = right.selectedRange()
        await wait(400)
        check(model.result?.revised.first == "测试🌍server:" && model.rightView === right &&
              right.selectedRange() == caret && window.firstResponder === right, "latest edit wins and keeps caret")
        right.undoManager?.undo()
        if right.string != new { right.undoManager?.undo() }
        await wait(350)
        check(model.right == new && model.result?.modified == 3, "undo restores live comparison")
        let lines = (0..<160).map { "row \($0)" }.joined(separator: "\n")
        model.left = lines
        model.right = lines
        await wait(400)
        left.enclosingScrollView?.contentView.scroll(to: CGPoint(x: 0, y: 520))
        await wait(100)
        check(abs(right.visibleRect.minY - 520) < 1, "editor scrolling stays aligned")
        model.left = old
        model.right = new
        window.close()
        hooks.launch(.diff)
        check(model.left == old && model.right == new && model.panel !== window, "reopen keeps session")
        guard let reopened = model.panel, let view = reopened.contentView else { exit(2) }
        reopened.setContentSize(reopened.contentMinSize)
        model.left = #"{"service":"Peggy","server":{"debug":true,"port":8080},"items":[{"price":25}],"legacy":null}"#
        model.right = #"{"items":[{"price":30}],"server":{"port":8090,"debug":true},"service":"PEGGY","cache":true}"#
        model.json = true
        await wait(550)
        check(model.result?.modified == 3, "JSON aligned by path")
        model.ignoreCase = true
        model.onlyChanges = true
        await wait(400)
        check(view.bounds.width >= 740 && view.bounds.height >= 340, "diff controls fit at minimum size")
        check(model.result?.differences.count == 4 && model.result?.modified == 2, "toggle case and changed rows")
        guard let source = model.leftView, let revised = model.rightView else { exit(2) }
        func highlighted(_ editor: DiffTextView, _ token: String) -> Bool {
            let pos = (editor.string as NSString).range(of: token).location
            return pos != NSNotFound && editor.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: pos, effectiveRange: nil) != nil
        }
        check(highlighted(source, "8080") && highlighted(revised, "8090") && !highlighted(source, "Peggy") &&
              highlighted(source, "legacy") && highlighted(revised, "cache"), "JSON inline highlights respect paths and case")
        check(source.visibleRect.height > 185 && source.string == model.left, "JSON uses the full editable pane")
        model.left = model.left.replacingOccurrences(of: #""server""#, with: #""timeout":1000,"server""#)
        await wait(250)
        let originalJSON = model.left, revisedJSON = model.right
        model.formatJSON()
        reopened.setContentSize(NSSize(width: 920, height: 530))
        await wait(450)
        func baseline(_ editor: DiffTextView, _ token: String) -> CGFloat {
            let pos = (editor.string as NSString).range(of: token).location
            guard pos != NSNotFound, let layout = editor.layoutManager else { return -1 }
            let glyph = layout.glyphIndexForCharacter(at: pos)
            return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + layout.location(forGlyphAt: glyph).y
        }
        check(model.aligned && model.right.hasPrefix("{\n") && baseline(source, "8080") == baseline(revised, "8090") &&
              baseline(source, "price") == baseline(revised, "price"), "format aligns shared fields after a missing line")
        check(!model.right.contains("timeout") && !model.right.contains("\n\n"), "display gaps never modify JSON")
        guard let preview = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
        view.cacheDisplay(in: view.bounds, to: preview)
        try! preview.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/json-view.png"))
        func clickFold(_ editor: DiffTextView, _ token: String) {
            let point = editor.convert(CGPoint(x: 44, y: editor.textContainerOrigin.y + baseline(editor, token) - 5), to: nil)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: reopened.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            editor.mouseDown(with: event)
        }
        let full = baseline(source, "legacy")
        let formatted = (model.left, model.right)
        clickFold(source, "server")
        await wait(150)
        let folded = baseline(source, "legacy")
        check(folded < full && folded == baseline(revised, "cache"), "gutter folds paired objects despite different line numbers")
        clickFold(revised, "items")
        await wait(150)
        check(baseline(source, "legacy") < folded && baseline(source, "legacy") == baseline(revised, "cache"),
              "array folds from revised pane")
        view.cacheDisplay(in: view.bounds, to: preview)
        try! preview.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/json-folded-diff.png"))
        check(source.string == formatted.0 && revised.string == formatted.1, "folds preserve both entire JSON buffers")
        clickFold(source, "{")
        await wait(100)
        clickFold(revised, "{")
        await wait(150)
        check(baseline(source, "legacy") < folded, "expanding parent retains nested folds")
        guard let port = model.result?.jsonChanges.firstIndex(where: { $0.path == "$.server.port" }) else { exit(2) }
        model.locate(port)
        await wait(150)
        check(baseline(source, "8080") == baseline(revised, "8090") && baseline(source, "items") > baseline(source, "8080"),
              "jump reveals hidden difference")
        clickFold(source, "items")
        await wait(150)
        check(baseline(source, "legacy") == full, "reopening both containers restores alignment")
        model.locate(1)
        check(model.current == 1 && highlighted(revised, "8090"), "navigate formatted JSON in place")
        source.undoManager?.undo()
        revised.undoManager?.undo()
        await wait(300)
        check(model.left == originalJSON && model.right == revisedJSON, "undo restores each unformatted source")
        model.left = "{\n  \"note\": \"" + String(repeating: "长字符串", count: 22) + "\",\n  \"end\": 1\n}"
        model.right = "{\n  \"note\": \"短\",\n  \"end\": 2\n}"
        await wait(450)
        let wide = baseline(source, "end")
        reopened.setContentSize(NSSize(width: 740, height: 340))
        await wait(500)
        check(baseline(source, "end") > wide && baseline(source, "end") == baseline(revised, "end"), "wrapped values realign after resize")
        model.left = originalJSON
        model.right = revisedJSON
        model.onlyChanges = false
        model.json = false
        await wait(250)
        check(model.result?.original == [model.left], "switch back preserves raw input")
        model.right = "{"
        model.json = true
        await wait(250)
        check(model.message.contains("新版") && model.result == nil && model.right == "{", "invalid JSON identifies side")
        model.right = #"{"id":1,"id":3}"#
        await wait(250)
        check(model.message.contains("新版含有重复字段名") && model.result == nil, "duplicate keys never display equal")
        model.left = #"{"price":1.0000000000000001}"#
        model.right = #"{"price":1.0}"#
        await wait(250)
        check(model.result?.modified == 1 && model.message.isEmpty, "exact numeric comparison after duplicate warning")
        hooks.setEnabled(.diff, false)
        hooks.launch(.diff)
        check(model.panel == nil, "disabled blocks launch")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--layout-only") {
        first.show()
        first.setPinned(true)
        await wait(300)
        first.beginEditing()
        await wait(500)
        guard let panel = first.panel else { exit(2) }
        let saved = hooks.layout
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat = 98) {
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: panel.frame.height - y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        for i in 0..<50 {
            first.editor.reset()
            await wait(40)
            if panel.isKeyWindow { panel.resignKey() }
            check(!panel.isKeyWindow, "inactive before grid click \(i)")
            send(.leftMouseDown, 55)
            await wait(60)
            send(.leftMouseUp, 55)
            await wait(30)
            check(first.editor.selected == 0, "select slot \(i)")
            if i % 5 == 2 {
                await wait(180)
                if panel.isKeyWindow { panel.resignKey() }
                send(.leftMouseDown, 88, 132)
                await wait(60)
                send(.leftMouseDragged, 100, 140)
                await wait(60)
                let width = i % 3 == 0 ? 2 : 3
                let height = i % 3 == 2 ? 3 : 2
                let x: CGFloat = width == 2 ? 170 : 254
                let y: CGFloat = height == 2 ? 219 : 307
                send(.leftMouseDragged, x, y)
                await wait(100)
                send(.leftMouseUp, x, y)
                await wait(300)
                check(first.editor.edit?.draft.size(at: 0) == TileSize(columns: width, rows: height), "resize from inactive corner \(i)")
                first.editor.undo()
                await wait(400)
                check(first.editor.edit?.draft == saved, "undo resize \(i)")
            }
            if i % 5 == 0 {
                if panel.isKeyWindow { panel.resignKey() }
                send(.leftMouseDown, 55)
                await wait(40)
                send(.leftMouseDragged, 70)
                await wait(40)
                send(.leftMouseDragged, 140)
                await wait(60)
                send(.leftMouseUp, 140)
                await wait(50)
                check(first.editor.edit?.draft[1] == saved[0], "swap \(i)")
                first.editor.undo()
                check(first.editor.edit?.draft == saved, "undo swap \(i)")
            }
        }
        first.editor.resize(0, to: TileSize(columns: 3, rows: 3))
        await wait(400)
        if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/layout-custom.png"))
        }
        first.editor.undo()
        first.editor.reset()
        first.editor.edit?.apply { $0.move(from: 0, to: 5) }
        await wait(300)
        if panel.isKeyWindow { panel.resignKey() }
        send(.leftMouseDown, 55)
        await wait(60)
        send(.leftMouseUp, 55)
        await wait(200)
        check(first.editor.libraryOpen && first.editor.preferred == 0, "inactive empty slot opens library")
        first.finishEditing(save: false)
        check(!panel.canBecomeKey && hooks.layout == saved, "cancel restores non-key drawer and original layout")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--appearance-only") {
        do { try await checkAppearance(first, hooks, settings, check) }
        catch { print("FAIL", error); exit(1) }
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--welcome-only") {
        await checkWelcome(first, hooks, settings, check)
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--data-only") {
        do { try dataSmoke(check); exit(0) } catch { print("FAIL", error); exit(1) }
    }
    if ProcessInfo.processInfo.arguments.contains("--interaction-only") {
        await checkInteractions(drawers, hooks, check)
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--windows-only") {
        func shortcut(_ window: NSWindow, _ code: UInt16, _ key: String) -> Bool {
            window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
        }
        func window(_ peg: Peg) -> NSWindow? {
            switch peg {
            case .canvas: hooks.canvas.window
            case .scratch: hooks.scratch.panel
            case .shelf: hooks.shelf.panel
            case .pickColor: hooks.screenshot.colors.panel
            case .qr: hooks.screenshot.qr.panel
            default: nil
            }
        }
        func launch(_ peg: Peg) {
            if peg == .pickColor { hooks.screenshot.colors.open() }
            else { hooks.launch(peg.hooks[0]) }
        }
        for peg in [Peg.scratch, .shelf, .canvas, .pickColor, .qr] {
            launch(peg)
            await wait(300)
            guard let win = window(peg), let accessory = win.toolAccessory else { exit(3) }
            check(win.isVisible && win.styleMask.contains(.miniaturizable), peg.title + " supports minimize")
            guard let button = accessory.view.subviews.first as? NSButton else { exit(4) }
            button.performClick(nil)
            check(accessory.pinned && win.level == .floating, peg.title + " pin button")
            let policy = CaptureWindows(windows: NSApp.windows)
            let id = CGWindowID(win.windowNumber)
            check(!policy.excluded.contains(id) && policy.canSnap(id, layer: win.level.rawValue), peg.title + " retained and snappable when pinned")
            let area = first.screen.visibleFrame
            win.setFrame(CGRect(x: area.minX + 40, y: area.minY + 58, width: 850, height: 490), display: true)
            await wait(250)
            let frame = win.frame
            check(shortcut(win, 46, "m"), peg.title + " handles Cmd M")
            await wait(550)
            check(win.isMiniaturized, peg.title + " minimized")
            launch(peg)
            await wait(550)
            check(window(peg) === win && win.isVisible && !win.isMiniaturized && accessory.pinned, peg.title + " restore same pinned window")
            check(shortcut(win, 13, "w"), peg.title + " handles Cmd W")
            await wait(550)
            check(!win.isVisible && !accessory.pinned, peg.title + " close releases pin")
            launch(peg)
            await wait(300)
            guard let restored = window(peg) else { exit(5) }
            if peg == .scratch, let view = restored.contentView?.superview,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/tool-example.png"))
            }
            check(restored.frame.equalTo(frame), peg.title + " restores position and size")
            restored.close()
        }
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--settings-only") {
        let actions = Peg.allCases.flatMap(\.actions)
        check(Set(actions) == Set(HotKeys.actions).subtracting(["board"]) && Set(actions).count == actions.count, "each tool action has one owner")
        check(Peg.allCases.allSatisfy { hooks.enabled($0) && $0.hooks.first?.id == $0.id }, "all pegs available on upgrade")
        let shot = Hook.screenshot(.screenshot)
        hooks.place(shot, onBoard: true)
        hooks.place(.canvas, onBoard: true)
        hooks.setQuick(shot, enabled: true)
        hooks.setQuick(.canvas, enabled: true)
        let layout = hooks.layout
        hooks.setEnabled(.screenshot, false)
        check(hooks.layout == layout && !hooks.quickItems.contains(shot) && hooks.quickItems.contains(.canvas), "disabled peg keeps layout and hides only its quick item")
        let restored = Hooks(hooks.defaults)
        check(!restored.allows("shotPin") && restored.allows("liveInk") && restored.layout == layout, "restore disabled actions after launch")
        hooks.setEnabled(.screenshot, true)
        check(hooks.quickItems.contains(shot), "restore quick item")
        hooks.place(.canvas, onBoard: false)
        check(!hooks.items.contains(.canvas) && !hooks.quickItems.contains(.canvas) && hooks.allows("canvas"), "removal leaves action enabled")
        let clips = hooks.history.store
        check(!clips.isLive && !clips.policy.recording, "recording opt in unchanged")
        clips.record(true)
        hooks.setEnabled(.clipboard, false)
        clips.board.clearContents()
        clips.board.setString("private test", forType: .string)
        clips.capturePending()
        hooks.setEnabled(.clipboard, true)
        clips.capturePending()
        check(clips.policy.recording && clips.items.isEmpty, "skip copies while disabled")
        clips.board.clearContents()
        clips.board.setString("new test", forType: .string)
        clips.capturePending()
        await wait(300)
        check(clips.items.count == 1, "resume from next copy")
        clips.record(false)
        guard let delegate = NSApp.delegate as? PeggyApp else { exit(6) }
        hooks.managePegs()
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        await wait(300)
        let windows = NSApp.windows.compactMap { $0 as? BoardSettingsWindow }
        guard let window = windows.first, let content = window.contentView else { exit(7) }
        check(windows.count == 1 && window.route.page == .pegs, "single settings center")
        func clickSettings(_ x: CGFloat, _ y: CGFloat) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: content.bounds.height - y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                window.sendEvent(event)
                await wait(100)
            }
        }
        await clickSettings(300, 127)
        check(window.route.expanded == .screenshot, "click to expand screenshot actions")
        await clickSettings(93, 284)
        check(window.route.page == .keys, "navigate to shortcut settings")
        for page in SettingsPage.allCases {
            window.route.page = page
            await wait(350)
            guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { exit(8) }
            content.cacheDisplay(in: content.bounds, to: rep)
            let file = URL(fileURLWithPath: ".build/center-\(page).png")
            try! rep.representation(using: .png, properties: [:])!.write(to: file)
            check(window.isVisible && content.bounds.width >= 750, "render " + page.rawValue)
        }
        let originalFrame = window.frame
        window.route.page = .about
        window.setContentSize(window.contentMinSize)
        await wait(300)
        check(content.bounds.height <= 491 && window.route.page == .about, "about page at minimum settings size")
        window.setFrame(originalFrame, display: true)
        check(!settings.showDock && NSApp.activationPolicy() == .accessory, "default menu bar mode")
        settings.showDock = true
        await wait(500)
        check(NSApp.activationPolicy() == .regular && BoardSettings(hooks.defaults).showDock, "Dock mode enabled and persisted")
        let dock = delegate.applicationDockMenu(NSApp)!
        guard let item = dock.items.firstIndex(where: { $0.target === window }) else { exit(9) }
        window.miniaturize(nil)
        await wait(600)
        check(window.isMiniaturized && WindowList.current.contains(window), "include minimized windows")
        dock.performActionForItem(at: item)
        await wait(600)
        check(!window.isMiniaturized && window.isVisible, "restore minimized window via Dock")
        settings.showDock = false
        await wait(500)
        check(NSApp.activationPolicy() == .accessory && !BoardSettings(hooks.defaults).showDock, "return to menu bar only")
        window.close()
        await checkShortcuts(first, hooks: hooks)
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--qr-only") {
        await checkQR(first, hooks: hooks)
        sample("QR closed")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--scratch-only") {
        await checkScratch(first, hooks: hooks)
        sample("scratch closed")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--awake-only") {
        await checkAwake(first, hooks: hooks)
        sample("awake stopped")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--shelf-only") {
        await checkShelf(first, hooks: hooks)
        await wait(1000)
        sample("shelf closed")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--translation-only") {
        sample("before translation")
        await checkTranslation(hooks)
        await wait(1000)
        sample("after translation")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--clipboard-only") {
        sample("before clipboard")
        await checkClipboard(first, hooks: hooks)
        await wait(1000)
        sample("after clipboard")
        exit(0)
    }
    if ProcessInfo.processInfo.arguments.contains("--color-only") || ProcessInfo.processInfo.arguments.contains("--shot-only") || ProcessInfo.processInfo.arguments.contains("--ocr-only") {
        sample("before screenshot")
        let profile = ProcessInfo.processInfo.arguments.contains("--memory-profile")
        if profile { print("MEM pid", getpid()); fflush(stdout) }
        let stress = ProcessInfo.processInfo.arguments.contains("--board-4k")
        if stress {
            await checkBoardMemory(hooks.canvas, sample: sample)
        } else {
            await checkScreenshot(first, hooks: hooks, sample: profile ? sample : { _ in })
        }
        if !stress { await wait(1000) }
        sample("after screenshot")
        if ProcessInfo.processInfo.arguments.contains("--ocr-only") {
            await wait(9000)
            sample("after OCR idle 10s")
        }
        if profile {
            fflush(stdout)
            guard hooks.canvas.window == nil, hooks.canvas.document == nil else { print("FAIL idle board release"); exit(1) }
            print("PASS idle board release")
            for (delay, time) in [(4,5),(5,10),(20,30),(30,60)] {
                await wait(delay * 1000)
                sample("MEM idle " + String(time))
                fflush(stdout)
            }
        }
        if stress {
            for url in hooks.canvas.files { hooks.canvas.remove(url) }
            hooks.canvas.flush()
        }
        exit(0)
    }
    func checkBoardHeight() async {
        let saved = hooks.layout
        // Exercise the live resize path, including a saved minimum smaller than the content.
        first.show()
        first.setPinned(true)
        await wait(300)
        let visible = first.screen.visibleFrame
        for rows in [5, Int(visible.height / 88) + 1, 2] {
            var slots = saved.slots
            slots += Array(repeating: nil, count: (rows - 1) * 4 - slots.count)
            slots.append(.todo)
            first.beginEditing()
            first.editor.edit = LayoutEdit(SlotLayout(slots, minimumRows: 2))
            first.finishEditing(save: true)
            await wait(300)
            let expected = min(124 + CGFloat(rows) * 88, visible.height - 20)
            print("rows", rows, "available", visible.height - 20, "actual", first.panel?.frame.height ?? 0)
            check(first.panel?.frame.height == expected, "board follows content up to visible height (\(rows) rows)")
        }
        first.beginEditing()
        first.editor.edit = LayoutEdit(saved)
        first.finishEditing(save: true)
        first.hide(immediate: true)
    }
    if ProcessInfo.processInfo.arguments.contains("--height-only") {
        await checkBoardHeight()
        exit(0)
    }
    func checkTodos() async {
        let saved = hooks.layout
        first.show()
        first.beginEditing()
        first.editor.edit = LayoutEdit(SlotLayout([]))
        first.editor.addHook(.todo)
        first.finishEditing(save: true)
        first.resize()
        guard let panel = first.panel, let view = panel.contentView else { exit(3) }
        func capture(_ name: String) {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
        }
        func mouseEvent(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: panel.frame.height - y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
                panel.sendEvent(event)
            }
        }
        func click(_ x: CGFloat, _ y: CGFloat) async {
            mouseEvent(.leftMouseDown, x, y)
            await wait(60)
            mouseEvent(.leftMouseUp, x, y)
            await wait(200)
        }
        let mouse = first.mouse
        defer { first.mouse = mouse }
        first.mouse = { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
        first.moved(first.mouse(), enabled: true)
        let todos = hooks.todos
        let task = TodoItem(text: "整理评审反馈")
        todos.save(task)
        todos.save(TodoItem(text: "确认新版图标"))
        await wait(450)
        capture("todo-board")
        await click(42, 110)
        check(todos.items.first?.completed == true, "complete inline")
        todos.toggle(task.id)
        await click(69, 205)
        capture("todo-input")
        check(panel.acceptsInput && panel.firstResponder is NSTextView, "inline todo focus")
        if let input = panel.firstResponder as? NSTextView {
            input.insertText("确认发布日期", replacementRange: input.selectedRange())
            await wait(150)
            input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await wait(200)
            check(todos.items.last?.text == "确认发布日期" && panel.acceptsInput, "return keeps inline capture open")
        }
        (panel.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        await wait(200)
        check(!panel.acceptsInput, "escape releases board")
        check(Hooks(UserDefaults(suiteName: "local.peggy.smoke")!).layout[0]?.isTodo == true, "restore todo widget")
        first.hide(immediate: true)
        first.applyMode(.persistent)
        first.hoverWidget(true)
        await wait(400)
        check(first.previewingWidget && first.widgetPanel?.isKeyWindow == false, "todo preview without focus")
        first.closeWidget()
        first.applyMode(.quick)
        first.show()
        first.beginEditing()
        first.editor.edit = LayoutEdit(saved)
        first.finishEditing(save: true)
        first.hide(immediate: true)
        let shortcuts = UserDefaults(suiteName: "local.peggy.smoke.todo.shortcuts")!
        shortcuts.removeObject(forKey: "shortcuts.v1")
        let keys = HotKeys(defaults: shortcuts, hooks: hooks, toggle: {})
        for id in ShortcutBindings.presets.keys { keys.assign(nil, to: id) }
        keys.start()
        let binding = Shortcut(17, Shortcut.control | Shortcut.option | Shortcut.shift)
        keys.assign(binding, to: "todo")
        check(keys.bindings.values["todo"] == binding, "register quick add after removal")
        keys.stop()
        shortcuts.removeObject(forKey: "shortcuts.v1")
        first.openTodo()
        await wait(400)
        guard let quick = first.widgetPanel, let input = quick.firstResponder as? NSTextView else {
            check(false, "quick todo focus")
            return
        }
        check(quick.styleMask.contains(.resizable), "quick todo is resizable")
        quick.setContentSize(CGSize(width: 420, height: 390))
        let quickFrame = quick.frame
        input.insertText("明天下午三点开会", replacementRange: input.selectedRange())
        await wait(250)
        if let content = quick.contentView, let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.cacheDisplay(in: content.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/todo-quick.png"))
        }
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await wait(250)
        let reloadedTodos = TodoStore(UserDefaults(suiteName: "local.peggy.smoke")!, notifications: false)
        check(first.widgetPanel == nil && reloadedTodos.items.count == 4 && reloadedTodos.items.last?.remind == true &&
              reloadedTodos.items.last?.due != nil, "quick return saves time and closes after widget removal")
        first.openTodo()
        await wait(250)
        check(first.widgetPanel?.frame.size == quickFrame.size, "quick todo restores size")
        first.closeWidget()
        todos.remove(task.id)
        check(todos.items.count == 3, "remove todo")
        check(todos.appendLines(["归档评审材料", "明天更新文档"]) && todos.items.count == 5 &&
              todos.items.last?.due != nil && todos.items.last?.remind == false, "split lines and date without reminder")
    }
    if ProcessInfo.processInfo.arguments.contains("--todo-only") {
        sample("before todo")
        await checkTodos()
        await wait(1000)
        sample("after todo")
        exit(0)
    }
    await wait(1000)
    sample("idle")
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    for drawer in drawers {
        let frame = drawer.screen.frame
        print("screen", frame, drawer.edge)
        var point = CGPoint(x: frame.midX, y: frame.midY)
        let center = point
        switch drawer.edge {
        case .right: point.x = frame.maxX - 1
        case .left: point.x = frame.minX
        case .top: point.y = frame.maxY - 1
        case .bottom: point.y = frame.minY
        }
        // Trigger away from the midpoint on both physical screens.
        if drawer.edge == .right || drawer.edge == .left {
            point.y = (frame.midY + frame.height * 0.19).rounded()
        } else {
            point.x = (frame.midX - frame.width * 0.19).rounded()
        }
        drawer.mouse = { point }
        if drawer.edge.hit(point, on: frame, among: drawer.neighbors) {
            drawer.moved(point, enabled: true)
            await wait(50)
            drawer.moved(center, enabled: true)
            await wait(180)
            check(!drawer.expanded, "short pass")
            drawer.moved(point, enabled: true)
        } else { drawer.show(trigger: point) }
        await wait(750)
        check(drawer.expanded && drawer.panel?.isVisible == true, "opened")
        check(drawer.panel?.isKeyWindow == false && drawer.panel?.isMainWindow == false, "non-key")
        check(drawer.panel.map { drawer.screen.visibleFrame.contains($0.frame) } == true, "visible frame")
        if let panel = drawer.panel {
            let anchored = panel.frame
            print("trigger", point, "window", anchored)
            let expected = drawer.edge.frame(in: drawer.screen.visibleFrame, size: anchored.size, trigger: point)
            check(anchored == expected, "trigger alignment")
            point = CGPoint(x: anchored.midX + 36, y: anchored.midY - 30)
            drawer.moved(point, enabled: true)
            drawer.resize()
            check(panel.frame == anchored, "fixed position after cursor moves")
        }
        if drawer === first {
            sample("open")
            if let view = drawer.panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/board.png"))
            }
            drawer.setPinned(true)
        }
        point = center
        drawer.moved(point, enabled: true)
        await wait(700)
        check(drawer === first ? drawer.expanded : drawer.panel?.isVisible != true, "pin or auto-hide")
    }
    check(first.expanded, "original stays pinned")
    print("frontmost unchanged", front == NSWorkspace.shared.frontmostApplication?.processIdentifier)
    first.setPinned(false)
    await wait(720)
    check(first.panel?.isVisible != true, "release after unpin")
    var times: [Double] = []
    for _ in 0..<20 {
        let start = ProcessInfo.processInfo.systemUptime
        first.show()
        times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
        await wait(250)
        check(first.panel?.alphaValue == 1, "settled")
        first.hide()
        await wait(220)
        check(first.panel?.isVisible != true, "released")
    }
    print("synchronous show ms", times)
    await wait(5000)
    check(first.panel == nil, "discard cached window")
    sample("5s after closing")
    var attempts = 0
    check(HookAction.stickyState(read: { attempts += 1; return .empty }, wait: {}) == .empty &&
          attempts == 9, "require persistent empty state for new note")
    var states: [HookAction.StickyState] = [.empty, .empty, .restored]
    check(HookAction.stickyState(read: { states.removeFirst() }, wait: {}) == .restored,
          "wait for saved sticky window")
    check(HookAction.stickyState(read: { .unknown }, wait: {}) == .unknown, "AX failure does not create")
    let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
    let example = URL(fileURLWithPath: "/tmp/Peggy demo:目录", isDirectory: true)
    let directory = Hook(terminal, action: .terminalFolder, folder: example)
    check(Hook.restore(directory.id)?.folder == example.standardizedFileURL, "terminal directory survives reload")
    check(directory != Hook(terminal, action: .terminalFolder, folder: URL(fileURLWithPath: "/tmp")),
          "distinct terminal directories")
    let missing = await HookAction.terminalFolder.perform(terminal, folder: nil)
    check(missing != nil, "reject unconfigured terminal folder")
    for (id, action) in [("Notes", HookAction.newNote), ("Terminal", .newTerminalWindow),
                         ("Safari", .newSafariWindow), ("Safari", .privateSafariWindow)] {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple." + id) else { exit(5) }
        let hook = Hook(app, action: action)
        check(hook.action == action && Hook.restore(hook.id)?.action == action, "restore " + action.rawValue)
    }
    let probe = URL(fileURLWithPath: "/System/Applications/Chess.app")
    check(HookAction.isFolder(FileManager.default.temporaryDirectory) && !HookAction.isFolder(probe),
          "route folders separately from app bundles")
    let count = hooks.items.count
    hooks.add([probe, probe])
    check(hooks.items.count == count + 1, "hook deduplication")
    let restored = Hooks(UserDefaults(suiteName: "local.peggy.smoke")!)
    check(restored.items.last?.url == probe, "hook restoration")
    hooks.remove(hooks.items.last!)
    check(hooks.items.count == count && FileManager.default.fileExists(atPath: probe.path), "remove without deleting target")
    first.show()
    await wait(300)
    let saved = hooks.layout
    first.beginEditing()
    first.moved(CGPoint(x: first.screen.frame.midX, y: first.screen.frame.midY), enabled: true)
    await wait(600)
    guard let panel = first.panel, let view = panel.contentView else { exit(3) }
    check(first.expanded && first.editor.active && panel.frame.height == 300, "editing holds open")
    func capture(_ name: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
    capture("layout-edit")
    check(!hooks.begin(UUID()), "only one layout editor")
    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ text: String = "") {
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) {
            panel.sendEvent(event)
        }
    }
    func mouseEvent(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
        if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: panel.frame.height - y),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
            panel.sendEvent(event)
        }
    }
    func drag(toY: CGFloat, cancel: Bool = false) async {
        mouseEvent(.leftMouseDown, 55, 98)
        await wait(60)
        mouseEvent(.leftMouseDragged, 65, 108)
        await wait(60)
        mouseEvent(.leftMouseDragged, 140, toY)
        await wait(250)
        capture(toY == 98 ? "layout-swap" : "layout-preview")
        if cancel { key(53) }
        mouseEvent(.leftMouseUp, 140, toY)
        await wait(200)
    }
    await drag(toY: 98, cancel: true)
    check(first.editor.edit?.draft == saved, "escape cancels drag")
    await drag(toY: 98)
    check(first.editor.edit?.draft[1] == saved[0] && first.editor.edit?.draft[0] == saved[1], "native swap")
    key(6, .command, "z")
    check(first.editor.edit?.draft == saved, "keyboard undo")
    await drag(toY: 186)
    check(first.editor.edit?.draft[5] == saved[0], "native drag to hole")
    check(hooks.layout == saved, "draft is isolated")
    key(6, .command, "z")
    check(first.editor.edit?.draft == saved, "undo move")
    key(6, [.command, .shift], "z")
    check(first.editor.edit?.draft[5] == saved[0], "redo move")
    first.finishEditing(save: false)
    check(hooks.layout == saved, "cancel draft")
    first.beginEditing()
    await wait(300)
    func click(_ x: CGFloat, _ y: CGFloat) async {
        mouseEvent(.leftMouseDown, x, y)
        await wait(60)
        mouseEvent(.leftMouseUp, x, y)
        await wait(200)
    }
    await click(27, 69)
    check(first.editor.edit?.draft[0] == nil && hooks.layout == saved, "remove from tile in draft only")
    key(6, .command, "z")
    await wait(350)
    check(first.editor.edit?.draft == saved, "undo tile removal")
    await click(55, 98)
    capture("layout-selected")
    check(first.editor.selected == 0, "select hook")
    mouseEvent(.leftMouseDown, 88, 132)
    await wait(60)
    mouseEvent(.leftMouseDragged, 100, 140)
    await wait(60)
    mouseEvent(.leftMouseDragged, 170, 219)
    await wait(100)
    mouseEvent(.leftMouseUp, 170, 219)
    await wait(300)
    capture("layout-handle")
    check(first.editor.edit?.draft.size(at: 0) == .square, "resize using corner handle")
    key(6, .command, "z")
    await wait(550)
    view.layoutSubtreeIfNeeded()
    await click(55, 98)
    check(first.editor.selected == 0, "reselect after undo")
    await click(102, 273)
    capture("layout-wide")
    check(first.editor.edit?.draft.size(at: 0) == .wide, "resize from toolbar")
    mouseEvent(.leftMouseDown, 140, 98)
    await wait(60)
    mouseEvent(.leftMouseDragged, 150, 108)
    await wait(60)
    mouseEvent(.leftMouseDragged, 306, 186)
    await wait(100)
    mouseEvent(.leftMouseUp, 306, 186)
    await wait(200)
    check(first.editor.edit?.draft[6] == saved[0] && first.editor.edit?.draft.owner(at: 7) == 6, "drag from right half of wide hook")
    key(6, .command, "z")
    key(6, .command, "z")
    check(first.editor.edit?.draft == saved, "undo resize and displacement")
    first.editor.edit?.apply { $0.move(from: 0, to: 5) }
    first.editor.edit?.apply { $0.resize(at: 5, to: .wide) }
    await wait(300)
    await click(55, 98)
    capture("layout-library")
    check(first.editor.libraryOpen && first.editor.preferred == 0 && panel.frame.width == 604, "library at chosen slot")
    let appX: CGFloat = first.edge == .left ? 476 : 112
    await click(appX - 48, 167)
    check(first.editor.edit?.draft[0] == .translate, "add translation from library")
    key(6, .command, "z")
    // The app list moves down whenever a row of tools is added.
    func clickLibraryItem(_ hint: String) async {
        func find(_ root: NSView) -> HintRegion? {
            if let region = root as? HintRegion, region.text == hint { return region }
            for child in root.subviews {
                if let region = find(child) { return region }
            }
            return nil
        }
        guard let region = find(view) else { check(false, "missing library item " + hint); return }
        region.scrollToVisible(region.bounds)
        await wait(350)
        let point = CGPoint(x: region.bounds.midX, y: region.bounds.midY)
        check(region.window === panel && region.visibleRect.contains(point), "visible library item " + hint)
        let center = region.convert(point, to: nil)
        await click(center.x, panel.frame.height - center.y)
    }
    guard let sticky = saved[1], let notesURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Notes") else { exit(5) }
    await clickLibraryItem("选择" + sticky.appName + "的动作")
    await wait(200)
    capture("layout-actions")
    check(first.editor.edit?.draft[0] == nil, "expand app without adding a hook")
    await clickLibraryItem("添加" + Hook(sticky.url, action: .open).name)
    check(first.editor.edit?.draft[0]?.action == .open && first.editor.edit?.draft[0]?.url == saved[1]?.url,
          "add nested open Stickies action")
    key(6, .command, "z")
    await clickLibraryItem("选择" + Hook(notesURL).appName + "的动作")
    await wait(300)
    capture("notes-actions")
    await clickLibraryItem("添加" + Hook(notesURL, action: .newNote).name)
    check(first.editor.edit?.draft[0]?.action == .newNote, "add new note from library")
    key(6, .command, "z")
    key(53)
    check(!first.editor.libraryOpen && first.editor.active, "escape closes library")
    sample("after library")
    first.finishEditing(save: true)
    let reloaded = Hooks(UserDefaults(suiteName: "local.peggy.smoke")!)
    await wait(300)
    capture("layout-saved")
    check(reloaded.layout.size(at: 6) == .wide, "persist wide hook")
    let valid = reloaded.layout[0] == nil && reloaded.layout[5] == saved[0]
    first.beginEditing()
    first.editor.edit = LayoutEdit(saved)
    await wait(300)
    await click(100, 265)
    check(first.editor.edit?.draft.columns == 5, "widen board from toolbar")
    await click(200, 265)
    check(first.editor.edit?.draft.minimumRows == 2, "change board rows from toolbar")
    first.editor.setBoard(columns: 6, rows: 4)
    let finderWindow = Hook(saved[0]!.url, action: .newFinderWindow)
    let openSticky = Hook(saved[1]!.url, action: .open)
    first.editor.addHook(finderWindow, at: 6)
    first.editor.addHook(openSticky, at: 9)
    first.editor.resize(6, to: .square)
    await wait(450)
    capture("layout-expanded")
    check(panel.frame.width == 531 && panel.frame.height == 476, "expand board on both axes")
    first.finishEditing(save: true)
    let expanded = Hooks(UserDefaults(suiteName: "local.peggy.smoke")!)
    check(expanded.layout.columns == 6 && expanded.layout.minimumRows == 4 && expanded.layout.size(at: 6) == .square,
          "persist board and tile dimensions")
    check(expanded.layout[1]?.action == .newSticky && expanded.layout[9]?.action == .open &&
          expanded.layout[6]?.action == .newFinderWindow && expanded.layout[0]?.action == .open, "independent app actions")
    if Locale.preferredLanguages.first?.hasPrefix("zh-Hans") == true {
        check(expanded.layout[0]?.name == "访达" && expanded.layout[3]?.name == "计算器", "localized app names")
    }
    first.beginEditing()
    first.editor.edit = LayoutEdit(SlotLayout([]))
    first.finishEditing(save: true)
    await wait(300)
    check(panel.frame.height == 124, "empty board collapses")
    await click(180, 90)
    check(first.editor.libraryOpen && first.editor.active, "open library on empty board")
    await click(appX - 45, 90)
    await wait(300)
    check(first.editor.edit?.draft[0]?.isTodo == true && first.editor.edit?.draft.size(at: 0) == .large,
          "add 4x2 todo on empty board")
    first.finishEditing(save: true)
    check(Hooks(UserDefaults(suiteName: "local.peggy.smoke")!).layout[0]?.isTodo == true, "restore todo widget")
    first.beginEditing()
    first.editor.edit = LayoutEdit(saved)
    first.finishEditing(save: true)
    check(valid, "persist holes and moved hooks")
    first.hide(immediate: true)
    await checkShortcuts(first, hooks: hooks)
    sample("after shortcut settings")
    await wait(5000)
    sample("5s after editing")
    if ProcessInfo.processInfo.arguments.contains("--measure-idle") {
        await wait(55000)
        sample("60s after editing")
    }
    func captureBar(_ drawer: Drawer, _ name: String) {
        guard let content = drawer.bar?.contentView,
              let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { exit(9) }
        content.cacheDisplay(in: content.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
    check(hooks.quickItems.count == 4, "automatic quick selection")
    let testScreen = first.screen.frame
    let barTest = Drawer(screen: first.screen, edge: .right, hooks: hooks, neighbors: [])
    let outside = CGPoint(x: testScreen.midX, y: testScreen.midY)
    var cursor = CGPoint(x: testScreen.maxX - 1, y: testScreen.midY + 60)
    barTest.mouse = { cursor }
    barTest.applyMode(.quick)
    barTest.moved(cursor, enabled: true)
    await wait(60)
    check(barTest.bar == nil, "bar respects dwell delay")
    await wait(440)
    guard let bar = barTest.bar else { exit(8) }
    check(bar.isVisible && !bar.isKeyWindow && !barTest.expanded && bar.frame.width == 56 &&
          abs(bar.frame.midY - cursor.y) < 2, "vertical quick bar follows trigger without stealing focus")
    captureBar(barTest, "quick-right")
    cursor = outside
    barTest.moved(cursor, enabled: true)
    await wait(550)
    check(barTest.bar == nil, "temporary quick bar dismisses")
    let top = Drawer(screen: first.screen, edge: .top, hooks: hooks, neighbors: [])
    top.applyMode(.persistent)
    await wait(300)
    guard let strip = top.bar else { exit(8) }
    check(strip.frame.height == 56 && strip.frame.width == 272, "horizontal persistent bar")
    captureBar(top, "quick-top")
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: 27, y: 28), modifierFlags: [],
           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: strip.windowNumber,
           context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { strip.sendEvent(event) }
        await wait(100)
    }
    await wait(250)
    check(top.expanded && top.bar == nil && hooks.layout == saved, "dots open full board, layout intact")
    top.hide()
    await wait(350)
    check(!top.expanded && top.bar?.isVisible == true, "persistent bar returns on collapse")
    top.hide(immediate: true)
    settings.mode = .persistent
    hooks.setQuick(hooks.items[1], enabled: false)
    await wait(250)
    let persisted = Hooks(UserDefaults(suiteName: "local.peggy.smoke")!)
    check(persisted.quickItems.count == 3 && persisted.layout == saved, "quick selection independent of layout")
    for hook in hooks.items { hooks.setQuick(hook, enabled: false) }
    await wait(250)
    check(first.bar?.isVisible == true && first.bar?.frame.size == CGSize(width: 56, height: 96),
          "empty bar retains board and settings controls")
    hooks.useFirstFour()
    settings.mode = .quick
    check(first.bar == nil, "mode change dismisses persistent strip")
    sample("after quick bars")
    await checkBoardHeight()
    await checkTodos()
    sample("after todos")
    await checkClipboard(first, hooks: hooks)
    await checkScreenshot(first, hooks: hooks)
    await checkTranslation(hooks)
    settings.exclude("test.editor", name: "示例编辑器")
    settings.activate("test.editor")
    settings.pause(until: Date().addingTimeInterval(0.2))
    await wait(400)
    check(settings.manualUntil == nil && settings.paused, "application pause survives timer")
    settings.activate("test.other")
    check(!settings.paused, "resume after leaving excluded app")
    settings.pause(until: .distantFuture)
    settings.delay = 350
    settings.hideDelay = 600
    settings.clickSettings = true
    settings.showIcon = false
    let loaded = BoardSettings(UserDefaults(suiteName: "local.peggy.smoke")!)
    check(loaded.mode == .quick && loaded.paused && !loaded.showIcon && loaded.clickSettings && loaded.excluded["test.editor"] != nil,
          "restore manual pause, app rules and icon preferences")
    check(first.showDelay == 350 && first.hideDelay == 600 && loaded.delay == 350 && loaded.hideDelay == 600,
          "live and saved edge delays")
    first.show(manual: true)
    check(first.expanded, "manual board available while paused")
    first.hide(immediate: true)
    settings.pause(until: nil)
    guard let delegate = NSApp.delegate as? PeggyApp else { exit(6) }
    _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
    await wait(400)
    guard let window = NSApp.windows.first(where: { $0 is BoardSettingsWindow }) as? BoardSettingsWindow,
          let content = window.contentView else { exit(7) }
    check(window.isVisible, "reopen recovers settings with hidden icon")
    settings.showIcon = true
    settings.clickSettings = false
    await wait(400)
    if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
        content.cacheDisplay(in: content.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/settings.png"))
    }
    window.close()
    settings.exclude("test.editor", name: nil)
    settings.delay = 150
    settings.hideDelay = 400
    NSApp.terminate(nil)
}

@MainActor
private func checkShortcuts(_ drawer: Drawer, hooks: Hooks) async {
    func check(_ result: Bool, _ label: String) {
        print(result ? "PASS" : "FAIL", label)
        if !result { exit(1) }
    }
    let defaults = UserDefaults(suiteName: "local.peggy.smoke.shortcuts")!
    defaults.removeObject(forKey: "shortcuts.v1")
    let keys = HotKeys(defaults: defaults, hooks: hooks) {
        if drawer.expanded { drawer.hide(immediate: true) } else { drawer.show(manual: true) }
    }
    // Use a test combination, leaving the user's live Peggy bindings alone.
    for id in ShortcutBindings.presets.keys { keys.assign(nil, to: id) }
    keys.start()
    let window = BoardSettingsWindow(settings: BoardSettings(defaults), hooks: hooks, keys: keys)
    window.route.page = .keys
    window.orderFrontRegardless()
    func record(_ code: UInt16, flags: NSEvent.ModifierFlags = [.control, .option, .shift]) {
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) {
            window.sendEvent(event)
        }
    }
    keys.recording = "board"
    record(35)
    let key = Shortcut(35, Shortcut.control | Shortcut.option | Shortcut.shift)
    check(keys.bindings.values["board"] == key && keys.recording == nil, "record and register hotkey")
    keys.assign(Shortcut(17, Shortcut.control | Shortcut.option | Shortcut.shift), to: "translation")
    let combo = keys.bindings.values["translation"]
    hooks.setEnabled(.translation, false)
    keys.refreshAvailability()
    check(combo != nil && !keys.isRegistered("translation") && keys.bindings.values["translation"] == combo, "release hotkey and retain binding")
    hooks.setEnabled(.translation, true)
    keys.refreshAvailability()
    check(keys.isRegistered("translation"), "register hotkey again")
    keys.recording = "board"
    record(17)
    check(keys.feedback != nil && keys.bindings.values["board"] == key, "reject duplicate preset")
    record(53)
    check(keys.recording == nil && keys.feedback == nil, "cancel recording")
    try? await Task.sleep(for: .milliseconds(300))
    if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/shortcuts.png"))
    }
    // Deliver a release only to Peggy's Carbon handler, without injecting system keystrokes.
    func release() {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyReleased), GetCurrentEventTime(), 0, &event)
        guard let event else { exit(4) }
        defer { ReleaseEvent(event) }
        var id = EventHotKeyID(signature: 0x50656779, id: 1)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
    }
    var occupied: EventHotKeyRef?
    let status = RegisterEventHotKey(8, key.modifiers, EventHotKeyID(signature: 0x54657374, id: 42),
                                     GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &occupied)
    check(status == noErr, "reserve competing combination")
    keys.recording = "board"
    record(8)
    check(keys.feedback != nil && keys.bindings.values["board"] == key, "registration failure keeps original key")
    if let occupied { UnregisterEventHotKey(occupied) }
    record(53)
    keys.recording = "translation"
    release()
    check(!drawer.expanded && keys.feedback != nil, "recording suppresses registered action")
    record(53)
    release()
    check(drawer.expanded, "hotkey opens board")
    release()
    check(!drawer.expanded, "hotkey closes board")
    keys.assign(nil, to: "board")
    release()
    check(!drawer.expanded, "cleared hotkey ignores stale event")
    let restored = HotKeys(defaults: defaults, hooks: hooks) {}
    check(restored.bindings.values["board"] == nil, "cleared hotkey stays cleared")
    let path = hooks.items[0].url.path
    keys.assign(key, to: path)
    check(keys.bindings.values[path] == key, "reuse released key for hook")
    keys.stop()
    window.close()
    defaults.removeObject(forKey: "shortcuts.v1")
}
