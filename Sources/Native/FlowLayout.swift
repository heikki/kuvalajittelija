import SwiftUI

/// Puts the views in rows from left to right. A view that does not fit starts a new row.
/// The views of a row are centred on the middle line of the row.
/// The layout writes the places of the small photos to the frame of the strip. Thus the photos need no measure of their own.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    /// True when all views are in one row.
    var oneRow = false
    /// The scale of the photos during a pinch. Each view gets its ideal size times the scale.
    var scale: CGFloat = 1
    /// The strip that gets the places of the photos, and the places of all photos.
    var strip: StripFrame? = nil
    var frames: PhotoFrames? = nil

    /// The ideal sizes of the views at the scale 1, and the last arrangement.
    /// A stack asks the size of a strip many times in one layout. The cache gives the same arrangement again.
    struct Cache {
        var sizes: [CGSize]
        /// The last arrangement and its width.
        var width: CGFloat = -1
        var scale: CGFloat = 0
        var arranged: (frames: [CGRect], size: CGSize) = ([], .zero)
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        arrange(width: oneRow ? .infinity : proposal.width ?? .infinity, &cache).size
    }

    /// The strip has no alignment guides of its own. Without this, SwiftUI places all photos to find them.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let a = arrange(width: oneRow ? .infinity : bounds.width, &cache)
        var places: [String: CGRect] = [:]
        for (i, frame) in a.frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              proposal: ProposedViewSize(frame.size))
            if let photo = subviews[i][PhotoKey.self] { places[photo] = frame.offsetBy(dx: bounds.minX, dy: bounds.minY) }
        }
        if let strip {
            strip.places = places
            if let frames { for photo in places.keys where frames.strips[photo] !== strip { frames.strips[photo] = strip } }
        }
    }

    private func arrange(width: CGFloat, _ cache: inout Cache) -> (frames: [CGRect], size: CGSize) {
        if cache.width == width, cache.scale == scale { return cache.arranged }
        let a = arrange(width: width, cache.sizes)
        cache.width = width
        cache.scale = scale
        cache.arranged = a
        return a
    }

    private func arrange(width: CGFloat, _ sizes: [CGSize]) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var row: [Int] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        func endRow() {
            for i in row { frames[i].origin.y = y + (rowHeight - frames[i].height) / 2 }
            y += rowHeight + spacing
            row = []; x = 0; rowHeight = 0
        }
        for (i, base) in sizes.enumerated() {
            var size = base
            if scale != 1 { size = CGSize(width: size.width * scale, height: size.height * scale) }
            if x > 0, x + size.width > width { endRow() }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            row.append(i)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        if !row.isEmpty { endRow() }
        return (frames, CGSize(width: widest, height: max(0, y - spacing)))
    }
}

/// The name of the small photo of a view in a strip. A free place for a photo from another strip has none.
struct PhotoKey: LayoutValueKey {
    static let defaultValue: String? = nil
}
