import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Draws photos in a numbered grid for Claude. One image costs fewer tokens than many images.
enum ContactSheet {
    static let maxPhotos = 16
    /// The longest side of one photo in pixels.
    static let tile = 360
    static let columns = 4

    /// Gives the JPEG data of the sheet, or nil when there are no photos.
    /// A missing photo shows as a grey tile. The first number is the number of the first photo.
    static func jpeg(_ images: [CGImage?], first: Int) -> Data? {
        guard !images.isEmpty else { return nil }
        let cols = min(columns, images.count), rows = (images.count + cols - 1) / cols
        let gap = 8, label = 28
        let w = cols * tile + (cols + 1) * gap, h = rows * (tile + label) + (rows + 1) * gap
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 0.15, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let font = NSFont.boldSystemFont(ofSize: 20)
        for (i, img) in images.enumerated() {
            let c = i % cols, r = i / cols
            // CoreGraphics counts y from the bottom.
            let x = gap + c * (tile + gap)
            let top = h - gap - r * (tile + label + gap)
            let cell = CGRect(x: x, y: top - label - tile, width: tile, height: tile)
            if let img {
                let k = Double(tile) / Double(max(img.width, img.height))
                let iw = Double(img.width) * k, ih = Double(img.height) * k
                ctx.draw(img, in: CGRect(x: cell.midX - iw / 2, y: cell.midY - ih / 2, width: iw, height: ih))
            } else {
                ctx.setFillColor(CGColor(gray: 0.4, alpha: 1))
                ctx.fill(cell)
            }
            let text = NSAttributedString(string: "\(first + i)", attributes: [.font: font, .foregroundColor: NSColor.white])
            text.draw(at: CGPoint(x: x + 4, y: top - label + 3))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
