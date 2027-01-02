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
    /// The albums of the decade, in time order.
    var albums: [Album] { years.flatMap(\.albums) }
}

struct YearRow: Equatable, Identifiable {
    let year: Int
    let albums: [Album]
    var id: Int { year }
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

    private let albumIndex: [String: Int]
    /// The photos of each group that the grouping of an older version found, by the key of its album.
    let originals: [String: [String]]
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

    /// The caption of a photo, or nil when it has none or when it is only the year that the photo shows.
    func caption(of photo: String) -> String? {
        guard let text = data.captions[photo]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text == dating(of: photo).text ? nil : text
    }

    func captionDate(of photo: String) -> CaptionDate? { captionDates[photo] }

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

    // MARK: Lists

    /// The albums with photos in time order.
    func sortedAlbums() -> [Album] {
        func key(_ a: Album) -> Double {
            if let info = state.albums[a.key], info.userYear != nil, let s = info.sort, s != 0 { return s }
            return Double(dating(ofAlbum: a.key).year) + 0.5
        }
        return albumsWithPhotos
            .map { ($0, key($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : jsLess($0.0.key, $1.0.key) }
            .map(\.0)
    }

    func timeline() -> [Decade] {
        var rows: [Int: [Album]] = [:], loosePhotos: [Int: [String]] = [:], looseIndex: [String: Int] = [:]
        for (i, p) in (state.albums[looseOrderKey]?.order ?? []).enumerated() where looseIndex[p] == nil { looseIndex[p] = i }
        for a in sortedAlbums() { rows[dating(ofAlbum: a.key).year, default: []].append(a) }
        for p in loose { loosePhotos[looseDating(of: p).decade, default: []].append(p) }
        let decades = Set(rows.keys.map(Self.decade)).union(loosePhotos.keys).sorted()
        return decades.map { d in
            let years = rows.keys.filter { Self.decade($0) == d }.sorted().map { YearRow(year: $0, albums: rows[$0]!) }
            // The order of the user comes first. The other loose photos follow by the estimated year.
            let keys: [(photo: String, index: Int, year: Int)] = (loosePhotos[d] ?? []).map { ($0, looseIndex[$0] ?? Int.max, looseDating(of: $0).year) }
            let l = keys.sorted { a, b -> Bool in
                if a.index != b.index { return a.index < b.index }
                if a.year != b.year { return a.year < b.year }
                return jsLess(a.photo, b.photo)
            }.map(\.photo)
            return Decade(decade: d, years: years, loose: l)
        }
    }
}
