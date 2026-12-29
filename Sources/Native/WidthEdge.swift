import SwiftUI

/// The inner edge of a side bar. A drag of the edge changes the width. A double click gives the normal width.
struct WidthEdge: View {
    /// The side of the side bar that has the edge.
    let side: HorizontalEdge
    @Binding var width: Double
    let widths: ClosedRange<Double>
    let normal: Double
    let onChange: () -> Void
    @State private var start: Double?

    var body: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .offset(x: side == .leading ? -4 : 4)
            .pointerStyle(.frameResize(position: side == .leading ? .leading : .trailing))
            // The global space does not move with the edge, so the drag does not shake.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let from = start ?? widths.clamp(width)
                    start = from
                    width = widths.clamp(from + (side == .leading ? -1 : 1) * g.translation.width)
                    onChange()
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count: 2) { width = normal; onChange() }
    }
}
