import AppKit
import Foundation

let artworkURL = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
guard let artwork = NSImage(contentsOf: artworkURL) else {
    throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: artworkURL])
}

let sizes: [(String, Int)] = [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
    ("128x128", 128), ("128x128@2x", 256), ("256x256", 256),
    ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)
]

for (label, pixels) in sizes {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high

    let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
    context.cgContext.clear(bounds)
    // Keep transparent padding so the badge fits the macOS icon grid.
    let inset = CGFloat(pixels) * 0.09
    artwork.draw(in: bounds.insetBy(dx: inset, dy: inset))

    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!
        .write(to: destination.appendingPathComponent("icon_\(label).png"))
}
