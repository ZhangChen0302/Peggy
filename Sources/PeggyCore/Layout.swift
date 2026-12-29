public struct TileSize: Hashable, Codable {
    public let columns: Int
    public let rows: Int
    public static let maxRows = 32

    public init(columns: Int, rows: Int) {
        self.columns = min(8, max(1, columns))
        self.rows = min(Self.maxRows, max(1, rows))
    }

    public static let single = Self(columns: 1, rows: 1)
    public static let wide = Self(columns: 2, rows: 1)
    public static let tall = Self(columns: 1, rows: 2)
    public static let long = Self(columns: 3, rows: 1)
    public static let square = Self(columns: 2, rows: 2)
    public static let large = Self(columns: 4, rows: 2)

    // Keep the original names in existing layouts and preference backups.
    private static let legacy: [String: Self] = [
        "single": .single, "wide": .wide, "tall": .tall,
        "long": .long, "square": .square, "large": .large
    ]

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        if let preset = Self.legacy[value] { self = preset; return }
        let parts = value.split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]),
              (1...8).contains(w), (1...Self.maxRows).contains(h) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid tile size")
        }
        self.init(columns: w, rows: h)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Self.legacy.first { $0.value == self }?.key ?? "\(columns)x\(rows)")
    }

    fileprivate func constrained(to width: Int) -> Self {
        Self(columns: min(columns, width), rows: rows)
    }

    fileprivate func fits(at anchor: Int, width: Int) -> Bool {
        anchor >= 0 && anchor % width + columns <= width
    }

    fileprivate func cells(at anchor: Int, width: Int) -> [Int] {
        (0..<rows).flatMap { row in
            (0..<columns).map { anchor + row * width + $0 }
        }
    }
}

/// Items live at their top-left index. The other occupied cells contain nil in
/// slots and point to the anchor in owners. Unoccupied cells stay where they are.
public struct SlotLayout<Item: Equatable>: Equatable {
    public private(set) var slots: [Item?]
    public private(set) var sizes: [Int: TileSize] = [:]
    public private(set) var columns: Int
    public private(set) var minimumRows: Int
    private var owners: [Int: Int] = [:]

    public init(_ slots: [Item?], sizes: [Int: TileSize] = [:], columns: Int = 4, minimumRows: Int = 0) {
        self.columns = min(8, max(4, columns))
        self.minimumRows = min(6, max(0, minimumRows))
        self.slots = slots
        // Reserve all anchors first. Invalid size metadata must never erase an item.
        for index in slots.indices where slots[index] != nil {
            owners[index] = index
        }
        for index in sizes.keys.sorted() {
            guard let size = sizes[index], size != .single, let item = self[index],
                  size.fits(at: index, width: self.columns), size.cells(at: index, width: self.columns).allSatisfy({ $0 == index || owners[$0] == nil })
            else { continue }
            place(item, size: size, at: index)
        }
        trim()
    }

    private mutating func trim() {
        while !slots.isEmpty && owners[slots.count - 1] == nil { slots.removeLast() }
    }

    public func rows(editing: Bool) -> Int {
        let occupiedRows = (slots.count + columns - 1) / columns
        return max(minimumRows, occupiedRows + (editing ? 1 : 0))
    }

    public mutating func setBoard(columns: Int, minimumRows: Int) {
        var next = Self([], columns: columns, minimumRows: minimumRows)
        guard self.columns != next.columns else {
            self.minimumRows = next.minimumRows
            return
        }
        // Keep every tile that still fits at its original (row, column).
        // Overflow must not displace any of these, including tiles on later rows.
        var overflow: [(Int, Item, TileSize)] = []
        for (index, entry) in slots.enumerated() {
            guard let item = entry else { continue }
            let row = index / self.columns, column = index % self.columns
            let size = size(at: index).constrained(to: next.columns)
            let lastColumn = next.columns - size.columns
            if column <= lastColumn {
                next.place(item, size: size, at: row * next.columns + column)
            } else {
                overflow.append((row * next.columns + lastColumn, item, size))
            }
        }
        for (target, item, size) in overflow {
            next.place(item, size: size, at: next.nearestVacancy(to: target, for: size))
        }
        self = next
    }

    public subscript(index: Int) -> Item? {
        slots.indices.contains(index) ? slots[index] : nil
    }

    public func owner(at index: Int) -> Int? { owners[index] }

    public func size(at index: Int) -> TileSize {
        owners[index].flatMap { sizes[$0] } ?? .single
    }

    private func available(_ index: Int, for size: TileSize) -> Bool {
        size.fits(at: index, width: self.columns) && size.cells(at: index, width: self.columns).allSatisfy { owners[$0] == nil }
    }

    public mutating func insert(_ items: [Item], at preferred: Int? = nil, size: TileSize = .single) {
        let size = size.constrained(to: columns)
        var target = preferred
        var next = 0
        for item in items where !slots.contains(item) {
            if let index = target, (0..<(rows(editing: true) * columns)).contains(index), available(index, for: size) {
                place(item, size: size, at: index)
            } else {
                while !available(next, for: size) { next += 1 }
                place(item, size: size, at: next)
            }
            target = nil
        }
    }

    private mutating func place(_ item: Item, size: TileSize, at index: Int) {
        let end = index + columns * (size.rows - 1) + size.columns
        if end > slots.count {
            slots.append(contentsOf: repeatElement(nil, count: end - slots.count))
        }
        slots[index] = item
        if size != .single { sizes[index] = size }
        for cell in size.cells(at: index, width: self.columns) { owners[cell] = index }
    }

    private mutating func clear(_ anchor: Int) {
        let size = sizes.removeValue(forKey: anchor) ?? .single
        for cell in size.cells(at: anchor, width: self.columns) { owners[cell] = nil }
        slots[anchor] = nil
    }

    public mutating func remove(at index: Int) {
        guard let anchor = owners[index] else { return }
        clear(anchor)
        trim()
    }

    public mutating func move(from: Int, to: Int) {
        guard let anchor = owners[from], anchor != to, (0..<(rows(editing: true) * columns)).contains(to) else { return }
        relocate(anchor, to: to, size: size(at: anchor))
    }

    public mutating func resize(at index: Int, to size: TileSize) {
        let size = size.constrained(to: columns)
        guard let anchor = owners[index], size != self.size(at: anchor) else { return }
        relocate(anchor, to: anchor, size: size)
    }

    /// Resize from the top-left, shifting left only enough to clear the right edge.
    @discardableResult
    public mutating func resizeFitting(at index: Int, to size: TileSize) -> Int? {
        guard let anchor = owners[index] else { return nil }
        let size = size.constrained(to: columns)
        guard size != self.size(at: anchor) else { return anchor }
        let target = anchor - max(0, anchor % columns + size.columns - columns)
        relocate(anchor, to: target, size: size)
        return target
    }

    private mutating func relocate(_ anchor: Int, to target: Int, size: TileSize) {
        guard let item = self[anchor], size.fits(at: target, width: self.columns) else { return }
        if anchor != target, size == self.size(at: anchor), let other = self[target], size == self.size(at: target) {
            slots[anchor] = other
            slots[target] = item
            return
        }

        clear(anchor)
        // Only directly intersected tiles yield. Larger footprints get first pick;
        // break ties by index so previews and commits always agree.
        let conflicts = Set(size.cells(at: target, width: self.columns).compactMap { owners[$0] }).sorted { lhs, rhs in
            let a = self.size(at: lhs), b = self.size(at: rhs)
            let areaA = a.columns * a.rows, areaB = b.columns * b.rows
            return areaA == areaB ? lhs < rhs : areaA > areaB
        }
        let displaced = conflicts.compactMap { index -> (Int, Item, TileSize)? in
            self[index].map { (index, $0, self.size(at: index)) }
        }
        for index in conflicts { clear(index) }
        place(item, size: size, at: target)
        for (index, neighbor, footprint) in displaced {
            let next = nearestVacancy(to: index, for: footprint)
            place(neighbor, size: footprint, at: next)
        }
        trim()
    }

    // Search outward by Manhattan distance, never beyond the first free row.
    private func nearestVacancy(to index: Int, for size: TileSize) -> Int {
        let row = index / columns, column = index % columns
        let bottom = rows(editing: false)
        guard row < bottom else { return index }
        var best = bottom * columns + column
        var distance = bottom - row + 1
        for delta in 0...(bottom - row) {
            if delta >= distance { break }
            for y in [row + delta, row - delta] where y >= 0 && y < bottom {
                for x in 0...(columns - size.columns) {
                    let candidate = y * columns + x
                    let cost = delta + abs(x - column)
                    if cost < distance && available(candidate, for: size) {
                        best = candidate
                        distance = cost
                    }
                }
                if delta == 0 { break }
            }
        }
        return best
    }
}

public struct LayoutEdit<Item: Equatable> {
    public private(set) var draft: SlotLayout<Item>
    private var past: [SlotLayout<Item>] = []
    private var future: [SlotLayout<Item>] = []

    public init(_ layout: SlotLayout<Item>) { draft = layout }
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public mutating func apply(_ change: (inout SlotLayout<Item>) -> Void) {
        let previous = draft
        change(&draft)
        guard draft != previous else { return }
        past.append(previous)
        if past.count > 50 { past.removeFirst() }
        future.removeAll()
    }

    public mutating func undo() {
        guard let prior = past.popLast() else { return }
        future.append(draft)
        draft = prior
    }

    public mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(draft)
        draft = next
    }
}
