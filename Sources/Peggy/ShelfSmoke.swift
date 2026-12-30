import AppKit
import PeggyCore

@MainActor
func checkShelf(_ drawer: Drawer, hooks: Hooks) async {
    func check(_ condition: Bool, _ name: String) {
        print(condition ? "PASS" : "FAIL", name)
        if !condition { exit(1) }
    }
    func capture(_ panel: NSPanel?, _ name: String) async {
        try? await Task.sleep(for: .milliseconds(320))
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:]).map { try $0.write(to: URL(fileURLWithPath: ".build/shelf-" + name + ".png")) }
    }
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let pref = UserDefaults(suiteName: "local.peggy.smoke")!
    pref.set(false, forKey: "shelf.restore")
    let shelf = hooks.shelf
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally(); try? fm.removeItem(at: base) }
    check(shelf.trays.count == 1 && shelf.current.entries.isEmpty, "single empty tray")
    check(Hook.restore("shelf") == .shelf && ShortcutBindings.presets["shelf"]?.title == "⌃⌥F", "shelf hook and shortcut")
    let a = base.appendingPathComponent("方案/需求说明.txt")
    let b = base.appendingPathComponent("评审/需求说明.txt")
    let c = base.appendingPathComponent("资料/设计素材", isDirectory: true)
    do {
        for url in [a.deletingLastPathComponent(), b.deletingLastPathComponent(), c] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try Data("A".utf8).write(to: a)
        try Data("B".utf8).write(to: b)
        try Data("C".utf8).write(to: c.appendingPathComponent("图标.txt"))
        pb.writeObjects([a,b,c].map { $0 as NSURL })
        check(shelf.ingest(pb), "receive files and folder")
        shelf.add([a])
        check(shelf.current.entries.count == 3, "deduplicate by path not name")
        shelf.trays[0].name = "工作资料"
        let tray = shelf.current
        for entry in tray.entries.prefix(2) {
            shelf.inspect(entry)
            await Task.yield()
            let previews = NSApp.windows.filter { $0.isVisible && $0.peggyLabel == "文件预览" }
            check(previews.count == 1 && previews.first?.title == entry.url.lastPathComponent, "open and replace Quick Look preview")
        }
        NSApp.windows.first { $0.isVisible && $0.peggyLabel == "文件预览" }?.close()
        shelf.selected = [tray.entries[0].id]
        check(shelf.chosen.map(\.url) == [a], "share selected file only")
        shelf.selected.removeAll()
        check(shelf.chosen.count == 3, "share whole tray without selection")
        shelf.newTray()
        shelf.trays[1].name = "图片"
        shelf.add([a])
        check(shelf.current.entries.count == 1, "independent tray")
        shelf.active = 0
        shelf.restore = true
        let restored = FileShelf(pref, directory: base.appendingPathComponent("test"))
        check(restored.trays.count == 2 && restored.current.entries.count == 3, "optional restart recovery")
        let damagedShelfName = "local.peggy.smoke.shelf." + UUID().uuidString
        let damaged = UserDefaults(suiteName: damagedShelfName)!
        defer { damaged.removePersistentDomain(forName: damagedShelfName) }
        let raw = Data("bad data".utf8)
        damaged.set(true, forKey: "shelf.restore")
        damaged.set(raw, forKey: "shelf.trays")
        let folder = base.appendingPathComponent("recovery")
        let damagedShelf = FileShelf(damaged, directory: folder)
        damagedShelf.add([a])
        check(damagedShelf.recoveryIssue && damaged.data(forKey: "shelf.trays") == raw, "corrupt shelf retained after edit")
        let reopened = FileShelf(damaged, directory: folder)
        check(reopened.current.entries.first?.url == a && reopened.unused([b]).isEmpty, "new shelf saved separately and cleanup suspended")
        let mixed = NSPasteboard.withUniqueName()
        defer { mixed.releaseGlobally() }
        let text = NSPasteboardItem(), unsupported = NSPasteboardItem()
        text.setString("demo", forType: .string)
        unsupported.setData(Data([1]), forType: .init("local.peggy.unsupported"))
        check(mixed.writeObjects([text, b as NSURL, unsupported]), "mixed drag fixture")
        check(!damagedShelf.ingest(mixed) && damagedShelf.current.entries.count == 1 && fm.fileExists(atPath: b.path),
              "rejected mixed drop preserves source and existing entries")
        check(try fm.contentsOfDirectory(atPath: folder.path).isEmpty, "mixed drop rolls back all temporary files and directories")
        mixed.clearContents()
        mixed.setString("demo", forType: .string)
        check(!damagedShelf.ingest(mixed, to: UUID()), "reject missing destination")
        check(try fm.contentsOfDirectory(atPath: folder.path).isEmpty, "missing destination creates no files")
        shelf.restore = false
        check(pref.data(forKey: "shelf.trays") == nil, "forget references when disabled")
        shelf.open()
        await capture(shelf.panel, "window")
        func ports(_ view: NSView) -> [ShelfPort.Port] {
            if let port = view as? ShelfPort.Port { return [port] }
            return view.subviews.flatMap(ports)
        }
        let listPorts = ports(shelf.panel!.contentView!)
        check(listPorts.contains { $0.config.items.count == 3 }, "batch drag surface")
        check(listPorts.filter { $0.config.items.count == 1 }.count == 3, "individual drag surfaces")
        shelf.panel?.close()
        shelf.open()
        check(shelf.trays.count == 2 && shelf.current.entries.count == 3 && shelf.panel?.isVisible == true, "reopen keeps unsaved trays")
        shelf.panel?.close()
        shelf.edge = true
        check(shelf.dragged(drawer.screen.visibleFrame.origin, atEdge: true, board: pb), "drag at enabled edge opens strip")
        await capture(shelf.strip, "floating")
        shelf.strip?.close()
        shelf.edge = false
        shelf.shake = true
        let center = CGPoint(x: drawer.screen.visibleFrame.midX, y: drawer.screen.visibleFrame.midY)
        check(!shelf.dragged(center, atEdge: true, board: pb), "disabled edge")
        for x in [60.0,-60,60,-60,60] { _ = shelf.dragged(CGPoint(x: center.x + x, y: center.y), atEdge: false, board: pb) }
        check(shelf.strip != nil, "shake opens compact shelf")
        shelf.strip?.close()
        shelf.shake = false
        shelf.edge = true
        drawer.show()
        drawer.setPinned(true)
        drawer.beginEditing()
        drawer.editor.edit = LayoutEdit(SlotLayout([]))
        drawer.editor.openLibrary(at: 0)
        await capture(drawer.panel, "library")
        guard let panel = drawer.panel else { exit(2) }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let point = CGPoint(x: drawer.edge == .left ? 472 : 100, y: panel.frame.height - 274)
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            try? await Task.sleep(for: .milliseconds(150))
        }
        check(drawer.editor.edit?.draft[0] == .shelf, "attach shelf from library")
        drawer.finishEditing(save: true)
        await capture(drawer.panel, "board")
        check(ports(panel.contentView!).filter { $0.config.items.count > 0 }.count == 2, "two independently targeted pockets")
        drawer.hide(immediate: true)
        let ids: Set<UUID> = [tray.entries[0].id]
        for operation: NSDragOperation in [[], .generic, .move] { shelf.finishDrag(ids, tray: tray.id, operation: operation) }
        check(shelf.current.entries.count == 3, "cancel and unknown keep references")
        shelf.trays[0].keep = true
        shelf.finishDrag(ids, tray: tray.id, operation: .copy)
        check(shelf.current.entries.count == 3, "retain mode")
        shelf.trays[0].keep = false
        shelf.active = 1
        shelf.finishDrag(ids, tray: tray.id, operation: .copy)
        check(shelf.trays[0].entries.count == 2 && shelf.current.entries.count == 1, "only remove accepted subset from originating tray")
        let zip = base.appendingPathComponent("测试.zip")
        try ShelfArchive.pack([a,b,c], to: zip)
        let dest = base.appendingPathComponent("output")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x","-k",zip.path,dest.path]
        try process.run()
        process.waitUntilExit()
        for (path, value) in [("需求说明.txt","A"),("需求说明 (2).txt","B"),("设计素材/图标.txt","C")] {
            check((try? String(contentsOf: dest.appendingPathComponent(path))) == value, "ZIP " + path)
        }
        shelf.remove(Set(shelf.current.entries.map(\.id)), from: shelf.current.id)
        check((try? String(contentsOf: a)) == "A" && shelf.current.entries.isEmpty, "clear preserves originals")
        let isolated = FileShelf(pref, directory: base.appendingPathComponent("attachments"))
        pb.clearContents()
        pb.setString("示例文本", forType: .string)
        check(isolated.ingest(pb) && (try? String(contentsOf: isolated.current.entries[0].url)) == "示例文本", "text snapshot")
        pb.clearContents()
        pb.setString("https://example.org", forType: .URL)
        check(isolated.ingest(pb) && isolated.current.entries.last?.url.pathExtension == "webloc", "web link snapshot")
        let ctx = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 80,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let sample = ctx.makeImage()!
        let backup = hooks.screenshot.shelve
        hooks.screenshot.shelve = { isolated.receive($0) }
        hooks.screenshot.present(sample, screen: drawer.screen, initial: CGRect(x: 0, y: 0, width: 400, height: 400))
        hooks.screenshot.canvas?.complete(.shelf)
        hooks.screenshot.shelve = backup
        check(!hooks.screenshot.active && isolated.current.entries.last?.url.pathExtension == "png" && isolated.current.entries.last?.available == true, "screenshot survives editor close")
        isolated.panel?.close()
        isolated.add([base.appendingPathComponent("missing")])
        check(!isolated.valid(isolated.chosen), "block incomplete batch")
        shelf.add((0..<100).map { base.appendingPathComponent(String($0)) })
        check(shelf.current.entries.count == 100, "100 item references")
    } catch { print("FAIL", error); exit(1) }
}
