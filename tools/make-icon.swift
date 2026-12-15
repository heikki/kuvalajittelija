// Draws the app icon and writes Resources/AppIcon.icns and Resources/icon.png.
// Run it from the repo root: swift tools/make-icon.swift
// The icon shows a pile of old prints. Large shapes keep the icon clear at small sizes.
import AppKit
import CoreGraphics
import Foundation

let size = 1024.0
let context = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, alpha: alpha)
}

func linear(_ colors: [CGColor], from start: CGPoint, to end: CGPoint) {
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

// The body follows the macOS icon grid: 824 points square with a margin of 100 on each side.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
context.addPath(bodyPath)
context.setFillColor(color(0x1D211B))
context.fillPath()
context.restoreGState()

// The table: the dark green of the review page, with a soft light from the top.
context.saveGState()
context.addPath(bodyPath)
context.clip()
linear([color(0x3A4532), color(0x14180F)], from: CGPoint(x: 512, y: 924), to: CGPoint(x: 512, y: 100))

/// The colours of one picture: sky, far hill, near hill.
struct Tint { let sky: (UInt32, UInt32); let far: UInt32; let near: UInt32 }
let sepia = Tint(sky: (0xF1D7A6, 0xC7905A), far: 0x8A5A36, near: 0x5B3A24)
let grey = Tint(sky: (0xE4E4E0, 0x9C9C96), far: 0x6A6A66, near: 0x3C3C3A)
let colour = Tint(sky: (0x9FD3F0, 0xE9C98A), far: 0x5E8F4E, near: 0x35602F)

/// Draws one print with a white border. The centre and the angle place it.
func print(_ c: CGPoint, _ degrees: Double, _ t: Tint, w: Double = 300, h: Double = 222) {
    context.saveGState()
    context.translateBy(x: c.x, y: c.y)
    context.rotate(by: degrees * .pi / 180)
    let paper = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
    context.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(0x000000, 0.5))
    context.setFillColor(color(0xF4EEE2))
    context.fill(paper)
    context.setShadow(offset: .zero, blur: 0, color: nil)
    let pic = paper.insetBy(dx: max(17, w * 0.05), dy: max(17, w * 0.05))
    context.clip(to: pic)
    linear([color(t.sky.0), color(t.sky.1)], from: CGPoint(x: 0, y: pic.maxY), to: CGPoint(x: 0, y: pic.minY))
    context.setFillColor(color(0xFFF6DC, 0.85))
    context.fillEllipse(in: CGRect(x: pic.minX + pic.width * 0.62, y: pic.minY + pic.height * 0.55, width: w * 0.16, height: w * 0.16))
    context.setFillColor(color(t.far))
    let back = CGMutablePath()
    back.move(to: CGPoint(x: pic.minX, y: pic.minY + pic.height * 0.38))
    back.addCurve(to: CGPoint(x: pic.maxX, y: pic.minY + pic.height * 0.45),
                  control1: CGPoint(x: pic.minX + pic.width * 0.35, y: pic.minY + pic.height * 0.75),
                  control2: CGPoint(x: pic.minX + pic.width * 0.6, y: pic.minY + pic.height * 0.2))
    back.addLine(to: CGPoint(x: pic.maxX, y: pic.minY)); back.addLine(to: CGPoint(x: pic.minX, y: pic.minY))
    context.addPath(back); context.fillPath()
    context.setFillColor(color(t.near))
    let front = CGMutablePath()
    front.move(to: CGPoint(x: pic.minX, y: pic.minY + pic.height * 0.2))
    front.addCurve(to: CGPoint(x: pic.maxX, y: pic.minY + pic.height * 0.25),
                   control1: CGPoint(x: pic.minX + pic.width * 0.4, y: pic.minY + pic.height * 0.45),
                   control2: CGPoint(x: pic.minX + pic.width * 0.7, y: pic.minY - pic.height * 0.05))
    front.addLine(to: CGPoint(x: pic.maxX, y: pic.minY)); front.addLine(to: CGPoint(x: pic.minX, y: pic.minY))
    context.addPath(front); context.fillPath()
    context.restoreGState()
}

// A loose pile of three large prints: black and white at the bottom, then sepia, then colour on top.
print(CGPoint(x: 470, y: 600), -16, grey, w: 470, h: 350)
print(CGPoint(x: 560, y: 470), 13, sepia, w: 470, h: 350)
print(CGPoint(x: 505, y: 520), -4, colour, w: 470, h: 350)
context.restoreGState()

// A thin light edge around the body.
context.addPath(bodyPath)
context.setStrokeColor(color(0xFFFFFF, 0.12))
context.setLineWidth(3)
context.strokePath()

let image = context.makeImage()!
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let small = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        small.interpolationQuality = .high
        small.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let rep = NSBitmapImageRep(cgImage: small.makeImage()!)
        try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try process.run()
process.waitUntilExit()
let preview = NSBitmapImageRep(cgImage: image)
try preview.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "AppIcon-1024.png"))
// The README shows a small copy of the body without the margin of the icon grid, as the other projects do.
let readme = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
readme.interpolationQuality = .high
readme.draw(image.cropping(to: CGRect(x: 100, y: 100, width: 824, height: 824))!, in: CGRect(x: 0, y: 0, width: 256, height: 256))
try NSBitmapImageRep(cgImage: readme.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "Resources/icon.png"))
print("Wrote Resources/AppIcon.icns and Resources/icon.png")
