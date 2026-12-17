import Foundation

/// The settings of one album that the user changed: the name, the year and the photo order.
struct AlbumInfo: Equatable {
    var name = ""
    var status = ""
    var note = ""
    /// The year as the user wrote it. It can be empty.
    var year = ""
    /// The date as the page shows it, for example "24.6.1976" or "1976".
    var date = ""
    /// A number that puts the album in time order inside its year.
    var sort: Double?
    /// True when the user gave an approximate year.
    var approx = false
    var order: [String] = []
    /// The earlier places of the photos of a new album. A removed album gives its photos back to these places.
    var prev: [String: String] = [:]

    init(name: String = "") { self.name = name }

    init(json: JSONValue) {
        name = json["name"]?.string ?? ""
        status = json["status"]?.string ?? ""
        note = json["note"]?.string ?? ""
        if let y = json["year"]?.string { year = y } else if let y = json["year"]?.number { year = jsNumber(y) }
        date = json["date"]?.string ?? ""
        sort = json["sort"]?.number
        approx = json["approx"]?.bool ?? false
        order = json["order"]?.strings ?? []
        prev = (json["prev"]?.object ?? [:]).compactMapValues(\.string)
    }

    /// The year that the user gave, if it is a possible year.
    var userYear: Int? {
        guard let y = jsParseInt(year), y > 1850, y < 2100 else { return nil }
        return y
    }

    /// The date that the user gave, for example "24.6.1976" or "1976", without the mark of an approximate year.
    /// Nil when the user gave no possible year.
    var userDate: String? { userYear.map { date.isEmpty ? String($0) : date } }

    /// The year that the user gave as the page shows it, for example "n. 1976" or "24.6.1976".
    /// Nil when the user gave no possible year.
    var userYearText: String? { userDate.map { (approx ? "n. " : "") + $0 } }

    func json(key: String, at time: String) -> JSONValue {
        var d: [String: JSONValue] = ["name": .string(name), "status": .string(status), "note": .string(note), "key": .string(key), "at": .string(time)]
        if !year.isEmpty || !date.isEmpty { d["year"] = .string(year); d["date"] = .string(date); d["approx"] = .bool(approx) }
        if let sort { d["sort"] = .number(sort) }
        if !order.isEmpty { d["order"] = JSONValue(order) }
        if !prev.isEmpty { d["prev"] = JSONValue(prev) }
        return .object(d)
    }

    /// Reads a year from the text of the user, for example "24.6.1976", "6.1976", "1976" or "n. 1977".
    /// Gives nil when the text has no possible date. Empty text removes the year.
    mutating func setYear(from input: String) -> Bool {
        let v = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { year = ""; date = ""; approx = false; sort = nil; return true }
        guard let m = v.firstMatch(of: Self.datePattern), let y = m.output[3].substring.map(String.init) else { return false }
        var d = m.output[1].substring.flatMap { Int($0) }
        var mo = m.output[2].substring.flatMap { Int($0) }
        if d != nil && mo == nil { mo = d; d = nil }
        if let mo, !(1...12).contains(mo) { return false }
        if let d, !(1...31).contains(d) { return false }
        year = y
        date = (d.map { "\($0)." } ?? "") + (mo.map { "\($0)." } ?? "") + y
        sort = Double(Int(y)!) + ((mo.map(Double.init) ?? 6.5) - 1) / 12 + ((d.map(Double.init) ?? 15) - 1) / 372
        approx = v.contains(Self.approxPattern)
        return true
    }

    private static let datePattern = try! Regex(#"(?:(\d{1,2})\.)?(?:(\d{1,2})\.)?\s*(1[89]\d\d|20\d\d)"#).asciiOnlyDigits()
    private static let approxPattern = try! Regex(#"(^|\s)n\.|noin|~|\?|ehkä|ca"#).ignoresCase()
}

/// The changes of the user (state.json): the album settings, the moves of the photos and the years of loose photos.
struct UserState: Equatable {
    var albums: [String: AlbumInfo] = [:]
    /// The album key of each moved photo, or "none" for a loose photo.
    var moves: [String: String] = [:]
    var years: [String: Int] = [:]

    init() {}

    /// Reads the documents of state.json, by collection and id.
    init(json: [String: [String: JSONValue]]) {
        for (id, value) in json["groups"] ?? [:] where value.object != nil {
            albums[value["key"]?.string ?? id] = AlbumInfo(json: value)
        }
        for (photo, value) in json["moves"] ?? [:] {
            if let to = value["to"]?.string, !to.isEmpty { moves[photo] = to }
        }
        for (photo, value) in json["years"] ?? [:] {
            let y = value["year"]
            if let n = y?.int ?? y?.string.flatMap(jsParseInt), n != 0 { years[photo] = n }
        }
    }

    /// The document id of an album in state.json. Characters other than letters, digits and "-" become "_" and their code.
    static func documentID(_ key: String) -> String {
        var s = ""
        for u in key.utf16 {
            let c = Character(Unicode.Scalar(u) ?? "_")
            if u < 128, c.isLetter || c.isNumber || c == "-" { s.append(c) } else { s += "_\(u)" }
        }
        return s
    }
}
