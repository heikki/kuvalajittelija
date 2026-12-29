import CoreGraphics

/// The places of the small photos of a strip.
/// The photos go in rows from left to right. A photo that does not fit starts a new row.
/// The photos of a row are centred on the middle line of the row.
/// The layout of a strip puts the photos at these places. A drop finds its place from the same places.
nonisolated struct StripArrangement: Equatable {
    /// The space between two photos and between two rows.
    static let gap: CGFloat = 6

    let spacing: CGFloat
    /// The place of each photo, in the order of the sizes.
    let frames: [CGRect]
    /// The row of each photo.
    let rows: [Int]
    /// The bottom of each row.
    let bottoms: [CGFloat]
    /// The size of all photos together.
    let size: CGSize

    /// Arranges photos of the given sizes in rows of the given width. An infinite width gives one row.
    /// The scale multiplies each size, for example during a pinch.
    init(sizes: [CGSize], width: CGFloat, spacing: CGFloat = gap, scale: CGFloat = 1) {
        var frames: [CGRect] = [], rows: [Int] = [], bottoms: [CGFloat] = []
        var row: [Int] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        func endRow() {
            for i in row { frames[i].origin.y = y + (rowHeight - frames[i].height) / 2 }
            bottoms.append(y + rowHeight)
            y += rowHeight + spacing
            row = []; x = 0; rowHeight = 0
        }
        for (i, base) in sizes.enumerated() {
            // A photo that is wider than the row gets the width of the row and keeps its shape.
            let k = min(scale, base.width > 0 ? width / base.width : scale)
            let size = k == 1 ? base : CGSize(width: base.width * k, height: base.height * k)
            if x > 0, x + size.width > width { endRow() }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            rows.append(bottoms.count)
            row.append(i)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        if !row.isEmpty { endRow() }
        self.spacing = spacing
        self.frames = frames
        self.rows = rows
        self.bottoms = bottoms
        size = CGSize(width: widest, height: max(0, y - spacing))
    }

    /// The order of the photos when a drop puts the dragged photo at a point.
    /// The photos are the photos at the places of this arrangement, in their order. They can include the free place of the dragged photo.
    /// The point is in the strip. A strip that is higher than its photos centres them, so the point skips the free band above them.
    /// The free place moves past a photo when the point goes past the middle of that photo.
    /// After the move, the photo is on the other side of the point, so the free place does not jump back.
    func order(_ photos: [String], dropping photo: String, at point: CGPoint, height: CGFloat = 0) -> [String] {
        let others = photos.filter { $0 != photo }
        guard !others.isEmpty, !bottoms.isEmpty else { return [photo] }
        let y = point.y - max(0, (height - size.height) / 2)
        // Find the row under the point. A point in a gap goes to the row above it.
        let r = bottoms.firstIndex { y < $0 + spacing / 2 } ?? bottoms.count - 1
        let inRow = photos.indices.filter { rows[$0] == r && photos[$0] != photo }
        // A row with only the free place keeps the order. Without this test, the photo goes to the end of the strip.
        if inRow.isEmpty, photos.contains(photo) { return photos }
        // Put the photo before the first other photo of the row whose middle is right of the point.
        var i = others.count
        if let next = inRow.first(where: { point.x < frames[$0].midX }) {
            i = others.firstIndex(of: photos[next]) ?? i
        } else if let last = inRow.last {
            i = (others.firstIndex(of: photos[last]) ?? i - 1) + 1
        }
        var order = others
        order.insert(photo, at: min(i, order.count))
        return order
    }
}
