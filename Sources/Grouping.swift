import CoreGraphics
import Foundation
import Vision

/// Groups scanned photos that probably come from the same shooting session.
/// The method comes from tools/photo-groups.swift in the Skanneri repo.
/// It compares Vision feature prints, the print size, the corner type and the colour cast, and joins the photos with average linkage.
nonisolated struct Features: Sendable {
    let print: FeaturePrintObservation
    let widthMM: Double
    let heightMM: Double
    let chroma: Double
    let tone: (Double, Double, Double)
    let cornerMM: Double

    /// 1 for round corners, 0 for square corners, nil when the corner is not clear.
    var cornerType: Int? {
        if cornerMM < 1.0 { return 0 }
        if cornerMM > 1.5 && cornerMM < 3.5 { return 1 }
        return nil
    }
}

nonisolated enum Grouping {
    /// The scans say 1200 dpi. Photos does not give the resolution of the file, so use it for the print size.
    static let dpi = 1200.0

    /// Finds the features of a photo from a small image and the pixel size of the full scan.
    static func features(_ img: CGImage, pixelWidth: Int, pixelHeight: Int) async -> Features? {
        var req = GenerateImageFeaturePrintRequest()
        req.cropAndScaleAction = .scaleToFit
        guard let fp = try? await req.perform(on: img) else { return nil }
        let (c, t) = colour(img)
        let mm = 25.4 / dpi
        let a = Double(pixelWidth) * mm, b = Double(pixelHeight) * mm
        let corner = corners(img, mmPerPixel: max(a, b) / Double(max(img.width, img.height)))
        return Features(print: fp, widthMM: max(a, b), heightMM: min(a, b), chroma: c, tone: t, cornerMM: corner)
    }

    /// Finds the mean colour and the mean colour strength of a small copy.
    static func colour(_ img: CGImage) -> (Double, (Double, Double, Double)) {
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        var r = 0.0, g = 0.0, b = 0.0, c = 0.0
        for i in 0..<(n * n) {
            let pr = Double(px[i * 4]), pg = Double(px[i * 4 + 1]), pb = Double(px[i * 4 + 2])
            r += pr; g += pg; b += pb
            c += max(pr, pg, pb) - min(pr, pg, pb)
        }
        let k = Double(n * n)
        return (c / k / 255, (r / k / 255, g / k / 255, b / k / 255))
    }

    /// Finds the white corners outside a round corner, in mm: the median white length on the 4 diagonals.
    static func corners(_ img: CGImage, mmPerPixel: Double) -> Double {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        func white(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
            return min(r, g, b) >= 190 && max(r, g, b) - min(r, g, b) < 45
        }
        var list: [Int] = []
        for (sx, sy) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)] {
            var k = 0
            while k < min(w, h) / 4 && white(sx == 0 ? k : sx - k, sy == 0 ? k : sy - k) { k += 1 }
            list.append(k)
        }
        list.sort()
        return Double(list[1] + list[2]) / 2 * mmPerPixel * 2.squareRoot()
    }

    static func distance(_ a: Features, _ b: Features) -> Double {
        // The distance of the Swift API is the square of the Euclidean distance of the old API.
        // The threshold of the groups comes from the old distance, so take the square root.
        let d = ((try? a.print.distance(to: b.print)) ?? 0).squareRoot()
        // Prints from one film come from one lab order. They have the same size to a part of a mm.
        let m = max(abs(a.widthMM - b.widthMM), abs(a.heightMM - b.heightMM))
        var paper = max(0, m - 0.6) * 0.5
        if m > 3 { paper += 1.5 }
        // The lab cut the corners of one order in the same way.
        if let ca = a.cornerType, let cb = b.cornerType, ca != cb { paper += 0.5 }
        // A colour photo and a black and white photo seldom come from the same session.
        let bw = abs(min(a.chroma, 0.15) - min(b.chroma, 0.15)) * 3
        let cast = abs(a.tone.0 - b.tone.0) + abs(a.tone.1 - b.tone.1) + abs(a.tone.2 - b.tone.2)
        return d + paper + bw + cast * 0.5
    }

    /// Joins the two nearest groups until the nearest pair is farther apart than the threshold.
    /// Gives the groups of two or more photos, largest first, and the photos without a group.
    @concurrent static func groups(_ f: [Features], threshold: Double = 0.9) async -> ([[Int]], [Int]) {
        groups(distances: await distances(f), threshold: threshold)
    }

    /// Finds the distance of each pair of photos. Each task finds one row.
    @concurrent static func distances(_ f: [Features]) async -> [[Double]] {
        let n = f.count
        // The rows come back in any order.
        return await withTaskGroup(of: (Int, [Double]).self) { tasks in
            for i in 0..<n {
                tasks.addTask {
                    var row = [Double](repeating: 0, count: n)
                    for j in 0..<n where j != i { row[j] = distance(f[i], f[j]) }
                    return (i, row)
                }
            }
            var d = [[Double]](repeating: [], count: n)
            for await (i, row) in tasks { d[i] = row }
            return d
        }
    }

    /// Joins the groups with the given distances of the photos.
    static func groups(distances d: [[Double]], threshold: Double) -> ([[Int]], [Int]) {
        let n = d.count
        var groups: [[Int]] = (0..<n).map { [$0] }
        while true {
            var best = Double.infinity, bi = -1, bj = -1
            for i in 0..<groups.count {
                for j in (i + 1)..<groups.count {
                    var s = 0.0
                    for a in groups[i] { for b in groups[j] { s += d[a][b] } }
                    let avg = s / Double(groups[i].count * groups[j].count)
                    if avg < best { best = avg; bi = i; bj = j }
                }
            }
            if bi < 0 || best > threshold { break }
            groups[bi] += groups[bj]
            groups.remove(at: bj)
        }
        let multi = groups.filter { $0.count > 1 }.sorted { $0.count > $1.count }
        let single = groups.filter { $0.count == 1 }.flatMap { $0 }
        return (multi, single)
    }
}
