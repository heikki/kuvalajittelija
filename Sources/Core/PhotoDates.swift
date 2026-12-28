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

/// Some photos that get one date in Photos: the photos of an album, or one loose photo.
struct DateChange: Identifiable, Equatable {
    let id: String
    /// The name of the album. Nil for a loose photo.
    let album: String?
    let date: PhotoDate
    let photos: [String]
    /// The first and the last date that the photos have in Photos now.
    let now: ClosedRange<Date>?
}

extension Sorting {
    /// The known date of a photo, or nil when there is only an estimate from the creation date.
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

    /// The dates to write to Photos: the albums in time order, then the loose photos in time order.
    /// The times are the creation dates in Photos now. A photo without a time is not in the library and is not included.
    /// A photo that has a correct date already is not included.
    func dateChanges(times: [String: Date], calendar: Calendar) -> [DateChange] {
        func date(_ p: String) -> PhotoDate? {
            guard let t = times[p], let d = knownDate(of: p), !d.agrees(with: t, in: calendar) else { return nil }
            return d
        }
        func change(_ id: String, _ album: String?, _ date: PhotoDate, _ photos: [String]) -> DateChange {
            let t = photos.compactMap { times[$0] }
            return DateChange(id: id, album: album, date: date, photos: photos, now: t.min().map { $0...t.max()! })
        }
        var out: [DateChange] = []
        for a in sortedAlbums() {
            // The photos of an album without a date can have different dates in their captions.
            let byDate = Dictionary(grouping: a.photos.filter { date($0) != nil }) { date($0)! }
            for d in byDate.keys.sorted() { out.append(change("\(a.key)/\(d.text)", name(of: a.key), d, byDate[d]!)) }
        }
        let dated = loose.compactMap { p in date(p).map { (photo: p, date: $0) } }
        out += dated.sorted { $0.date != $1.date ? $0.date < $1.date : jsLess($0.photo, $1.photo) }
            .map { change($0.photo, nil, $0.date, [$0.photo]) }
        return out
    }
}
