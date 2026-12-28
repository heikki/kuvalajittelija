import SwiftUI

/// The width of the column with the names and the years of the albums. All albums have the same width.
/// Only the name columns and the handle read it, so a drag of the handle does not make the bodies of the page again.
@Observable
final class NameColumn {
    /// The width that the user chose. The app keeps it between the starts.
    private var chosen: Double
    /// Half of the space for the names and the photos. In a narrow window, the names take no more than this.
    var half: Double = .infinity
    @ObservationIgnored private var dragStart: Double?

    static let key = "nameWidth"
    static let defaultWidth: Double = 300
    /// The field of the year in edit fits in the smallest width.
    static let widths: ClosedRange<Double> = 150...480

    init() {
        let stored = UserDefaults.standard.double(forKey: Self.key)
        chosen = stored > 0 ? stored : Self.defaultWidth
    }

    /// The width that shows now.
    var width: Double { max(Self.widths.lowerBound, min(Self.widths.clamp(chosen), half)) }

    func drag(by distance: Double) {
        let start = dragStart ?? width
        dragStart = start
        chosen = Self.widths.clamp(start + distance)
    }

    /// Stores the width at the end of a drag.
    func endDrag() {
        dragStart = nil
        UserDefaults.standard.set(chosen, forKey: Self.key)
    }

    func reset() {
        chosen = Self.defaultWidth
        endDrag()
    }

    /// The space at the left of the names in the page: the line of the years, the year and the paddings of the rows.
    static func left(_ scale: Double) -> Double { 20 + 12 + 64 * scale + 12 + 12 }
    /// The space between the names and the photos.
    static let gap: Double = 10
}

/// Gives the name of an album the width of the name column.
struct NameColumnWidth: ViewModifier {
    let column: NameColumn

    func body(content: Content) -> some View {
        content.frame(width: column.width, alignment: .leading)
    }
}

/// The handle between the names and the photos. A drag changes the width of the names. A double click gives the default width.
/// One handle goes through the whole page, because all albums have the same width.
struct NameColumnHandle: View {
    @Environment(\.textScale) private var scale
    let column: NameColumn
    /// The handle calls this while its drag moves the photos.
    let moved: () -> Void
    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { page in
            Rectangle().fill(.tertiary)
                .frame(width: 1)
                .opacity(hovered || dragging ? 1 : 0)
                .frame(width: NameColumn.gap)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
                .pointerStyle(.columnResize)
                // The global space does not move with the handle, so the drag does not shake.
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in dragging = true; column.drag(by: g.translation.width); moved() }
                    .onEnded { _ in dragging = false; column.endDrag() })
                .onTapGesture(count: 2) { column.reset() }
                .help("Muuta albumien nimien leveyttä vetämällä")
                .offset(x: NameColumn.left(scale) + column.width)
                // The paddings of the row and the gap are not for the names or the photos.
                .onChange(of: page.size.width - NameColumn.left(scale) - NameColumn.gap - 12, initial: true) { _, space in
                    column.half = space / 2
                }
        }
    }
}
