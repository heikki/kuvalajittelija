import Foundation

/// A date for a photo: a full date, a month or only a year.
/// Photos needs a full date. A month then gives its first day, and a year gives the first of January.
nonisolated struct PhotoDate: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int?
    let day: Int?

    /// Reads the date text of the project: "24.6.1976", "6.1976" or "1976".
    /// A date that the calendar does not have, for example 31.6.1976, keeps only the parts that are possible.
    init?(_ text: String) {
        let parts = text.split(separator: ".").map { Int($0) }
        guard (1...3).contains(parts.count), !parts.contains(nil), let year = parts.last! else { return nil }
        self.year = year
        let month = parts.count > 1 ? parts[parts.count - 2]! : nil
        self.month = month.flatMap { (1...12).contains($0) ? $0 : nil }
        if parts.count == 3, let m = self.month {
            let c = DateComponents(year: year, month: m, day: parts[0]!)
            day = c.isValidDate(in: Calendar(identifier: .gregorian)) ? parts[0]! : nil
        } else {
            day = nil
        }
    }

    /// The date that Photos gets, for example "1.1.1976".
    var text: String { "\(day ?? 1).\(month ?? 1).\(year)" }

    /// The time that Photos gets. Noon keeps the day correct when another time zone shows the photo.
    func time(in calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month ?? 1, day: day ?? 1, hour: 12))
    }

    /// True when a time agrees with all known parts. For example, each time in 1976 agrees with the year 1976.
    func agrees(with time: Date, in calendar: Calendar) -> Bool {
        let c = calendar.dateComponents([.year, .month, .day], from: time)
        return c.year == year && (month == nil || c.month == month) && (day == nil || c.day == day)
    }

    static func < (a: Self, b: Self) -> Bool {
        (a.year, a.month ?? 1, a.day ?? 1) < (b.year, b.month ?? 1, b.day ?? 1)
    }
}

extension Sorting {
    /// The known date of a photo, or nil when there is only an estimate.
    /// The order is the same as in the views: the date of the album, or the year of a loose photo, and then the caption.
    func knownDate(of photo: String) -> PhotoDate? {
        let place = place(of: photo)
        if place == loosePlace {
            if let y = state.years[photo] { return PhotoDate(String(y)) }
        } else if let d = state.albums[place]?.userDate {
            return PhotoDate(d)
        }
        return captionDate(of: photo).flatMap { PhotoDate($0.text) }
    }

    /// The date that the views show for a photo: the known date, or the estimated year of its album or of the loose photo.
    /// A photo without a first year has no real estimate, so it gives nil.
    func shownDate(of photo: String) -> PhotoDate? {
        if let d = knownDate(of: photo) { return d }
        guard data.firstYears[photo] != nil else { return nil }
        let place = place(of: photo)
        return PhotoDate(String(place == loosePlace ? estimate(photo) : estimate(album: place, photos: album(place)?.photos ?? [photo])))
    }

    /// The years that the views show, by the name of the photo.
    var shownYears: [String: Int] {
        Dictionary(uniqueKeysWithValues: photos.compactMap { p in shownDate(of: p).map { (p, $0.year) } })
    }

    /// The dates to write to Photos, by the name of the photo.
    /// The times are the creation dates in Photos now. A photo without a time is not in the library and is not included.
    /// A photo that has a correct date already is not included.
    func datesToWrite(times: [String: Date], calendar: Calendar) -> [String: PhotoDate] {
        var out: [String: PhotoDate] = [:]
        for p in photos {
            if let t = times[p], let d = shownDate(of: p), !d.agrees(with: t, in: calendar) { out[p] = d }
        }
        return out
    }

    /// The loose photos that must follow a change of the date in Photos, with the new years.
    /// The old years are the years in Photos before the last sync.
    /// A year that the user gave in this app and that is not in Photos yet wins over the change in Photos.
    func yearsChangedInPhotos(since old: [String: Int]) -> [String: Int] {
        var out: [String: Int] = [:]
        for p in loose {
            guard let before = old[p], let now = data.photosYears[p], before != now,
                  let known = knownDate(of: p), known.year != now,
                  state.years[p] == nil || state.years[p] == before else { continue }
            out[p] = now
        }
        return out
    }
}
