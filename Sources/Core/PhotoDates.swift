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
    /// True when the year is the estimate of the app: no user and no caption gave it.
    let isEstimate: Bool
    let photos: [String]
    /// The first and the last date that the photos have in Photos now.
    let now: ClosedRange<Date>?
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
    func shownDate(of photo: String) -> (date: PhotoDate, isEstimate: Bool)? {
        if let d = knownDate(of: photo) { return (d, false) }
        guard data.firstYears[photo] != nil else { return nil }
        let place = place(of: photo)
        let year = place == loosePlace ? estimate(photo) : estimate(album: place, photos: album(place)?.photos ?? [photo])
        return PhotoDate(String(year)).map { ($0, true) }
    }

    /// The dates to write to Photos: the albums in time order, then the loose photos in time order.
    /// The times are the creation dates in Photos now. A photo without a time is not in the library and is not included.
    /// A photo that has a correct date already is not included.
    func dateChanges(times: [String: Date], calendar: Calendar) -> [DateChange] {
        struct Target: Hashable { let date: PhotoDate, isEstimate: Bool }
        func target(_ p: String) -> Target? {
            guard let t = times[p], let d = shownDate(of: p), !d.date.agrees(with: t, in: calendar) else { return nil }
            return Target(date: d.date, isEstimate: d.isEstimate)
        }
        func change(_ id: String, _ album: String?, _ target: Target, _ photos: [String]) -> DateChange {
            let t = photos.compactMap { times[$0] }
            return DateChange(id: id, album: album, date: target.date, isEstimate: target.isEstimate, photos: photos,
                              now: t.min().map { $0...t.max()! })
        }
        var out: [DateChange] = []
        for a in sortedAlbums() {
            // The photos of an album without a date can have different dates in their captions.
            let byTarget = Dictionary(grouping: a.photos.filter { target($0) != nil }) { target($0)! }
            for t in byTarget.keys.sorted(by: { $0.date != $1.date ? $0.date < $1.date : !$0.isEstimate && $1.isEstimate }) {
                out.append(change("\(a.key)/\(t.date.text)/\(t.isEstimate)", name(of: a.key), t, byTarget[t]!))
            }
        }
        let dated = loose.compactMap { p in target(p).map { (photo: p, target: $0) } }
        out += dated.sorted { $0.target.date != $1.target.date ? $0.target.date < $1.target.date : jsLess($0.photo, $1.photo) }
            .map { change($0.photo, nil, $0.target, [$0.photo]) }
        return out
    }
}
