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

    /// The times to write to Photos, by the name of the photo. The order of the times is the order of the albums and of their photos.
    /// The times of the parameter are the creation dates in Photos now. A photo without a time is not in the library and is not included.
    /// A photo that has a correct date and a correct place in the order is not included.
    func timesToWrite(now: [String: Date], calendar: Calendar) -> [String: Date] {
        // The photos of each day, in the order of the time line: first the albums, then the loose photos.
        var days: [Date: [String]] = [:]
        // The latest day of the albums so far, for each year and for each month of a year.
        // A photo of an album can have an old caption. The photos after it must still come after the photos before it.
        var latest: [DateComponents: (day: Date, isFull: Bool)] = [:]
        func add(_ photo: String, inAlbum: Bool) {
            guard let time = now[photo], let date = shownDate(of: photo), let noon = date.time(in: calendar) else { return }
            var day = noon
            // An album with only a year can come after an album with a full date of the same year. It then gets the next day.
            if inAlbum, date.day == nil, let previous = latest[DateComponents(year: date.year, month: date.month)] {
                let next = previous.isFull ? calendar.date(byAdding: .day, value: 1, to: previous.day)! : previous.day
                day = date.agrees(with: next, in: calendar) ? next : previous.day
            }
            if inAlbum {
                let month = calendar.component(.month, from: day)
                for key in [DateComponents(year: date.year), DateComponents(year: date.year, month: month)] where latest[key].map({ $0.day <= day }) ?? true {
                    latest[key] = (day, date.day != nil)
                }
            }
            // A time in Photos that is more exact than the date of the time line stays.
            let isExact = date.agrees(with: time, in: calendar) && !calendar.isDate(time, inSameDayAs: noon) && !calendar.isDate(time, inSameDayAs: day)
            if !isExact { days[day, default: []].append(photo) }
        }
        let timeline = timeline()
        for album in timeline.flatMap(\.years).flatMap(\.albums) { for p in album.photos { add(p, inAlbum: true) } }
        for p in timeline.flatMap(\.loose) { add(p, inAlbum: false) }

        var out: [String: Date] = [:]
        for (noon, photos) in days {
            let start = calendar.startOfDay(for: noon), end = calendar.date(byAdding: .day, value: 1, to: start)!
            let old = photos.map { p in now[p].flatMap { $0 >= start && $0 < end ? $0.timeIntervalSince(start) : nil } }
            let new = DayOrder.times(old, noon: noon.timeIntervalSince(start), end: end.timeIntervalSince(start))
            for (i, p) in photos.enumerated() where new[i] != old[i] { out[p] = start.addingTimeInterval(new[i]) }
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

/// Gives times to the photos of one day, so that the times are in the order of the photos. It changes as few times as possible.
nonisolated enum DayOrder {
    /// The times are in seconds from the start of the day, in the order of the photos. A photo from another day has no time.
    /// The first photo of a new day gets noon, and the others follow one minute apart. A day with many photos has shorter steps.
    static func times(_ old: [Double?], noon: Double, end: Double) -> [Double] {
        let step = max(1, min(60, ((end - noon) / Double(old.count + 1)).rounded(.down)))
        let fresh = old.indices.map { noon + step * Double($0) }
        let kept = longestIncreasing(old)
        guard let first = kept.first, let last = kept.last else { return fresh }
        var out = old.map { $0 ?? 0 }
        /// Spreads the photos between two kept photos. Gives false when there is no space.
        func fill(_ range: Range<Int>, from a: Double, to b: Double) -> Bool {
            let space = (b - a) / Double(range.count + 1)
            guard range.isEmpty || space >= 2 else { return false }
            for (k, i) in range.enumerated() { out[i] = (a + space * Double(k + 1)).rounded(.down) }
            return true
        }
        var ok = fill(0..<first, from: max(0, old[first]! - step * Double(first + 1)), to: old[first]!)
        for (a, b) in zip(kept, kept.dropFirst()) { ok = ok && fill(a + 1..<b, from: old[a]!, to: old[b]!) }
        let after = old.count - last - 1
        ok = ok && fill(last + 1..<old.count, from: old[last]!, to: min(end, old[last]! + step * Double(after + 1)))
        return ok ? out : fresh
    }

    /// The places of the longest list of times that increase. Of equal lists, the one that starts first.
    static func longestIncreasing(_ times: [Double?]) -> [Int] {
        var tails: [Int] = [], before: [Int: Int] = [:]
        for (i, t) in times.enumerated() {
            guard let t else { continue }
            let n = tails.firstIndex { times[$0]! >= t } ?? tails.count
            if n > 0 { before[i] = tails[n - 1] }
            if n == tails.count { tails.append(i) } else if t < times[tails[n]]! { tails[n] = i }
        }
        var out: [Int] = [], i = tails.last
        while let k = i { out.append(k); i = before[k] }
        return out.reversed()
    }
}
