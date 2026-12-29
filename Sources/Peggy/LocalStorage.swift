import Foundation

enum LocalStorage {
    static let root = ProcessInfo.processInfo.arguments.contains("--smoke-test")
        ? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        : URL.applicationSupportDirectory.appending(path: "Peggy")

    static func regular(_ url: URL) -> Bool {
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return v.isRegularFile == true && v.isSymbolicLink == false
    }

    static func directory(_ url: URL) -> Bool {
        guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return v.isDirectory == true && v.isSymbolicLink == false
    }

    static func disposable(_ file: URL, in folder: URL) -> Bool {
        let dir = file.deletingLastPathComponent()
        let id = dir.lastPathComponent
        guard dir.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path, UUID(uuidString: id) != nil,
              directory(folder.deletingLastPathComponent()), directory(folder), directory(dir), regular(file),
              let date = try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate,
              date.timeIntervalSinceNow < -86400 else { return false }
        let suffix = "-" + id.prefix(6)
        return ["网页链接.webloc", "图片.png", "图片.tiff", "文字.txt"].contains {
            $0.replacingOccurrences(of: ".", with: suffix + ".") == file.lastPathComponent
        }
    }

    static func children(_ folder: URL) -> [URL] {
        guard directory(folder) else { return [] }
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    static func expired(in folder: URL) -> [URL] {
        children(folder).filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .flatMap(children).filter { disposable($0, in: folder) }
    }

    static func bytes(_ files: [URL]) -> Int {
        files.filter(regular).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    struct Usage {
        var clips = 0, board = 0, shelf = 0
        var candidates: [URL] = []
    }

    static func scan(_ base: URL) -> Usage {
        guard directory(base) else { return Usage() }
        let shelf = base.appending(path: "Shelf")
        return Usage(clips: bytes(children(base.appending(path: "Clipboard"))),
                     board: bytes(children(base.appending(path: "Board"))),
                     shelf: bytes(children(shelf).filter { UUID(uuidString: $0.lastPathComponent) != nil }.flatMap(children)),
                     candidates: expired(in: shelf))
    }
}
