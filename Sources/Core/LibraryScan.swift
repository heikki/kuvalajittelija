import Foundation

/// The photos that the source albums have in Photos now, as plain data. Each photo is there once, in the order of the albums.
nonisolated struct LibraryScan: Sendable {
    struct Photo: Sendable {
        let name: String
        /// The Photos id.
        let id: String
        /// The titles of the source albums of the photo.
        var albums: [String]
        /// The year of the creation date in Photos.
        var year: Int?
        /// The caption in Photos. Nil when Photos has none.
        var caption: String?
    }

    private(set) var photos: [Photo] = []
    private var index: [String: Int] = [:]

    init() {}

    func contains(_ name: String) -> Bool { index[name] != nil }

    /// Adds a photo. A photo that is there already only gets the albums of the new one.
    mutating func add(_ photo: Photo) {
        if let i = index[photo.name] {
            photos[i].albums += photo.albums
        } else {
            index[photo.name] = photos.count
            photos.append(photo)
        }
    }
}

/// What the app reads from the image of a new photo.
nonisolated struct PhotoDetails: Sendable {
    var type: PrintType?
    var tags: [String] = []
    var caption: String?
}

/// What the sync knows about the photos that the project has already.
nonisolated struct KnownPhotos: Sendable {
    /// The years that the time line shows now.
    var shownYears: [String: Int]
    /// The captions of the files of the photos that captionsToCheck names. A photo without a caption in its file is not there.
    var fileCaptions: [String: String] = [:]
}

extension PhotoData {
    /// The names of the photos of the scan that the project does not have, in the order of the scan.
    nonisolated func newPhotos(in scan: LibraryScan) -> [String] {
        let known = known
        return scan.photos.map(\.name).filter { !known.contains($0) }
    }

    /// The known photos whose caption went away in Photos. The caption of the file decides for them.
    /// Photos can give no caption for a photo that it imported without the caption, and then the file has the correct text.
    /// The read of a file is slow, so the files of the other photos are not read.
    nonisolated func captionsToCheck(in scan: LibraryScan) -> [String] {
        let known = known
        return scan.photos.filter { known.contains($0.name) && $0.caption == nil && captions[$0.name] != nil }.map(\.name)
    }

    /// Takes the photos that the source albums have now.
    /// The new photos become loose photos. The photos that the source albums do not have any more become gone.
    /// The sync gives the known photos: they get their captions and their years from Photos.
    /// The import gives none: the known photos keep their captions and years until the next sync, which then sees what changed.
    /// Gives true when the time line can change.
    nonisolated mutating func merge(_ scan: LibraryScan, sources: [String], new: [String: PhotoDetails], known: KnownPhotos?, at time: Date = Date()) -> Bool {
        let old = self
        let fresh = newPhotos(in: scan), isNew = Set(fresh)

        addTypes(new.compactMapValues(\.type))
        var tags = tags, captions = captions
        for (name, details) in new {
            if !details.tags.isEmpty { tags[name] = details.tags }
            if let c = details.caption { captions[name] = c }
        }
        if let known {
            for p in scan.photos where !isNew.contains(p.name) {
                // The caption of Photos wins. A photo that never had a caption stays without one.
                if let c = p.caption { captions[p.name] = c } else if captions[p.name] != nil { captions[p.name] = known.fileCaptions[p.name] }
            }
        }
        self.tags = tags
        self.captions = captions
        addLoose(fresh, seen: Set(scan.photos.map(\.name)))

        var years: [String: Int] = [:]
        for p in scan.photos where known != nil || isNew.contains(p.name) { years[p.name] = p.year }
        readYears(years, shown: known?.shownYears ?? [:])

        albums = Dictionary(uniqueKeysWithValues: scan.photos.map { ($0.name, $0.albums) })
        self.sources = sources
        synced = time.timeIntervalSince1970
        return !fresh.isEmpty || self.captions != old.captions || gone != old.gone
            || firstYears != old.firstYears || photosYears != old.photosYears
    }
}
