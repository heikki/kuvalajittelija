import Foundation

/// An album with its photos in the order of the user.
struct Album: Equatable, Identifiable {
    let key: String
    let photos: [String]
    var id: String { key }
}

/// One decade of the time line: the albums of each year, then the loose photos of the decade.
struct Decade: Equatable, Identifiable {
    let decade: Int
    let years: [YearRow]
    let loose: [String]
    var id: Int { decade }
    var title: String { decadeTitle(decade) }
}

struct YearRow: Equatable, Identifiable {
    let year: Int
    let albums: [Album]
    var id: Int { year }
}

struct ExportItem: Equatable, Codable {
    let name: String
    /// The subfolder of the album, for example "1970-luku".
    let decade: String
    let date: String
    let files: [String]
}

/// The albums and the loose photos that the photo data and the changes of the user give.
/// It follows the rules of the earlier web page, so that old projects give the same result.
struct Sorting {
    let data: PhotoData
    let state: UserState

    /// The photos of the project in the order of data.json. The photos that are gone are not included.
    let photos: [String]
    /// The place of each photo in data.json: the key of its group, or "none".
    let base: [String: String]
    /// All albums in the order of data.json, then the new albums. An album can be empty.
    let albums: [Album]
    /// The albums that have photos, in the order of albums. The views and the export show only these.
    let albumsWithPhotos: [Album]
    /// The photos in no album, in name order.
    let loose: [String]
    /// The typical year of each print type, from the years that the user gave to albums.
    let typeYears: [String: Int]

    private let albumIndex: [String: Int]
    private let originals: [String: [String]]
    private let groupNames: [String: String]
    private let captionDates: [String: CaptionDate]

    init(data: PhotoData, state: UserState) {
        self.data = data
        self.state = state
        var photos: [String] = [], base: [String: String] = [:]
        func add(_ photo: String, _ place: String) {
            if base.updateValue(place, forKey: photo) == nil { photos.append(photo) }
        }
        var originals: [String: [String]] = [:], groupNames: [String: String] = [:]
        for (i, g) in data.groups.enumerated() {
            guard let key = g.first else { continue }
            if originals[key] == nil { originals[key] = g }
            if groupNames[key] == nil, i < data.names.count { groupNames[key] = data.names[i] }
            for p in g { add(p, key) }
        }
        for p in data.single { add(p, loosePlace) }
        let gone = Set(data.gone)
        photos.removeAll { gone.contains($0) }
        for p in gone { base[p] = nil }
        self.photos = photos
        self.base = base
        self.originals = originals
        self.groupNames = groupNames
        captionDates = data.captions.compactMapValues { CaptionDate(caption: $0) }

        // The albums: the groups of data.json first, then the new places in the order of the photos.
        var keys: [String] = [], members: [String: [String]] = [:], loose: [String] = []
        for g in data.groups { if let k = g.first, members[k] == nil { keys.append(k); members[k] = [] } }
        for p in photos {
            let to = state.moves[p] ?? base[p]!
            if to == loosePlace { loose.append(p); continue }
            if members[to] == nil { keys.append(to); members[to] = [] }
            members[to]!.append(p)
        }
        albums = keys.map { k in
            let order = state.albums[k]?.order ?? []
            var index: [String: Int] = [:]
            for (i, p) in order.enumerated() where index[p] == nil { index[p] = i }
            let sorted = members[k]!.sorted { a, b in
                let ia = index[a] ?? 1_000_000, ib = index[b] ?? 1_000_000
                return ia != ib ? ia < ib : jsLess(a, b)
            }
            return Album(key: k, photos: sorted)
        }
        self.loose = loose.sorted(by: jsLess)
        albumsWithPhotos = albums.filter { !$0.photos.isEmpty }
        var albumIndex: [String: Int] = [:]
        for (i, a) in albums.enumerated() { albumIndex[a.key] = i }
        self.albumIndex = albumIndex

        // A year that the user gives to an album also dates the prints of the same type.
        var years: [String: [Int]] = [:]
        for a in albumsWithPhotos {
            if let y = state.albums[a.key]?.userYear {
                years[Self.mainType(originals[a.key] ?? a.photos, data.types), default: []].append(y)
            }
        }
        typeYears = years.mapValues { v in v.sorted()[v.count / 2] }
    }

    // MARK: Names and years

    /// The album with the key, or nil when no album has the key.
    func album(_ key: String) -> Album? { albumIndex[key].map { albums[$0] } }

    /// The albums with photos as keys and names, in the order of the names. The menus show this list.
    /// The album with the key of except is not in the list.
    func albumsByName(except: String? = nil) -> [(key: String, name: String)] {
        albumsWithPhotos.filter { $0.key != except }
            .map { (key: $0.key, name: name(of: $0.key)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The place of a photo now: an album key or "none".
    func place(of photo: String) -> String { state.moves[photo] ?? base[photo] ?? loosePlace }

    func name(of key: String) -> String {
        if let n = state.albums[key]?.name, !n.isEmpty { return n }
        if key.hasPrefix(newAlbumPrefix), key.count > newAlbumPrefix.count { return String(key.dropFirst(newAlbumPrefix.count)) }
        if let n = groupNames[key], !n.isEmpty { return n }
        return "Albumi"
    }

    func captionDate(of photo: String) -> CaptionDate? { captionDates[photo] }

    /// The date that most captions of an album give. A full date wins over a year.
    func captionDate(ofAlbum photos: [String]) -> CaptionDate? {
        var counts: [String: (date: CaptionDate, n: Int, first: Int)] = [:]
        for (i, p) in photos.enumerated() {
            guard let d = captionDates[p] else { continue }
            counts[d.text, default: (d, 0, i)].n += 1
        }
        return counts.values.min { a, b in
            if a.date.isFull != b.date.isFull { return a.date.isFull }
            if a.n != b.n { return a.n > b.n }
            if a.date.sort != b.date.sort { return a.date.sort < b.date.sort }
            return a.first < b.first
        }?.date
    }

    /// Estimates the year of a photo. The order: the year of the user, the caption, the typical year of the print type,
    /// and last the print size and colour. Prints of one size were made in one period.
    func estimate(_ photo: String) -> Int {
        if let y = state.years[photo] { return y }
        if let d = captionDates[photo] { return d.year }
        guard let t = data.types[photo] else { return 1975 }
        if let y = typeYears[t.name], y != 0 { return y }
        let l = t.long
        if t.isBlackAndWhite { return t.short < 65 ? 1955 : l < 90 ? 1962 : 1966 }
        return l < 84 ? 1968 : l < 95 ? 1975 : l < 110 ? 1978 : l < 126 ? 1982 : l < 140 ? 1985 : 1988
    }

    /// The estimated year of an album: the median of the estimates of the photos that the grouping found.
    func estimate(album key: String, photos: [String]) -> Int {
        let v = (originals[key] ?? photos).map(estimate).sorted()
        return v.isEmpty ? 1975 : v[v.count / 2]
    }

    /// The year of an album: the year of the user, the date of the captions, or the estimate.
    func year(of key: String, photos: [String]) -> Int {
        state.albums[key]?.userYear ?? captionDate(ofAlbum: photos)?.year ?? estimate(album: key, photos: photos)
    }

    /// The year text of an album on the page, for example "n. 1976" or "24.6.1976". Empty when there is only an estimate.
    func yearText(of key: String, photos: [String]) -> String {
        state.albums[key]?.userYearText ?? captionDate(ofAlbum: photos)?.text ?? ""
    }

    /// The year of a photo as the views show it, for example "1968" or "n. 1975".
    /// A photo in an album gives the label of the album.
    /// A loose photo gives the year of the user, the date of its caption, or the estimate.
    func yearLabel(ofPhoto photo: String) -> String {
        let place = place(of: photo)
        if place != loosePlace, let album = album(place) {
            return yearLabel(of: place, photos: album.photos).text
        }
        if let y = state.years[photo] { return String(y) }
        if let d = captionDate(of: photo) { return d.text }
        return "n. \(estimate(photo))"
    }

    /// The year of an album as the views show it: the year text, or the estimate, for example "n. 1975".
    /// isEstimate is true when the label is only the estimate.
    func yearLabel(of key: String, photos: [String]) -> (text: String, isEstimate: Bool) {
        let t = yearText(of: key, photos: photos)
        return t.isEmpty ? ("n. \(estimate(album: key, photos: photos))", true) : (t, false)
    }

    static func decade(_ year: Int) -> Int { Int((Double(year) / 10).rounded(.down)) * 10 }

    /// Reads a decade from a search text: "1950", "195", "50", "50-luku" or "1950-luku".
    /// Returns nil when the text is not a decade.
    static func decade(searching q: String) -> Int? {
        let digits = q.prefix { $0.isASCII && $0.isNumber }
        var rest = q.dropFirst(digits.count).lowercased()
        if rest.hasPrefix("-") { rest.removeFirst() }
        guard (2...4).contains(digits.count), ["", "luku", "l", "l.", "s"].contains(rest), var n = Int(digits) else { return nil }
        switch digits.count {
        case 2: n = n < 30 ? 2000 + n : 1900 + n
        case 3: n *= 10
        default: break
        }
        guard n % 10 == 0, (1850...2090).contains(n) else { return nil }
        return n
    }

    /// The print type that most photos have. A tie goes to the first type.
    static func mainType(_ photos: [String], _ types: [String: PrintType]) -> String {
        var counts: [String: Int] = [:], order: [String] = []
        for p in photos {
            let n = types[p]?.name ?? PrintType.unknownName
            if counts[n] == nil { order.append(n) }
            counts[n, default: 0] += 1
        }
        var best = order.first ?? PrintType.unknownName
        for n in order where counts[n]! > counts[best]! { best = n }
        return best
    }

    // MARK: Lists

    /// The albums with photos in time order.
    func sortedAlbums() -> [Album] {
        func key(_ a: Album) -> Double {
            if let info = state.albums[a.key], info.userYear != nil {
                if let s = info.sort, s != 0 { return s }
            } else if let c = captionDate(ofAlbum: a.photos), c.sort != 0 {
                return c.sort
            }
            return Double(year(of: a.key, photos: a.photos)) + 0.5
        }
        return albumsWithPhotos
            .map { ($0, key($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : jsLess($0.0.key, $1.0.key) }
            .map(\.0)
    }

    func timeline() -> [Decade] {
        var rows: [Int: [Album]] = [:], loosePhotos: [Int: [String]] = [:], looseIndex: [String: Int] = [:]
        for (i, p) in (state.albums[looseOrderKey]?.order ?? []).enumerated() where looseIndex[p] == nil { looseIndex[p] = i }
        for a in sortedAlbums() { rows[year(of: a.key, photos: a.photos), default: []].append(a) }
        for p in loose { loosePhotos[Self.decade(estimate(p)), default: []].append(p) }
        let decades = Set(rows.keys.map(Self.decade)).union(loosePhotos.keys).sorted()
        return decades.map { d in
            let years = rows.keys.filter { Self.decade($0) == d }.sorted().map { YearRow(year: $0, albums: rows[$0]!) }
            // The order of the user comes first. The other loose photos follow by the estimated year.
            let keys: [(photo: String, index: Int, year: Int)] = (loosePhotos[d] ?? []).map { ($0, looseIndex[$0] ?? Int.max, estimate($0)) }
            let l = keys.sorted { a, b -> Bool in
                if a.index != b.index { return a.index < b.index }
                if a.year != b.year { return a.year < b.year }
                return jsLess(a.photo, b.photo)
            }.map(\.photo)
            return Decade(decade: d, years: years, loose: l)
        }
    }

    /// The albums for the export to Photos, in year order. The date is the date of the user or of the captions.
    func exportPlan() -> [ExportItem] {
        albumsWithPhotos.enumerated()
            .map { (i: $0.offset, album: $0.element, year: year(of: $0.element.key, photos: $0.element.photos)) }
            .sorted { $0.year != $1.year ? $0.year < $1.year : $0.i < $1.i }
            .map { e in
                let date = state.albums[e.album.key]?.userDate ?? captionDate(ofAlbum: e.album.photos)?.text ?? ""
                return ExportItem(name: name(of: e.album.key), decade: decadeTitle(Self.decade(e.year)), date: date, files: e.album.photos)
            }
    }
}
