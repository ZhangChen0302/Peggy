import Foundation
import PeggyCore

struct BackupError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct SettingsBackup: Codable {
    struct Tile: Codable {
        let index: Int
        let action: String
        let size: TileSize
    }
    let appearance: Look?
    let version: Int
    let edge: String?
    let mode: String
    let delay, hideDelay, columns, rows: Int
    let tiles: [Tile]
    let quick: Set<String>?
    let shortcuts: [String: Shortcut]

    @MainActor init(_ hooks: Hooks, _ settings: BoardSettings, _ keys: HotKeys) {
        appearance = Appearance.saved(hooks.defaults)
        version = 1
        edge = settings.edge?.rawValue
        mode = settings.mode.rawValue
        delay = settings.delay
        hideDelay = settings.hideDelay
        let board = hooks.layout
        columns = board.columns
        rows = board.minimumRows
        tiles = board.slots.indices.compactMap { i in
            guard let hook = board[i], Peg.owner(hook.id) != nil else { return nil }
            return Tile(index: i, action: hook.id, size: board.size(at: i))
        }
        quick = hooks.quickIDs?.intersection(tiles.map(\.action))
        shortcuts = keys.bindings.values.filter { HotKeys.actions.contains($0.key) }
    }

    static func read(_ url: URL) throws -> Self {
        guard LocalStorage.regular(url) else { throw BackupError("请选择普通 JSON 文件") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 65537) ?? Data()
        guard data.count <= 65536 else { throw BackupError("配置文件超过 64 KB") }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    @MainActor func preview(_ hooks: Hooks, _ keys: HotKeys) throws -> SlotLayout<Hook> {
        guard hooks.editor == nil else { throw BackupError("请先结束洞洞板编辑") }
        guard appearance?.valid != false, version == 1, BoardMode(rawValue: mode) != nil,
              edge.map({ PeggyCore.Edge(rawValue: $0) != nil }) ?? true,
              (50...1000).contains(delay), (100...2000).contains(hideDelay),
              (4...8).contains(columns), (0...6).contains(rows),
              tiles.allSatisfy({ (0..<1024).contains($0.index) }),
              quick?.isSubset(of: tiles.map(\.action)) ?? true else { throw BackupError("不支持该版本或布局参数无效") }
        try keys.validateImport(shortcuts)
        var local = hooks.layout
        for i in local.slots.indices where local[i].map({ Peg.owner($0.id) != nil }) == true {
            local.remove(at: i)
        }
        local.setBoard(columns: columns, minimumRows: rows)
        var slots = local.slots
        var sizes = local.sizes
        for tile in tiles {
            guard Peg.owner(tile.action) != nil, let hook = Hook.restore(tile.action) else { throw BackupError("包含未知挂件") }
            if tile.index >= slots.count { slots += Array(repeating: nil, count: tile.index + 1 - slots.count) }
            guard slots[tile.index] == nil else { throw BackupError("挂件位置与本机挂钩冲突") }
            slots[tile.index] = hook
            if tile.size != .single { sizes[tile.index] = tile.size }
        }
        let board = SlotLayout(slots, sizes: sizes, columns: columns, minimumRows: rows)
        guard board.sizes == sizes else { throw BackupError("挂件重叠或超出板面") }
        return board
    }

    @MainActor func apply(_ hooks: Hooks, _ settings: BoardSettings, _ keys: HotKeys, previous: URL) throws {
        let layout = try preview(hooks, keys)
        let old = SettingsBackup(hooks, settings, keys)
        let custom = (hooks.quickIDs ?? Set(hooks.quickItems.map(\.id))).filter { Peg.owner($0) == nil }
        try keys.importBindings(shortcuts) {
            try JSONEncoder().encode(old).write(to: previous, options: .atomic)
        }
        if let appearance { Appearance.shared.look = appearance }
        hooks.save(layout)
        hooks.restoreQuick(quick?.union(custom))
        settings.delay = delay
        settings.hideDelay = hideDelay
        settings.mode = BoardMode(rawValue: mode)!
        settings.edge = edge.flatMap(PeggyCore.Edge.init(rawValue:))
    }
}
