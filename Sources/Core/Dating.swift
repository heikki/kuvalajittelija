import Foundation

/// When a photo or an album is from, and how the app knows it.
/// The views, the time line and the write to Photos all use this one value, so they always agree.
struct Dating: Equatable {
    /// The user gave it, a caption gave it, or the app only estimates it.
    enum Source: Equatable {
        case user, caption, estimate
    }

    let source: Source
    let year: Int
    /// The text of the views, for example "24.6.1976", "n. 1972" or "1968". An estimate always starts with "n.".
    let text: String
    /// The date as the project writes it, for example "24.6.1976". Nil for an estimate that Photos must not get.
    private let dateText: String?

    /// The date for Photos. Only the write to Photos needs it, so it is read from the text only then.
    var date: PhotoDate? { dateText.flatMap { PhotoDate($0) } }

    var isEstimate: Bool { source == .estimate }
    var decade: Int { Sorting.decade(year) }

    private init(_ source: Source, _ year: Int, _ text: String, _ dateText: String?) {
        self.source = source; self.year = year; self.text = text; self.dateText = dateText
    }

    /// The year that the user gave to a loose photo.
    init(userYear year: Int) { self.init(.user, year, String(year), String(year)) }

    /// The date that the user gave to an album, or nil when there is none.
    init?(user album: AlbumInfo?) {
        guard let album, let year = album.userYear, let text = album.userYearText, let date = album.userDate else { return nil }
        self.init(.user, year, text, date)
    }

    init(caption: CaptionDate) { self.init(.caption, caption.year, caption.text, caption.text) }

    /// An estimate that is not known can show, but Photos does not get it.
    init(estimate year: Int, isKnown: Bool) { self.init(.estimate, year, "n. \(year)", isKnown ? String(year) : nil) }
}

extension Sorting {
    static var thisYear: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }

    /// The dating of a photo in its place.
    /// A photo in an album has the date that the user gave to the album. Without that date, it has the date of its caption,
    /// or the estimate of the album. A loose photo has its own dating.
    func dating(of photo: String) -> Dating {
        let key = place(of: photo)
        guard key != loosePlace, album(key) != nil else { return looseDating(of: photo) }
        let common = dating(ofAlbum: key)
        guard common.isEstimate else { return common }
        if let d = captionDate(of: photo) { return Dating(caption: d) }
        // A photo without a first year has no real estimate.
        return Dating(estimate: common.year, isKnown: data.firstYears[photo] != nil)
    }

    /// The dating that a photo has among the loose photos, also when it is in an album now.
    /// The order: the year of the user, the caption, and last the first year.
    /// The first year of a new photo is the year of its creation date in Photos. For a scanned photo, this is the year of the scan.
    /// A photo with no first year gets the year of today.
    func looseDating(of photo: String) -> Dating {
        if let y = state.years[photo] { return Dating(userYear: y) }
        if let d = captionDate(of: photo) { return Dating(caption: d) }
        let first = data.firstYears[photo]
        return Dating(estimate: first ?? Self.thisYear, isKnown: first != nil)
    }

    /// The dating of an album: the date of the user, or the estimate.
    /// An album does not take the date or the year of a caption. Only the user gives a date to an album.
    func dating(ofAlbum key: String) -> Dating {
        Dating(user: state.albums[key]) ?? Dating(estimate: estimate(ofAlbum: key), isKnown: true)
    }

    /// The estimated year of an album: the median of the years of its photos when Photos has their years.
    /// Before that, the median of the photos that the grouping of an older version found.
    /// The captions of the photos do not change the estimate of the album.
    private func estimate(ofAlbum key: String) -> Int {
        let photos = album(key)?.photos ?? []
        let inPhotos = photos.allSatisfy { data.firstYears[$0] != nil && data.firstYears[$0] == data.photosYears[$0] }
        let years = (inPhotos ? photos : originals[key] ?? photos).map { state.years[$0] ?? data.firstYears[$0] ?? Self.thisYear }.sorted()
        return years.isEmpty ? Self.thisYear : years[years.count / 2]
    }
}
