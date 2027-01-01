import SwiftUI

/// The side bar at the left side of the window: all years and each decade. A click shows the decade.
/// The bars show how many photos of the decade are in albums and how many are loose.
/// With a filter, a decade shows the count of its found albums.
/// A dragged photo that comes on a decade becomes a loose photo of the decade.
struct DecadeRail: View {
    @Environment(\.textScale) private var scale
    let model: AppModel
    let store: Store
    let ui: TimelineState

    /// The user changes the width with a drag of the right edge. The app keeps it between the starts.
    @AppStorage("railWidth") private var width: Double = DecadeRail.defaultWidth
    static let defaultWidth: Double = 248
    static let widths: ClosedRange<Double> = 180...340
    /// The free space beside the rows, and in a row beside its text.
    private static let outside: CGFloat = 14, inside: CGFloat = 14
    /// The space for the longest bar.
    private var bar: CGFloat { Self.widths.clamp(width) - 2 * (Self.outside + Self.inside) - 4 }

    private struct Row: Identifiable {
        let decade: Int
        let inAlbums: Int
        let loose: Int
        let found: Int
        var id: Int { decade }
    }

    var body: some View {
        let on = ui.filter.isOn
        let rows = rows(filtered: on)
        let most = max(1, rows.map { $0.inAlbums + $0.loose }.max() ?? 1)
        VStack(alignment: .leading, spacing: headerGap) {
            // The buttons of the window are here.
            Color.clear.frame(height: headerHeight).windowHandle()
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    button(nil, "Kaikki vuodet", on ? rows.reduce(0) { $0 + $1.found } : store.sorting.loose.count, dim: false) { EmptyView() }
                    ForEach(rows) { r in
                        button(r.decade, decadeTitle(r.decade), on ? r.found : r.loose, dim: on && r.found == 0) {
                            if !on { bars(r, most) }
                        }
                        .onDrop(of: [.plainText], delegate: PhotoDrop(ui: ui, key: "decade:\(r.decade)") { store.move($0, toDecade: r.decade) })
                    }
                }
            }
            .scrollIndicators(.never)
            foot
        }
        .padding(.horizontal, Self.outside)
        .frame(width: Self.widths.clamp(width))
        .background(Color.rail)
        .overlay(alignment: .trailing) {
            WidthEdge(side: .trailing, width: $width, widths: Self.widths, normal: Self.defaultWidth) { ui.contentMoved() }
                .help("Muuta vuosikymmenten leveyttä vetämällä")
        }
        // The edge goes over the page a little.
        .zIndex(1)
    }

    private func rows(filtered: Bool) -> [Row] {
        let found = filtered ? Dictionary(uniqueKeysWithValues: ui.matches().map { ($0.decade, $0.years.reduce(0) { $0 + $1.albums.count }) }) : [:]
        return store.timeline.map { d in
            Row(decade: d.decade, inAlbums: d.years.reduce(0) { $0 + $1.albums.reduce(0) { $0 + $1.photos.count } },
                loose: d.loose.count, found: found[d.decade] ?? 0)
        }
    }

    private func button<Bars: View>(_ decade: Int?, _ title: String, _ count: Int, dim: Bool, @ViewBuilder bars: () -> Bars) -> some View {
        let selected = ui.choice.decade == decade
        let target = decade.map { ui.dragging.isHighlighted("decade:\($0)") } ?? false
        return Button { ui.choose(decade) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(verbatim: title)
                        .font(.scaled(14, selected ? .bold : .medium, scale))
                        .foregroundStyle(.primary.opacity(dim ? 0.55 : 1))
                    Spacer(minLength: 0)
                    if !dim { Text(verbatim: "\(count)").font(.scaled(13, .regular, scale)).foregroundStyle(.secondary).monospacedDigit() }
                }
                bars()
            }
            .padding(.horizontal, Self.inside)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10).fill(Color.railSelection).shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
                }
                if target { RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.1)) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func bars(_ r: Row, _ most: Int) -> some View {
        HStack(spacing: 2) {
            ForEach([(r.inAlbums, Color.albumBar), (r.loose, Color.looseBarMark)].filter { $0.0 > 0 }, id: \.1) { n, colour in
                Capsule().fill(colour).frame(width: max(4, bar * CGFloat(n) / CGFloat(most)), height: 6)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    /// The note of the work that goes on, the count of the unwritten dates, the names of the bars, and the mark of a test copy.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !model.statusText.isEmpty { Text(verbatim: model.statusText).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4) }
            UnwrittenDates(model: model)
            if !ui.filter.isOn {
                name("albumeissa", .albumBar)
                name("irtokuvina", .looseBarMark)
            }
            if TestMark.on { Text(verbatim: "Testiversio").foregroundStyle(Color.accentOrange) }
        }
        .font(.scaled(12, .regular, scale))
        .foregroundStyle(.secondary)
        .padding(.horizontal, Self.inside)
        .padding(.vertical, 14)
    }

    private func name(_ text: String, _ colour: Color) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(colour).frame(width: 14, height: 6)
            Text(verbatim: text)
        }
    }
}

/// The count of the photos whose date in Photos is not the date of the time line. A click writes the dates, after a question.
/// It is a view of its own, so that the count is made again only when the photos or the dates change.
private struct UnwrittenDates: View {
    let model: AppModel

    var body: some View {
        let count = model.unwrittenDates.count
        if count > 0 {
            Button { model.writeDates() } label: {
                Label(count == 1 ? "1 kirjoittamaton päivämäärä" : "\(count) kirjoittamatonta päivämäärää", systemImage: "calendar.badge.exclamationmark")
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 4)
            .help("Näiden kuvien päivämäärä tai järjestys on Kuvissa eri kuin aikajanalla. Kirjoita päivämäärät Kuviin…")
        }
    }
}
