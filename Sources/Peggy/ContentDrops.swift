import SwiftUI
import UniformTypeIdentifiers
import ImageIO

enum DroppedImage: Transferable {
    case file(URL)
    case bytes(Data)

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .fileURL) { data in
            guard let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            return Self.file(url)
        }
        DataRepresentation(importedContentType: .image) { Self.bytes($0) }
    }

    func source() -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        switch self {
        case .file(let url): return url.isFileURL ? CGImageSourceCreateWithURL(url as CFURL, options) : nil
        case .bytes(let data): return CGImageSourceCreateWithData(data as CFData, options)
        }
    }

    func preview(maxPixelSize: Int = 6000) throws -> CGImage {
        guard let source = source(), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
}

extension Hooks {
    func dropImages(_ images: [DroppedImage], on hook: Hook) -> Bool {
        guard !images.isEmpty, allows(hook.id) else { return false }
        if hook == .canvas {
            guard !canvas.importing else { return false }
            canvas.open()
            canvas.importImages(images)
        } else if images.count == 1, hook.shotAction?.isOCR == true {
            screenshot.reader.readDrop(images[0])
        } else if images.count == 1, hook == .qr || hook.shotAction == .scanQR {
            screenshot.qr.readDrop(images[0])
        } else { return false }
        return true
    }

    func dropText(_ parts: [String], on hook: Hook) -> Bool {
        let text = parts.joined(separator: "\n")
        guard allows(hook.id), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if hook == .json { send(text, to: .json, from: "拖放") }
        else if hook == .diff { send(text, to: .compare, from: "拖放") }
        else if hook == .scratch { send(text, to: .draft, from: "拖放") }
        else if hook.isTranslation { send(text, to: .translate, from: "拖放") }
        else { return false }
        return true
    }
}

struct HookDrop: ViewModifier {
    let hook: Hook
    let hooks: Hooks
    @State private var targeted = false

    @ViewBuilder func body(content: Content) -> some View {
        let tile = content.overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.peggyAccent, lineWidth: 2)
                    .background(Color.peggyAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .allowsHitTesting(false)
            }
        }
        if hook == .canvas || hook.shotAction?.isOCR == true || hook == .qr || hook.shotAction == .scanQR {
            tile.dropDestination(for: DroppedImage.self) { items, _ in
                hooks.dropImages(items, on: hook)
            } isTargeted: { targeted = $0 }
        } else if hook == .scratch || hook == .diff || hook == .json || hook.isTranslation {
            tile.dropDestination(for: String.self) { parts, _ in
                hooks.dropText(parts, on: hook)
            } isTargeted: { targeted = $0 }
        } else { content }
    }
}
