import Foundation
import Observation

/// Keeps the photo data and the changes of the user of one project, and makes the changes.
/// Each change goes to state.json at once. The form is the form of the earlier web page, so old projects stay readable.
/// Each change is one action of the user. The store gives each action its undo name, so the views only tell what the user did.
@Observable
final class Store {
    @ObservationIgnored let project: Project
    /// The undo manager of the window. A change without its own undo manager uses this one.
    @ObservationIgnored var undoManager: UndoManager?
    /// Runs before each action of the user. The view takes the focus from the search field here,
    /// so that ⌘Z goes to the undo manager of the window and not to the text of the field.
    @ObservationIgnored var willChange: () -> Void = {}
    /// Runs after an import, its undo and its redo. The project then has other photos, so the app reads their dates in Photos again.
    @ObservationIgnored var photosChanged: () -> Void = {}
    private(set) var data = PhotoData()
    private(set) var state = UserState()
    /// The albums and the loose photos now. The store makes it again after each change.
    private(set) var sorting = Sorting(data: PhotoData(), state: UserState())
    private(set) var timeline: [Decade] = []

    init(project: Project) {
        self.project = project
        reload()
    }

    /// Reads the project files again, for example after an import or a sync.
    func reload() {
        data = project.data() ?? PhotoData()
        state = UserState(json: project.snapshot())
        update()
    }

    /// Takes the result of a sync. The loose photos whose dates changed in Photos get the new years.
    /// The base is the photo data that the sync started from. When an import or its undo changed the data during the sync,
    /// the result is too old, and the store drops it. The next sync reads Photos again.
    /// This is no action of the user, so it has no undo.
    func take(_ new: PhotoData, ids: [String: String], from base: PhotoData, changed: Bool) {
        guard project.data() == base else { return }
        project.save(data: new, ids: ids)
        guard changed else { return }
        reload()
        let years = sorting.yearsChangedInPhotos(since: base.photosYears)
        guard !years.isEmpty else { return }
        var target = state
        target.years.merge(years) { $1 }
        restore(target)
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
    /// The actions below call this once. The steps inside an action change only the state.
    /// At the end, the action writes the changed documents and makes the sorting again.
    private func perform<T>(_ name: String, _ change: () -> T) -> T {
        willChange()
        let old = state
        let result = change()
        write(from: old)
        update()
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

    /// Puts the given state in the store and writes the documents that changed.
    func restore(_ target: UserState) {
        let old = state
        state = target
        write(from: old)
        update()
    }

    /// Writes the documents of the state that are different from the old state, and removes the documents that the state does not have.
    /// This is the only place that knows the paths of the documents in state.json.
    private func write(from old: UserState) {
        let now = Self.now()
        var documents: [Project.Document] = []
        /// Adds a document for each key whose value changed. A key without a value removes its document.
        func changes<V: Equatable>(_ collection: String, _ old: [String: V], _ new: [String: V],
                                   id: (String) -> String = { $0 }, json: (String, V) -> JSONValue) {
            for k in Set(old.keys).union(new.keys) where old[k] != new[k] {
                documents.append(Project.Document(collection: collection, id: id(k), value: new[k].map { json(k, $0) }))
            }
        }
        changes("moves", old.moves, state.moves) { _, to in ["to": .string(to), "at": .string(now)] }
        changes("groups", old.albums, state.albums, id: UserState.documentID) { k, info in info.json(key: k, at: now) }
        changes("years", old.years, state.years) { _, year in ["year": .number(Double(year))] }
        project.set(documents)
    }

    // MARK: Import

    /// Puts the result of an import in the project as one action that the user can undo.
    /// The undo writes back the photo data, the ids and the changes of the user from before the import.
    func replace(with forward: Project.Files, state target: UserState, name: String) {
        willChange()
        let back = project.files()
        let backState = state
        apply(forward, target)
        registerReplace(name, undo: undoManager, back: (back, backState), forward: (forward, target))
    }

    private func apply(_ files: Project.Files, _ target: UserState) {
        project.restore(files)
        data = files.data.flatMap(PhotoData.init(file:)) ?? PhotoData()
        restore(target)
        photosChanged()
    }

    private func registerReplace(_ name: String, undo: UndoManager?, back: (Project.Files, UserState), forward: (Project.Files, UserState)) {
        guard let undo else { return }
        undo.registerUndo(withTarget: self) { store in
            store.apply(back.0, back.1)
            store.registerReplace(name, undo: undo, back: forward, forward: back)
        }
        undo.setActionName(name)
    }

    // MARK: Actions of the user

    /// Puts some photos into a place in one action, with the photos of the place in the given order.
    /// The order has all photos of the place and all moved photos. The undo name has the count of the photos.
    /// A photo that comes to the loose photos of another decade gets the middle year of that decade.
    /// The drops on the time line and the order keys of the lightbox use this action.
    func put(_ group: [String], in place: Place, order: [String]) {
        guard !group.isEmpty, order != photos(in: place) else { return }
        let n = group.count
        switch place {
        case .album(let key):
            let moving = group.filter { sorting.place(of: $0) != key }
            perform(moving.isEmpty ? "Järjestyksen muutos" : GroupMove.name("Siirto albumiin", count: n)) {
                for p in moving { setPlace(p, key) }
                writeAlbum(key) { $0.order = order }
            }
        case .loose(let decade):
            let moving = group.filter { sorting.place(of: $0) != loosePlace }
            let other = group.filter { sorting.looseDating(of: $0).decade != decade }
            perform(moving.isEmpty && other.isEmpty ? "Järjestyksen muutos" : GroupMove.name("Siirto irtokuviin", count: n)) {
                for p in other { writeYear(p, decade + 5) }
                for p in moving { setPlace(p, loosePlace) }
                let these = Set(order)
                writeAlbum(looseOrderKey) { $0.order = $0.order.filter { !these.contains($0) } + order }
            }
        }
    }

    /// The photos of a place in the order of the time line.
    func photos(in place: Place) -> [String] {
        switch place {
        case .album(let key): sorting.album(key)?.photos ?? []
        case .loose(let decade): timeline.first { $0.decade == decade }?.loose ?? []
        }
    }

    /// Moves some photos to the end of an album in one action. The photos keep their order.
    func add(_ group: [String], to key: String) {
        let moving = group.filter { sorting.place(of: $0) != key }
        guard !moving.isEmpty else { return }
        put(moving, in: .album(key), order: GroupMove.order(photos(in: .album(key)), group: moving, atStart: false))
    }

    /// Takes some photos out of their albums in one action. The photos become loose photos. The loose photos of the group do not change.
    func removeFromAlbum(_ group: [String]) {
        let moving = group.filter { sorting.place(of: $0) != loosePlace }
        guard !moving.isEmpty else { return }
        perform(GroupMove.name("Poisto albumista", count: moving.count)) { for p in moving { setPlace(p, loosePlace) } }
    }

    /// Makes some photos loose photos of a decade in one action. A photo from another decade gets the middle year of the decade.
    /// The decade can be a decade with no albums and no photos.
    func move(_ group: [String], toDecade decade: Int) {
        let moving = group.filter { sorting.place(of: $0) != loosePlace }
        perform(GroupMove.name("Siirto vuosikymmenelle", count: group.count)) {
            for p in moving { setPlace(p, loosePlace) }
            // The year of a loose photo can be different from the year of its album. Make the sorting again before the test.
            update()
            for p in group where sorting.looseDating(of: p).decade != decade { writeYear(p, decade + 5) }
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
    /// The key usually is the prefix and the name. An album that got another name, or that the user removed, can still have that key.
    /// The new album then gets another key, but it keeps its name. Thus only the store can tell the key.
    @discardableResult
    func newAlbum(_ photos: [String], name: String? = nil) -> String {
        /// Gives the text, or the text with the first number that makes it free.
        func free(_ text: String, _ isUsed: (String) -> Bool) -> String {
            var result = text, i = 2
            while isUsed(result) { result = "\(text) \(i)"; i += 1 }
            return result
        }
        let names = Set(sorting.albumsWithPhotos.map { sorting.name(of: $0.key) })
        let wanted = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let n = free(wanted.isEmpty ? "Uusi albumi" : wanted, names.contains)
        let key = free(newAlbumPrefix + n) { sorting.album($0) != nil || state.albums[$0] != nil }
        var prev: [String: String] = [:]
        for p in photos { prev[p] = sorting.place(of: p) }
        perform("Uusi albumi") {
            for p in photos { setPlace(p, key) }
            writeAlbum(key) { $0.name = n; $0.order = photos; $0.prev = prev }
        }
        return key
    }

    /// Moves photos to the album that shows the name, or to a new album when no album has the name. Gives the key of a new album.
    @discardableResult
    func add(_ group: [String], toAlbumNamed name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let album = sorting.albumsWithPhotos.first(where: { sorting.name(of: $0.key) == n }) else { return newAlbum(group, name: n) }
        add(group, to: album.key)
        return nil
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
        let existing = Set(sorting.albumsWithPhotos.map(\.key))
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
    }

    /// Changes the settings of an album. A new settings document starts with the current name.
    private func writeAlbum(_ key: String, _ edit: (inout AlbumInfo) -> Void) {
        var info = state.albums[key] ?? AlbumInfo(name: sorting.name(of: key))
        edit(&info)
        state.albums[key] = info
    }

    private func writeYear(_ photo: String, _ year: Int) {
        state.years[photo] = year
    }
}

/// The place of a photo on the page: an album, or the loose photos of a decade.
enum Place: Hashable {
    case album(String)
    case loose(decade: Int)
}
