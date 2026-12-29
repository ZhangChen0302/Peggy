import AppKit

// Render Peggy's rounded app icon set from the extracted source tile.
let sourceURL = URL(fileURLWithPath: "assets/AppIconTile.png")
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
guard let tile = NSImage(contentsOf: sourceURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Expected Peggy app icon source tile at assets/AppIconTile.png")
}

func render(_ pixels: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    context.interpolationQuality = .high
    let frame = CGRect(x: 100, y: 100, width: 824, height: 824)
    let plate = CGPath(roundedRect: frame, cornerWidth: 244, cornerHeight: 244, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 30,
                      color: CGColor(gray: 0, alpha: 0.26))
    context.setFillColor(CGColor(gray: 0.93, alpha: 1))
    context.addPath(plate)
    context.fillPath()
    context.restoreGState()
    context.addPath(plate)
    context.clip()
    context.draw(tile, in: frame)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return png
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let suffix = density == 2 ? "@2x" : ""
        try render(size * density).write(to: output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
