import SwiftUI

/// The sheet of the dates: shows which photos get a new date in Photos, and asks before the app writes the dates.
/// The app can not undo the write, so nothing is selected at the start.
struct DatesSheet: View {
    let changes: [DateChange]
    let images: PhotoImages
    let onWrite: ([DateChange]) -> Void
    @State private var chosen = Set<String>()
    @Environment(\.dismiss) private var dismiss

    private var selected: [DateChange] { changes.filter { chosen.contains($0.id) } }

    private func isOn(_ id: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(id) }, set: { if $0 { chosen.insert(id) } else { chosen.remove(id) } })
    }

    var body: some View {
        let count = selected.reduce(0) { $0 + $1.photos.count }
        VStack(alignment: .leading, spacing: 12) {
            Text("Kirjoita päivämäärät Kuviin").font(.headline)
            Text("Valitse, mitkä kuvat saavat uuden päivämäärän Kuvissa. Vuosi on sama kuin aikajanalla, myös silloin, kun se on sovelluksen arvio. Pelkästä vuodesta tulee 1.1. ja pelkästä kuukaudesta sen 1. päivä. Kuvalajittelija ei voi perua kirjoitusta.")
                .fixedSize(horizontal: false, vertical: true)
            List {
                section("Albumit", changes.filter { $0.album != nil })
                section("Irtokuvat", changes.filter { $0.album == nil })
            }
            .toggleStyle(.checkbox)
            .frame(minHeight: 200, idealHeight: 420)
            HStack {
                Button("Valitse kaikki") { chosen = Set(changes.map(\.id)) }
                Button("Ei mitään") { chosen = [] }
                Spacer()
                Button("Kumoa", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(count == 0 ? "Kirjoita" : "Kirjoita: \(photoCount(count))") { onWrite(selected) }
                    .disabled(count == 0)
            }
        }
        .padding(20)
        .frame(width: 600, height: 640)
    }

    @ViewBuilder private func section(_ title: String, _ list: [DateChange]) -> some View {
        if !list.isEmpty {
            Section {
                ForEach(list) { row($0) }
            } header: {
                Toggle(sources: list.map { isOn($0.id) }, isOn: \.self) {
                    Text("\(title) (\(photoCount(list.reduce(0) { $0 + $1.photos.count })))")
                }
            }
        }
    }

    private func row(_ change: DateChange) -> some View {
        Toggle(isOn: isOn(change.id)) {
            HStack(spacing: 10) {
                PhotoPicture(photo: change.photos[0], images: images, size: 36).frame(width: 36, height: 36)
                VStack(alignment: .leading) {
                    Text(change.album ?? change.photos[0]).lineLimit(1).truncationMode(.middle)
                    let details = [change.album.map { _ in photoCount(change.photos.count) }, change.isEstimate ? "arvioitu vuosi" : nil]
                    let text = details.compactMap(\.self).joined(separator: " · ")
                    if !text.isEmpty { Text(text).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(Self.text(change.now)).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Text(change.date.text).frame(width: 80, alignment: .trailing)
            }
            .monospacedDigit()
        }
        .padding(.leading, 12)
    }

    /// The dates in Photos now, for example "13.12.2026" or "12.12.2026–13.12.2026".
    private static func text(_ now: ClosedRange<Date>?) -> String {
        guard let now else { return "" }
        let style = Date.VerbatimFormatStyle(format: "\(day: .defaultDigits).\(month: .defaultDigits).\(year: .defaultDigits)",
                                             timeZone: .current, calendar: Calendar(identifier: .gregorian))
        let a = now.lowerBound.formatted(style), b = now.upperBound.formatted(style)
        return a == b ? a : "\(a)–\(b)"
    }
}
