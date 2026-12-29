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

    static let width: CGFloat = 196
    /// The space for the longest bar.
    private static let bar: CGFloat = 128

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
                    Rectangle().fill(Color.rule).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 5)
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
        .padding(.horizontal, 12)
        .frame(width: Self.width)
        .background(Color.rail)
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
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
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
                Capsule().fill(colour).frame(width: max(4, Self.bar * CGFloat(n) / CGFloat(most)), height: 6)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    /// The note of the work that goes on, the names of the bars, and the mark of a test copy.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !model.statusText.isEmpty { Text(verbatim: model.statusText).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4) }
            if !ui.filter.isOn {
                name("albumeissa", .albumBar)
                name("irtokuvina", .looseBarMark)
            }
            if TestMark.on { Text(verbatim: "Testiversio").foregroundStyle(Color.accentOrange) }
        }
        .font(.scaled(12, .regular, scale))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
    }

    private func name(_ text: String, _ colour: Color) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(colour).frame(width: 14, height: 6)
            Text(verbatim: text)
        }
    }
}
