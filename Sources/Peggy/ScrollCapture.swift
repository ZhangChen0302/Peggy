import AppKit
import ScreenCaptureKit
import CoreImage

// Decouple acquisition from matching. Materialize frames so the compositor can
// recycle its surfaces even while the previous successful frame is retained.
private final class ScrollFrames: NSObject, SCStreamOutput, SCStreamDelegate {
    let feed = AsyncThrowingStream<CGImage, Error>.makeStream(bufferingPolicy: .bufferingNewest(3))
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        feed.continuation.finish(throwing: error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let buffer = sample.imageBuffer,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = info.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
        let source = CIImage(cvPixelBuffer: buffer)
        if let image = context.createCGImage(source, from: source.extent, format: .RGBA8, colorSpace: space, deferred: false) {
            feed.continuation.yield(image)
        }
    }
}

// Top-to-bottom, horizontally downsampled rows. Preserve vertical pixel precision.
struct ScrollRows {
    let height: Int
    private let samples: [UInt8]
    private static let width = 48
    init?(_ image: CGImage) {
        let w = Self.width
        height = image.height
        guard height >= 120, let ctx = CGContext(data: nil, width: w, height: height, bitsPerComponent: 8,
            bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: height))
        guard let data = ctx.data else { return nil }
        samples = withExtendedLifetime(ctx) {
            Array(UnsafeRawBufferPointer(start: data, count: w * image.height))
        }
    }

    func shift(to next: Self) -> Int? {
        guard height == next.height else { return nil }
        if samples == next.samples { return 0 }
        // Compare the scrolling body first, excluding sticky navigation and footers.
        return match(next, margin: height / 8) ?? match(next, margin: 2)
            ?? match(next, margin: height / 5, robust: true)
    }

    private func match(_ next: Self, margin: Int, robust: Bool = false) -> Int? {
        let w = Self.width
        func error(_ offset: Int, stride step: Int) -> Double {
            // A changing sidebar or spinner should not outweigh a stable text column.
            if robust {
                var columns = [Int](repeating: 0, count: w - 4)
                var rows = 0
                for y in stride(from: margin, to: height - offset - margin, by: step) {
                    for x in 2..<(w - 2) {
                        columns[x - 2] += abs(Int(samples[(y + offset) * w + x]) - Int(next.samples[y * w + x]))
                    }
                    rows += 1
                }
                let kept = columns.sorted().dropLast(8)
                return Double(kept.reduce(0, +)) / Double(rows * kept.count)
            }
            var sum = 0, count = 0
            for y in stride(from: margin, to: height - offset - margin, by: step) {
                for x in 2..<(w - 2) {
                    sum += abs(Int(samples[(y + offset) * w + x]) - Int(next.samples[y * w + x]))
                    count += 1
                }
            }
            return Double(sum) / Double(count)
        }
        var scores = [Double]()
        for dy in 0...min(height * 7 / 8, height - 2 * margin - 48) {
            scores.append(error(dy, stride: max(1, (height - dy - 2 * margin) / 64)))
        }
        guard let best = scores.indices.min(by: { scores[$0] < scores[$1] }), scores[best] < 3 else { return nil }
        if best == 0 { return robust ? nil : 0 }
        // Do not attach a fast jump merely because both overlap regions are blank.
        var evidence = 0
        for y in (margin + 1)..<(height - best - margin) {
            for x in 2..<(w - 2) {
                let i = y * w + x
                let j = i + best * w
                let edge = Int(next.samples[i]) - Int(next.samples[i - w])
                if abs(edge) > 8 && abs(edge - Int(samples[j]) + Int(samples[j - w])) < 5 { evidence += 1 }
            }
            if evidence >= 12 { break }
        }
        guard evidence >= 12 else { return nil }
        let full = error(best, stride: 1)
        guard full < 3 else { return nil }
        // Reject repeated list rows and near-empty matches instead of guessing a seam.
        for i in scores.indices where abs(i - best) > 2 && scores[i] <= scores[best] + 0.65 {
            if error(i, stride: 1) <= full + 0.35 { return nil }
        }
        return best
    }
}

struct ScrollStrip {
    private var pieces: [CGImage]
    private var last: CGImage
    private var consumed = 0
    private(set) var height: Int
    let width: Int
    init(_ image: CGImage) {
        pieces = []
        last = image
        width = image.width
        height = image.height
    }
    mutating func append(_ image: CGImage, shift: Int) -> Bool {
        guard shift > 0, image.height == last.height, shift < image.height, width == image.width,
              height + shift <= 30000, (height + shift) * width <= 20_000_000 else { return false }
        // Cut halfway through the overlap. Only keep the unfinished tail in a full frame.
        let nextStart = (image.height - shift) / 2
        let cut = shift + nextStart
        guard let part = bitmap(cut - consumed) else { return false }
        part.draw(last, in: CGRect(x: 0, y: cut - image.height, width: width, height: image.height))
        guard let slice = part.makeImage() else { return false }
        consumed = nextStart
        last = image
        pieces.append(slice)
        height += shift
        return true
    }
    private func bitmap(_ h: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    func result(maxWidth: Int? = nil) -> CGImage? {
        let w = min(width, maxWidth ?? width)
        let h = max(1, height * w / width)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if w != width {
            ctx.interpolationQuality = .low
            ctx.scaleBy(x: CGFloat(w) / CGFloat(width), y: CGFloat(h) / CGFloat(height))
        }
        var y = height
        for piece in pieces {
            y -= piece.height
            ctx.draw(piece, in: CGRect(x: 0, y: y, width: width, height: piece.height))
        }
        ctx.clip(to: CGRect(x: 0, y: 0, width: width, height: y))
        ctx.draw(last, in: CGRect(x: 0, y: 0, width: width, height: last.height))
        return ctx.makeImage()
    }
}

@MainActor
final class ScrollCapture: NSObject {
    var done: (CGImage?) -> Void = { _ in }
    private var strip: ScrollStrip?
    private let pasteboard: NSPasteboard

    init(strip: ScrollStrip, pasteboard: NSPasteboard) {
        self.strip = strip
        self.pasteboard = pasteboard
        super.init()
    }

    private let label = NSTextField(labelWithString: "在框内缓慢向下滚动")
    private var panel: NSPanel?
    private var border: NSPanel?
    private var preview: NSPanel?

    private func updatePreview(beside frame: CGRect, in area: CGRect) {
        let right = area.maxX - frame.maxX
        let left = frame.minX - area.minX
        guard max(right, left) >= 96, let strip else { return }
        let w = min(140, max(right, left) - 20, area.height * 0.7 * CGFloat(strip.width) / CGFloat(strip.height))
        let h = w * CGFloat(strip.height) / CGFloat(strip.width)
        let x = right >= left ? frame.maxX + 10 : frame.minX - w - 10
        let box = CGRect(x: x, y: max(area.minY, min(frame.maxY, area.maxY) - h), width: w, height: h)
        let thumb = preview ?? NSPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        if preview == nil {
            thumb.contentView = NSImageView()
            thumb.ignoresMouseEvents = true
            thumb.hidesOnDeactivate = false
            thumb.level = .floating
            thumb.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
            preview = thumb
        }
        guard let image = strip.result(maxWidth: max(1, Int(w * screenScale))) else { return }
        thumb.setFrame(box, display: false)
        (thumb.contentView as? NSImageView)?.image = NSImage(cgImage: image, size: box.size)
        thumb.orderFrontRegardless()
    }

    private var work: Task<Void, Never>?
    private var escape: Any?
    private var sleepObserver: NSObjectProtocol?
    private var display: CGDirectDisplayID?
    private var screenFrame = CGRect.zero
    private var screenScale: CGFloat = 1
    var displayUnchanged: Bool {
        NSScreen.screens.contains {
            ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value == display &&
            $0.frame == screenFrame && $0.backingScaleFactor == screenScale
        }
    }

    func start(display: CGDirectDisplayID, screen: NSScreen, frame: CGRect, pixels: CGRect, first: CGImage) {
        self.display = display
        screenFrame = screen.frame
        screenScale = screen.backingScaleFactor
        let outline = NSPanel(contentRect: frame.insetBy(dx: -2, dy: -2), styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        outline.isOpaque = false
        outline.hasShadow = false
        outline.backgroundColor = .clear
        outline.ignoresMouseEvents = true
        outline.contentView?.wantsLayer = true
        outline.contentView?.layer?.borderWidth = 2
        outline.contentView?.layer?.borderColor = NSColor.systemOrange.cgColor
        border = outline
        let discard = HintButton(title: "取消", target: self, action: #selector(cancel))
        discard.hint = "放弃本次长截图 · Esc"
        let edit = HintButton(title: "编辑", target: self, action: #selector(editImage))
        edit.hint = "打开长图编辑器，标注或另存为"
        let accept = HintButton(title: "完成", target: self, action: #selector(finish))
        accept.hint = "复制整张长图并结束截图"
        let controls = NSStackView(views: [label, discard, edit, accept])
        controls.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        controls.distribution = .fill
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.font = .systemFont(ofSize: 12)
        let area = screen.visibleFrame
        let y = frame.minY > area.minY + 56 ? frame.minY - 52 : min(area.maxY - 48, frame.maxY + 6)
        let box = CGRect(x: min(area.maxX - 420, max(area.minX, frame.midX - 210)), y: y, width: 420, height: 44)
        let bar = NSPanel(contentRect: box, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        bar.contentView = controls
        bar.isMovableByWindowBackground = true
        panel = bar
        for item in [outline, bar] {
            item.hidesOnDeactivate = false
            item.level = .floating
            item.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
            item.orderFrontRegardless()
        }
        updatePreview(beside: frame, in: area)
        let selection = frame
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.cancel() } }
        escape = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.cancel() }
        }
        work = Task { [weak self] in
            guard let self, var rows = ScrollRows(first) else { self?.cancel(); return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let target = content.displays.first(where: { $0.displayID == display }) else { cancel(); return }
                let controls = [border, panel, preview].compactMap { $0 }
                let filter = CaptureWindows(windows: NSApp.windows, excluding: controls).filter(content, display: target)
                if #available(macOS 14.2, *) { filter.includeMenuBar = true }
                let config = SCStreamConfiguration()
                config.width = first.width
                config.height = first.height
                config.showsCursor = false
                let scale = CGFloat(filter.pointPixelScale)
                config.sourceRect = pixels.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.queueDepth = 5
                config.colorSpaceName = CGColorSpace.sRGB
                let frames = ScrollFrames()
                let stream = SCStream(filter: filter, configuration: config, delegate: frames)
                try stream.addStreamOutput(frames, type: .screen,
                                           sampleHandlerQueue: DispatchQueue(label: "Peggy.scroll.frames", qos: .userInitiated))
                try Task.checkCancellation()
                try await stream.startCapture()
                let limit = Task {
                    try await Task.sleep(for: .seconds(180))
                    frames.feed.continuation.finish()
                }
                defer {
                    limit.cancel()
                    frames.feed.continuation.finish()
                    stream.stopCapture { _ in }
                }
                var refresh: Task<Void, Never>?
                var stalled: Task<Void, Never>?
                defer { refresh?.cancel(); stalled?.cancel() }
                for try await frame in frames.feed.stream {
                    try Task.checkCancellation()
                    let last = rows
                    let match = await Task.detached(priority: .userInitiated) { () -> (ScrollRows, Int)? in
                        guard let next = ScrollRows(frame), let dy = last.shift(to: next) else { return nil }
                        return (next, dy)
                    }.value
                    try Task.checkCancellation()
                    guard let (next, dy) = match else {
                        if stalled == nil {
                            stalled = Task {
                                try? await Task.sleep(for: .seconds(1))
                                guard !Task.isCancelled else { return }
                                self.label.stringValue = "正在寻找接缝 · 已保留前段"
                            }
                        }
                        continue
                    }
                    stalled?.cancel()
                    stalled = nil
                    if dy > 0 {
                        guard strip?.append(frame, shift: dy) == true else { label.stringValue = "已达上限，请点完成"; return }
                        rows = next
                        if refresh == nil {
                            refresh = Task {
                                try? await Task.sleep(for: .milliseconds(120))
                                guard !Task.isCancelled else { return }
                                self.updatePreview(beside: selection, in: area)
                                refresh = nil
                            }
                        }
                    }
                    label.stringValue = "继续向下滚动，或点完成"
                }
                if !Task.isCancelled { label.stringValue = "采集已暂停，请点完成" }
            } catch {
                if !Task.isCancelled { label.stringValue = "采集中断，可保留已截部分" }
            }
        }
    }
    func stop() {
        work?.cancel()
        work = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        panel?.orderOut(nil)
        preview?.orderOut(nil)
        preview = nil
        border?.orderOut(nil)
        strip = nil
    }
    @objc func cancel() { guard strip != nil else { return }; stop(); done(nil) }
    @objc func finish() {
        complete(editing: false)
    }

    @objc func editImage() {
        complete(editing: true)
    }

    private func complete(editing: Bool) {
        guard let strip else { return }
        guard let result = strip.result() else { label.stringValue = "内存不足，无法拼接"; return }
        if !editing && !Screenshot.copy(result, to: pasteboard) {
            label.stringValue = "复制失败，请重试或编辑保存"
            return
        }
        stop()
        done(editing ? result : nil)
    }
}
