import SwiftUI

/// Puts the views in rows from left to right. A view that does not fit starts a new row.
/// The views of a row are centred on the middle line of the row.
/// The layout writes the places of the small photos to the frame of the strip. Thus the photos need no measure of their own.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    /// True when all views are in one row.
    var oneRow = false
    /// The strip that gets the places of the photos, and the places of all photos.
    var strip: StripFrame? = nil
    var frames: PhotoFrames? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let a = arrange(width: oneRow ? .infinity : proposal.width ?? .infinity, subviews)
        return a.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(width: oneRow ? .infinity : bounds.width, subviews)
        var places: [String: CGRect] = [:]
        for (i, frame) in a.frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              proposal: ProposedViewSize(frame.size))
            if let photo = subviews[i][PhotoKey.self] { places[photo] = frame.offsetBy(dx: bounds.minX, dy: bounds.minY) }
        }
        if let strip {
            strip.places = places
            for photo in places.keys { frames?.strips[photo] = strip }
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var row: [Int] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        func endRow() {
            for i in row { frames[i].origin.y = y + (rowHeight - frames[i].height) / 2 }
            y += rowHeight + spacing
            row = []; x = 0; rowHeight = 0
        }
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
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
