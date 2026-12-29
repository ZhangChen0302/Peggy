import AppKit
import PeggyCore

@MainActor
enum SelectionCopy {
    private static var copying = false
    static func read(pid: pid_t, store: ClipStore, source: String) async -> String? {
        guard !copying, AXIsProcessTrusted(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: false) else { return nil }
        copying = true
        defer { copying = false }
        return await capture(store: store, source: source) {
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(pid)
            up.postToPid(pid)
        }
    }

    static func capture(store: ClipStore, source: String, send: () -> Void) async -> String? {
        let board = store.board
        let before = board.changeCount
        var policy = store.policy
        policy.recording = true
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny { return nil }
        guard let items = board.pasteboardItems,
              policy.allows(source: source, types: Set(items.flatMap { $0.types.map(\.rawValue) })) else { return nil }
        var backup: [NSPasteboardItem] = []
        var bytes = 0
        for item in items {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard ![.png, .tiff, .fileURL, .pdf].contains(type), let data = item.data(forType: type) else { return nil }
                bytes += data.count
                guard bytes <= 2_000_000, copy.setData(data, forType: type) else { return nil }
            }
            backup.append(copy)
        }
        guard board.changeCount == before, !Task.isCancelled else { return nil }
        store.capturePending()
        guard board.changeCount == before else { return nil }
        store.copyingSelection = true
        defer { store.copyingSelection = false }
        send()
        // Finish restoration even if the user dismisses the query mid-copy.
        for _ in 0..<20 {
            await Task.detached { try? await Task.sleep(for: .milliseconds(18)) }.value
            if board.changeCount != before { break }
        }
        let changed = board.changeCount
        guard changed != before, let copied = board.pasteboardItems, copied.count == 1,
              policy.allows(source: source, types: Set(copied[0].types.map(\.rawValue))),
              copied[0].string(forType: .init("org.nspasteboard.source")).map({ $0 == source }) ?? true,
              let value = copied[0].string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              board.changeCount == changed else { return nil }
        board.clearContents()
        if !backup.isEmpty { board.writeObjects(backup) }
        store.skipSelectionChange()
        return !value.isEmpty && value.utf16.count <= 12000 ? value : nil
    }
}
