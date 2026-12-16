import Foundation
import Observation

/// Keeps the photo data and the changes of the user of one project, and makes the changes.
/// Each change goes to state.json at once, in the same form as the review page writes it.
/// Each change is one action of the user. The store gives each action its undo name, so the views only tell what the user did.
/// The review page writes to the same project through the bridge.
@Observable
final class Store {
    @ObservationIgnored let project: Project
    /// The undo manager of the window. A change without its own undo manager uses this one.
    @ObservationIgnored var undoManager: UndoManager?
    private(set) var data = PhotoData()
    private(set) var state = UserState()
    /// The albums and the loose photos now. The store makes it again after each change.
    private(set) var sorting = Sorting(data: PhotoData(), state: UserState())
    /// The time line of the sorting. The store makes it again with the sorting.
    private(set) var timeline: [Decade] = []

    init(project: Project) {
        self.project = project
        reload()
    }

    /// Reads the project files again, for example after an import, a sync or a change on the review page.
    func reload() {
        data = PhotoData(json: project.data() ?? [:])
        state = UserState(json: project.snapshot())
        update()
    }

    private func update() {
        sorting = Sorting(data: data, state: state)
        timeline = sorting.timeline()
    }

    /// The time of a change, in the form of the JavaScript Date.toString.
    static func now() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT'Z"
        return f.string(from: Date())
    }

    // MARK: Undo

    /// Makes a change that the user can undo. The name shows in the Edit menu, for example Peru ”Siirto albumiin”.
    /// Undo writes the earlier state back to the files. Redo writes the changed state again.
    /// The actions below call this once. The steps inside an action do not call it.
    private func perform<T>(_ name: String, _ change: () -> T) -> T {
        let old = state
        let result = change()
        register(name, undo: undoManager, back: old, forward: state)
        return result
    }

    private func register(_ name: String, undo: UndoManager?, back: UserState, forward: UserState) {
        guard let undo, back != forward else { return }
        undo.registerUndo(withTarget: self) { store in
            store.restore(back)
            // A registration inside an undo goes to the redo list.
            store.register(name, undo: undo, back: forward, forward: back)
        }
        undo.setActionName(name)
    }

    /// Writes the documents that are different in the given state, and removes the documents that it does not have.
    func restore(_ target: UserState) {
        for p in Set(state.moves.keys).union(target.moves.keys) where state.moves[p] != target.moves[p] {
            if let to = target.moves[p] { project.put(path: "moves/" + p, value: ["to": to, "at": Self.now()]) }
            else { project.remove(path: "moves/" + p) }
        }
        for k in Set(state.albums.keys).union(target.albums.keys) where state.albums[k] != target.albums[k] {
            let path = "groups/" + UserState.documentID(k)
            if let info = target.albums[k] { project.put(path: path, value: info.json(key: k, at: Self.now())) }
            else { project.remove(path: path) }
        }
        for p in Set(state.years.keys).union(target.years.keys) where state.years[p] != target.years[p] {
            if let y = target.years[p] { project.put(path: "years/" + p, value: ["year": y]) }
            else { project.remove(path: "years/" + p) }
        }
        state = target
        update()
    }

    // MARK: Actions of the user

    /// Puts a photo into a place, with the photos of the place in the given order.
    /// The order has all photos of the place and the photo itself.
    /// A photo that comes to the loose photos of another decade gets the middle year of that decade.
    /// The drops on the page and the order keys of the lightbox use this action.
    func put(_ photo: String, in place: Place, order: [String]) {
        guard order != photos(in: place) else { return }
        let from = sorting.place(of: photo)
        switch place {
        case .album(let key):
            perform(from == key ? "Järjestyksen muutos" : "Siirto albumiin") {
                if from != key { setPlace(photo, key) }
                writeAlbum(key) { $0.order = order }
            }
        case .loose(let decade):
            let same = from == loosePlace && Sorting.decade(sorting.estimate(photo)) == decade
            perform(same ? "Järjestyksen muutos" : "Siirto irtokuviin") {
                if Sorting.decade(sorting.estimate(photo)) != decade { writeYear(photo, decade + 5) }
                if from != loosePlace { setPlace(photo, loosePlace) }
                let these = Set(order)
                writeAlbum(looseOrderKey) { $0.order = $0.order.filter { !these.contains($0) } + order }
            }
        }
    }

    /// The photos of a place in the order of the page.
    func photos(in place: Place) -> [String] {
        switch place {
        case .album(let key): sorting.albums.first { $0.key == key }?.photos ?? []
        case .loose(let decade): timeline.first { $0.decade == decade }?.loose ?? []
        }
    }

    /// Moves a photo to the end of an album.
    func add(_ photo: String, to key: String) {
        guard sorting.place(of: photo) != key else { return }
        put(photo, in: .album(key), order: photos(in: .album(key)) + [photo])
    }

    /// Takes a photo out of its album. The photo becomes a loose photo.
    func removeFromAlbum(_ photo: String) {
        guard sorting.place(of: photo) != loosePlace else { return }
        perform("Poisto albumista") { setPlace(photo, loosePlace) }
    }

    /// Makes a photo a loose photo of a decade. A photo from another decade gets the middle year of the decade.
    /// The decade can be a decade with no albums and no photos.
    func move(_ photo: String, toDecade decade: Int) {
        perform("Siirto vuosikymmenelle") {
            if sorting.place(of: photo) != loosePlace { setPlace(photo, loosePlace) }
            if Sorting.decade(sorting.estimate(photo)) != decade { writeYear(photo, decade + 5) }
        }
    }

    func rename(album key: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != sorting.name(of: key) else { return }
        perform("Nimen muutos") { writeAlbum(key) { $0.name = n } }
    }

    /// Sets the year of an album from the text of the user. Gives false when the text has no possible date.
    @discardableResult
    func setYear(album key: String, from text: String) -> Bool {
        var info = state.albums[key] ?? AlbumInfo(name: sorting.name(of: key))
        guard info.setYear(from: text) else { return false }
        perform("Vuoden muutos") { writeAlbum(key) { $0 = info } }
        return true
    }

    /// Makes a new album from photos, with a free name "Uusi albumi", "Uusi albumi 2" and so on. Gives the key.
    @discardableResult
    func newAlbum(_ photos: [String], name: String? = nil) -> String {
        let used = Set(sorting.albums.map { sorting.name(of: $0.key) })
        let keys = Set(sorting.albums.map(\.key))
        func free(_ n: String) -> Bool { !used.contains(n) && !keys.contains(newAlbumPrefix + n) && state.albums[newAlbumPrefix + n] == nil }
        var n = name.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        if n.isEmpty || !free(n) {
            let stem = n.isEmpty ? "Uusi albumi" : n
            n = stem
            var i = 2
            while !free(n) { n = "\(stem) \(i)"; i += 1 }
        }
        let key = newAlbumPrefix + n
        var prev: [String: String] = [:]
        for p in photos { prev[p] = sorting.place(of: p) }
        perform("Uusi albumi") {
            for p in photos { setPlace(p, key) }
            writeAlbum(key) { $0.name = n; $0.order = photos; $0.prev = prev }
        }
        return key
    }

    /// Moves all photos of one album to the end of another album. A name that is not empty renames the result.
    func merge(_ source: String, into target: String, name: String? = nil) {
        guard source != target else { return }
        let a = photos(in: .album(source)), b = photos(in: .album(target))
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        perform("Albumien yhdistäminen") {
            for p in a { setPlace(p, target) }
            writeAlbum(target) { info in
                info.order = b + a
                if !n.isEmpty { info.name = n }
            }
        }
    }

    /// Removes an album. Its photos go back to their earlier places, or to the loose photos.
    func delete(album key: String) {
        let photos = photos(in: .album(key))
        let prev = state.albums[key]?.prev ?? [:]
        let existing = Set(sorting.albums.filter { !$0.photos.isEmpty }.map(\.key))
        perform("Albumin poisto") {
            for p in photos {
                var to = prev[p] ?? loosePlace
                if to == key || (to.hasPrefix(newAlbumPrefix) && !existing.contains(to)) { to = loosePlace }
                setPlace(p, to)
            }
        }
    }

    // MARK: Steps of the actions

    /// Puts a photo in an album, or in the loose photos with "none".
    private func setPlace(_ photo: String, _ key: String) {
        state.moves[photo] = key
        project.put(path: "moves/" + photo, value: ["to": key, "at": Self.now()])
        update()
    }

    /// Changes the settings of an album. A new settings document starts with the current name.
    private func writeAlbum(_ key: String, _ edit: (inout AlbumInfo) -> Void) {
        var info = state.albums[key] ?? AlbumInfo(name: sorting.name(of: key))
        edit(&info)
        state.albums[key] = info
        project.put(path: "groups/" + UserState.documentID(key), value: info.json(key: key, at: Self.now()))
        update()
    }

    /// Sets the year of a loose photo.
    private func writeYear(_ photo: String, _ year: Int) {
        state.years[photo] = year
        project.put(path: "years/" + photo, value: ["year": year])
        update()
    }
}

/// The place of a photo on the page: an album, or the loose photos of a decade.
enum Place: Hashable {
    case album(String)
    case loose(decade: Int)
}
