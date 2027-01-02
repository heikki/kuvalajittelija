import Foundation

/// An album that Photos has in the export folder now. The folder is the name of its subfolder, for example "1960-luku".
nonisolated struct ExportedAlbum: Equatable, Sendable {
    let id: String
    let name: String
    let folder: String
}

/// What an export writes to Photos, and what it tells the user.
nonisolated struct ExportPlan: Equatable, Sendable {
    struct Album: Equatable, Sendable {
        /// The key of the album in the project.
        let key: String
        let name: String
        /// The subfolder of the album, for example "1970-luku".
        let folder: String
        /// The Photos ids of the photos, in order.
        let photos: [String]
        /// The Photos id of the album to update, or nil for a new album.
        let existing: String?
    }

    struct Missing: Equatable, Sendable {
        let name: String
        let count: Int
    }

    /// The albums in year order. Two albums can have the same name.
    var albums: [Album] = []
    /// The albums that have photos that Photos does not have.
    var missing: [Missing] = []
    /// The albums of earlier exports that have no album in the project now. The export removes them from Photos. Their photos stay in the library.
    var removed: [ExportedAlbum] = []
    /// The other albums of the export folder that no album of the project matches.
    /// The user can have made them, so the export does not change them.
    var unknown: [ExportedAlbum] = []
}

extension Sorting {
    /// The export of the albums to Photos.
    /// The ids are the Photos ids of the photos that Photos has now, by the name of the photo.
    /// The written albums are the Photos ids of the albums of the earlier exports, by the key of the album.
    /// The albums in Photos are all albums of the export folder now.
    ///
    /// An album keeps its album in Photos also after a new name. An export of an older version did not keep the id,
    /// so an album without a known id takes an album with its name, first from its own subfolder.
    func exportPlan(ids: [String: String], written: [String: String] = [:], inPhotos: [ExportedAlbum] = []) -> ExportPlan {
        let items = albumsWithPhotos.enumerated()
            .map { (i: $0.offset, key: $0.element.key, photos: $0.element.photos, year: year(of: $0.element.key, photos: $0.element.photos)) }
            .sorted { $0.year != $1.year ? $0.year < $1.year : $0.i < $1.i }
            .map { (key: $0.key, name: name(of: $0.key), folder: decadeTitle(Self.decade($0.year)), photos: $0.photos) }

        var free = inPhotos
        var existing: [String: String] = [:]
        /// Gives each album without an album in Photos the first free one that matches. Two albums never get the same one.
        func match(_ matches: (_ key: String, _ name: String, _ folder: String, _ album: ExportedAlbum) -> Bool) {
            for e in items where existing[e.key] == nil {
                guard let i = free.firstIndex(where: { matches(e.key, e.name, e.folder, $0) }) else { continue }
                existing[e.key] = free.remove(at: i).id
            }
        }
        match { key, _, _, album in written[key] == album.id }
        match { _, name, folder, album in album.name == name && album.folder == folder }
        match { _, name, _, album in album.name == name }

        // Only an album that the app knows as its own can go away.
        let own = Set(written.values)
        var plan = ExportPlan(removed: free.filter { own.contains($0.id) }, unknown: free.filter { !own.contains($0.id) })
        for e in items {
            let photos = e.photos.compactMap { ids[$0] }
            if photos.count < e.photos.count { plan.missing.append(.init(name: e.name, count: e.photos.count - photos.count)) }
            if !photos.isEmpty { plan.albums.append(.init(key: e.key, name: e.name, folder: e.folder, photos: photos, existing: existing[e.key])) }
        }
        return plan
    }
}
