import SwiftUI

/// The actions of an album. Each action first takes the focus from the search field, so that ⌘Z undoes the action.
struct AlbumMenu: View {
    let key: String
    let store: Store
    let ui: TimelineState

    var body: some View {
        Button("Nimeä uudelleen") { ui.endSearch(); ui.rename(key) }
        Menu("Yhdistä albumiin") {
            ForEach(store.sorting.albumsByName(except: key), id: \.key) { a in
                Button(a.name) { ui.endSearch(); ui.join(key, into: a.key, store) }
            }
        }
        Divider()
        Button("Poista albumi", role: .destructive) {
            ui.endSearch()
            store.delete(album: key)
        }
    }
}

/// The actions of one photo. Each action first takes the focus from the search field, so that ⌘Z undoes the action.
struct PhotoMenu: View {
    let photo: String
    let store: Store
    let ui: TimelineState
    /// Closes the lightbox before a new album opens on the page. The small photo has none.
    var close: (() -> Void)? = nil

    var body: some View {
        // The menu of a selected small photo acts on the whole selection. The lightbox acts on its own photo.
        let group = close == nil ? ui.group(of: photo) : [photo]
        let n = group.count
        let sorting = store.sorting
        let inAlbums = group.filter { sorting.place(of: $0) != loosePlace }.count
        if inAlbums > 0 {
            Button(n > 1 ? "Poista albumista (\(inAlbums) kuvaa)" : "Poista albumista") { ui.endSearch(); store.removeFromAlbum(group) }
        }
        Menu(n > 1 ? "Siirrä \(n) kuvaa albumiin" : "Siirrä albumiin") {
            ForEach(targets(group), id: \.key) { a in
                Button(a.name) { ui.endSearch(); store.add(group, to: a.key) }
            }
        }
        // A decade with no albums is not on the page. This menu reaches it too.
        Menu(n > 1 ? "Siirrä \(n) kuvaa vuosikymmenelle" : "Siirrä vuosikymmenelle") {
            ForEach(Array(stride(from: 1900, through: 2020, by: 10)), id: \.self) { d in
                Button(decadeTitle(d)) { ui.endSearch(); store.move(group, toDecade: d) }
            }
        }
        Button(n > 1 ? "Tee uusi albumi näistä \(n) kuvasta" : "Tee uusi albumi tästä kuvasta") {
            ui.endSearch()
            close?()
            ui.rename(store.newAlbum(group))
        }
    }

    /// The albums that the photos can go to. An album that has all the photos already is not in the list.
    func targets(_ group: [String]) -> [(key: String, name: String)] {
        let sorting = store.sorting
        let places = Set(group.map { sorting.place(of: $0) })
        return sorting.albumsByName(except: places.count == 1 ? places.first : nil)
    }
}
