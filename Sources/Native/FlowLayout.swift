import SwiftUI

/// Puts the views at the places of a StripArrangement: in rows from left to right, centred on the middle line of each row.
/// The layout writes the places of the small photos to the frame of the strip. Thus the photos need no measure of their own.
/// SwiftUI asks the layout from outside the main actor. It runs the layout on the main thread.
nonisolated struct FlowLayout: Layout {
    var spacing: CGFloat = StripArrangement.gap
    /// The scale of the photos during a pinch. Each view gets its ideal size times the scale.
    var scale: CGFloat = 1
    /// The size of a small photo without the scale.
    var side: CGFloat = 0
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
        var arranged = StripArrangement(sizes: [], width: 0)
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        // A strip is at least as high as a small photo, also an album with only very wide photos.
        let size = arrange(width: proposal.width ?? .infinity, &cache).size
        return CGSize(width: size.width, height: max(size.height, side * scale))
    }

    /// The strip has no alignment guides of its own. Without this, SwiftUI places all photos to find them.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let a = arrange(width: proposal.width ?? bounds.width, &cache)
        var places: [String: CGRect] = [:]
        var slot: CGRect?
        var order: [String?] = []
        let free = max(0, (side * scale - a.size.height) / 2)
        for (i, arranged) in a.frames.enumerated() {
            // The places are in the strip. The bounds can start at any point, because the parent has its own space.
            let frame = arranged.offsetBy(dx: 0, dy: free)
            subviews[i].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              proposal: ProposedViewSize(frame.size))
            let photo = subviews[i][PhotoKey.self]
            order.append(photo)
            if let photo { places[photo] = frame }
            if subviews[i][SlotKey.self] { slot = frame }
        }
        guard let strip else { return }
        MainActor.assumeIsolated {
            strip.places = places
            strip.slot = slot
            strip.order = order
            strip.sizes = cache.sizes
            // The bounds are only as wide as the widest row. The next layout gets the proposed width.
            strip.rowWidth = proposal.width ?? bounds.width
            strip.side = side
            if let frames { for photo in places.keys where frames.strips[photo] !== strip { frames.strips[photo] = strip } }
        }
    }

    private func arrange(width: CGFloat, _ cache: inout Cache) -> StripArrangement {
        if cache.width == width, cache.scale == scale { return cache.arranged }
        let a = StripArrangement(sizes: cache.sizes, width: width, spacing: spacing, scale: scale)
        cache.width = width
        cache.scale = scale
        cache.arranged = a
        return a
    }
}

/// The name of the small photo of a view in a strip. A free place for a photo from another strip has none.
nonisolated struct PhotoKey: LayoutValueKey {
    static let defaultValue: String? = nil
}

/// True for the free place where a drop puts the dragged photo.
nonisolated struct SlotKey: LayoutValueKey {
    static let defaultValue = false
}
