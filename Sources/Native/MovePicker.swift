import SwiftUI

/// A search field and a list of albums. The choice moves the photo to that album, to a new album or to the loose photos.
struct MovePicker: View {
    let photo: String
    let store: Store
    let ui: TimelineState
    let done: () -> Void
    @Environment(\.textScale) private var scale
    @State private var query = ""
    @FocusState private var focused: Bool

    /// The place where a choice puts the photo.
    enum Destination: Hashable {
        case album(String)
        case newAlbum(String)
        case decade(Int)
        case loose
    }

    struct Option: Identifiable {
        let id: Destination
        let text: String
    }

    var options: [Option] {
        let sorting = store.sorting
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = sorting.sortedAlbums().map { a -> Option in
            let year = sorting.yearLabel(of: a.key, photos: a.photos).text
            return Option(id: .album(a.key), text: "\(year) · \(sorting.name(of: a.key)) (\(a.photos.count))")
        }
        if !q.isEmpty {
            list = list.filter { $0.text.localizedCaseInsensitiveContains(q) }
            // A decade, for example "1950", "50" or "50-luku", gives the loose photos of that decade first.
            if let d = Sorting.decade(searching: q) { list.insert(Option(id: .decade(d), text: "\(d)-luvun irtokuvat"), at: 0) }
            list.append(Option(id: .newAlbum(q), text: "Uusi albumi: \(q)"))
        }
        list.append(Option(id: .loose, text: "Ei albumia (irtokuva)"))
        return list
    }

    var body: some View {
        let place = store.sorting.place(of: photo)
        let now: Destination = place == loosePlace ? .loose : .album(place)
        VStack(spacing: 6) {
            TextField("Hae albumia, esim. rippi", text: $query)
                .textFieldStyle(.roundedBorder)
                .font(.scaled(16, .regular, scale))
                .focused($focused)
                .onAppear { focused = true }
                // Tab does not move the focus out of the lightbox.
                .onKeyPress(.tab, phases: [.down, .repeat]) { _ in .handled }
                .onSubmit { if let first = options.first { choose(first.id) } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(options) { o in
                        Button { choose(o.id) } label: {
                            Text(o.text)
                                .font(.scaled(13, .regular, scale))
                                .fontWeight(o.id == now ? .bold : .regular)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
            }
            .frame(maxHeight: 260)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.page))
        }
    }

    func choose(_ destination: Destination) {
        switch destination {
        case .album(let key):
            store.add([photo], to: key)
        case .newAlbum(let name):
            // A new album of an earlier choice has the key "new:" + the name. The photo goes to that album.
            if store.sorting.album(newAlbumPrefix + name) != nil {
                store.add([photo], to: newAlbumPrefix + name)
            } else {
                ui.filter.keep(store.newAlbum([photo], name: name))
            }
        case .decade(let d):
            store.move([photo], toDecade: d)
        case .loose:
            store.removeFromAlbum([photo])
        }
        done()
    }
}
