import CoreGraphics

/// The layout of the page or of the side bar during a pinch, known before SwiftUI makes it.
/// The plan gives the scroll that keeps the anchor photo under the pinch point. Thus the new size and the scroll go to the same frame.
/// Without the plan, the scroll can come only after the layout, and then SwiftUI makes the layout of the whole page two times on each frame.
/// The plan also chooses the strips that follow the pinch: the strips that show, and those near them.
/// The other strips keep their last size until they come near the view, or until the end of the pinch.
struct PinchPlan {
    /// A strip with its place at the start of the pinch.
    private struct Row {
        let strip: StripFrame
        /// The height of the name beside the strip. The row is at least as high.
        let name: CGFloat
        /// The free space between the previous row and this row, for example the title of a decade.
        let gap: CGFloat
        /// The height of the row at the start of the pinch.
        let height: CGFloat
    }

    private let rows: [Row]
    /// The row of the anchor photo and the place of the photo in its strip.
    private let row: Int, photo: Int
    private let anchor: PinchAnchor
    /// The visible area, in the time line.
    private let area: CGRect
    /// The scroll and the height of the content at the start of the pinch.
    private let scroll: CGFloat, content: CGFloat
    /// The top of the first row in the content.
    private let top: CGFloat

    /// The part of the area above and below the view where the strips follow the pinch too.
    static let margin: CGFloat = 0.25

    init?(anchor: PinchAnchor, in frames: PhotoFrames, scroll: CGFloat, content: CGFloat) {
        guard let held = frames.strips[anchor.photo] else { return nil }
        let strips = frames.allStrips.filter { $0.inSidebar == anchor.inSidebar }.sorted { $0.rect.minY < $1.rect.minY }
        guard let row = strips.firstIndex(where: { $0 === held }), let photo = held.order.firstIndex(of: anchor.photo) else { return nil }
        var rows: [Row] = [], end: CGFloat?
        for s in strips {
            let name = frames.names[s.album] ?? 0
            let y = frames.place(of: s).minY - s.inset, height = Self.height(s, name, 1)
            rows.append(Row(strip: s, name: name, gap: y - (end ?? y), height: height))
            end = y + height
        }
        self.rows = rows
        self.row = row
        self.photo = photo
        self.anchor = anchor
        self.scroll = scroll
        self.content = content
        area = frames.area(of: held)
        top = scroll + frames.place(of: strips[0]).minY - strips[0].inset - area.minY
    }

    private static func height(_ s: StripFrame, _ name: CGFloat, _ scale: CGFloat) -> CGFloat {
        max(name, s.height(scale: scale) + 2 * s.inset)
    }

    /// The scroll and the height of the content after a step of the pinch.
    struct Step {
        let scroll: CGFloat
        let content: CGFloat
    }

    /// Gives the strips in view and near it the new scale, or all strips at the end of the pinch.
    /// Returns the scroll that keeps the anchor photo in place.
    func step(to scale: CGFloat, all: Bool = false) -> Step {
        let held = rows[row].strip
        let place = held.arranged(scale: scale).frames[photo]
        let free = max(0, (held.height(scale: scale) - held.arranged(scale: scale).size.height) / 2)
        // The point of the anchor in its row, and the place of the row in the time line.
        let inRow = held.inset + free + place.minY + anchor.unit * place.height + anchor.outside
        let start = anchor.point.y - inRow
        let full = rows.map { Self.height($0.strip, $0.name, scale) }
        // At an end of the page the scroll stops. Then the view shows more of the other side.
        let above = top + rows[..<row].indices.reduce(0) { $0 + full[$1] + rows[$1].gap } + rows[row].gap
        let last = top + rows.reduce(0) { $0 + $1.gap + $1.height }
        let below = rows[row...].indices.reduce(content - last) { $0 + full[$1] + ($1 > row ? rows[$1].gap : 0) }
        let extraBelow = max(0, start - area.minY - above), extraAbove = max(0, area.maxY - start - below)
        let m = all ? .infinity : area.height * Self.margin

        held.pinchScale = scale
        var y = start + full[row]
        for i in rows.indices.dropFirst(row + 1) {
            y += rows[i].gap
            guard y < area.maxY + m + extraBelow else { break }
            rows[i].strip.pinchScale = scale
            y += full[i]
        }
        y = start
        for i in rows[..<row].indices.reversed() {
            y -= rows[i + 1].gap
            guard y > area.minY - m - extraAbove else { break }
            rows[i].strip.pinchScale = scale
            y -= full[i]
        }

        var height = content, anchorTop = top
        for (i, r) in rows.enumerated() {
            let h = r.strip.pinchScale == scale ? full[i] : Self.height(r.strip, r.name, r.strip.pinchScale)
            height += h - r.height
            if i < row { anchorTop += r.gap + h }
        }
        anchorTop += rows[row].gap
        let y0 = anchorTop - (start - area.minY)
        return Step(scroll: min(max(0, y0), max(0, height - area.height)), content: height)
    }

    /// Calls the function with each strip that has the scale now and that was scrolled at the start of the pinch.
    func scrolled(at scale: CGFloat, _ body: (StripFrame) -> Void) {
        for r in rows where r.strip.pinchScale == scale && (r.strip.pinchPoint ?? 0) > 0 { body(r.strip) }
    }
}
