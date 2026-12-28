import AppKit
import SwiftUI

/// The actions of an album.
struct AlbumMenu: View {
    let key: String
    let store: Store
    let ui: TimelineState

    var body: some View {
        Button("Nimeä uudelleen") { ui.begin(.name(key)) }
        Button("Muuta vuotta") { ui.begin(.year(key)) }
        Menu("Yhdistä albumiin") {
            ForEach(store.sorting.albumsByName(except: key), id: \.key) { a in
                Button(a.name) { ui.join(key, into: a.key) }
            }
        }
        Divider()
        Button("Poista albumi", role: .destructive) { store.delete(album: key) }
    }
}

/// The actions of one photo.
struct PhotoMenu: View {
    let photo: String
    let store: Store
    let ui: TimelineState
    /// Closes the lightbox after the photo goes to a new album. The small photo has none.
    var close: (() -> Void)? = nil

    var body: some View {
        // The menu of a selected small photo acts on the whole selection. The lightbox acts on its own photo.
        let group = close == nil ? ui.group(of: photo) : [photo]
        let n = group.count
        let sorting = store.sorting
        let inAlbums = group.filter { sorting.place(of: $0) != loosePlace }.count
        if inAlbums > 0 {
            Button(n > 1 ? "Poista albumista (\(inAlbums) kuvaa)" : "Poista albumista") { store.removeFromAlbum(group) }
        }
        Menu(n > 1 ? "Siirrä \(n) kuvaa albumiin" : "Siirrä albumiin") {
            ForEach(targets(group), id: \.key) { a in
                Button(a.name) { store.add(group, to: a.key) }
            }
        }
        // A decade with no albums is not on the page. This menu reaches it too.
        Menu(n > 1 ? "Siirrä \(n) kuvaa vuosikymmenelle" : "Siirrä vuosikymmenelle") {
            ForEach(Array(stride(from: 1900, through: 2020, by: 10)), id: \.self) { d in
                Button(decadeTitle(d)) { store.move(group, toDecade: d) }
            }
        }
        Button(n > 1 ? "Tee uusi albumi näistä \(n) kuvasta" : "Tee uusi albumi tästä kuvasta") {
            let key = store.newAlbum(group)
            if let close {
                ui.filter.keep(key)
                close()
                ui.openNewAfterLightbox(album: key)
            } else {
                ui.openNew(album: key)
            }
        }
        // Photos shows one photo, also when some photos are selected.
        if let id = store.project.ids[photo] {
            Divider()
            Button("Avaa Kuvat-sovelluksessa") { Task { await showInPhotos(id) } }
        }
    }

    private func showInPhotos(_ id: String) async {
        guard let problem = await PhotosApp.show(id) else { return }
        let a = NSAlert()
        a.messageText = "Kuvaa ei voitu avata Kuvat-sovelluksessa"
        a.informativeText = problem
        a.runModal()
    }

    /// The albums that the photos can go to. An album that has all the photos already is not in the list.
    func targets(_ group: [String]) -> [(key: String, name: String)] {
        let sorting = store.sorting
        let places = Set(group.map { sorting.place(of: $0) })
        return sorting.albumsByName(except: places.count == 1 ? places.first : nil)
    }
}
