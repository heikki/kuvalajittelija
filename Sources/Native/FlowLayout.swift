import SwiftUI

/// Puts the views in rows from left to right. A view that does not fit starts a new row.
/// The views of a row are centred on the middle line of the row.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let a = arrange(width: proposal.width ?? .infinity, subviews)
        return a.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(width: bounds.width, subviews)
        for (i, frame) in a.frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              proposal: ProposedViewSize(frame.size))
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
