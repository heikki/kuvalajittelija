import Foundation

let loosePlace = "none"
/// The key of the user order of the loose photos. It is saved as an album document, but it is no album.
let looseOrderKey = "loose:order"

let newAlbumPrefix = "new:"

/// The photo data of a project: the result of the import and of the sync (data.json).
/// The data keeps the whole file. A change of a value goes back to the file. The keys that this version does not know stay in the file.
nonisolated struct PhotoData: Equatable, Sendable {
    /// The file as JSON values.
    private(set) var json: [String: JSONValue]

    var title: String { didSet { json["title"] = JSONValue(title) } }
    /// The groups that the grouping of an older version found. The import makes no groups now. The first photo of a group is the key of its album.
    var groups: [[String]] { didSet { json["groups"] = JSONValue(groups) } }
    /// The photos in no group. The import and the sync add the new photos here.
    var single: [String] { didSet { json["single"] = JSONValue(single) } }
    /// The first names of the groups, in the order of the groups.
    var names: [String] { didSet { json["names"] = JSONValue(names) } }
    /// The print type of each photo. addTypes changes it.
    private(set) var types: [String: PrintType]
    var tags: [String: [String]] { didSet { json["tags"] = JSONValue(tags) } }
    var captions: [String: String] { didSet { json["cap"] = JSONValue(captions) } }
    /// The photos that the source albums do not have now.
    var gone: [String] { didSet { json["gone"] = JSONValue(gone) } }
    /// The Photos ids of the source albums.
    var sources: [String] { didSet { json["sources"] = JSONValue(sources) } }
    /// The titles of the source albums of each photo.
    var albums: [String: [String]] { didSet { json["albums"] = JSONValue(albums) } }
    /// The year of each photo that has no date from the user. A new photo gets the year of its date in Photos.
    /// The year changes only when the date in Photos changes, so that a photo keeps its place on the time line.
    private(set) var firstYears: [String: Int]
    /// The year that each photo had in Photos at the last import or sync.
    private(set) var photosYears: [String: Int]
    /// The time of the last import or sync, in seconds from 1970.
    var synced: Double? { didSet { json["synced"] = synced.map(JSONValue.number) } }

    init(json: [String: JSONValue] = [:]) {
        self.json = json
        func read<T: Decodable>(_ key: String, _ empty: T) -> T { (try? json[key]?.decode(T.self)) ?? empty }
        title = json["title"]?.string ?? ""
        groups = read("groups", [])
        single = read("single", [])
        names = read("names", [])
        types = (json["type"]?.object ?? [:]).compactMapValues(PrintType.init(json:))
        tags = read("tags", [:])
        captions = read("cap", [:])
        gone = read("gone", [])
        sources = read("sources", [])
        albums = read("albums", [:])
        firstYears = read("firstYears", [:])
        photosYears = read("photosYears", [:])
        synced = json["synced"]?.number
    }

    /// Reads data.json. Gives nil when the file is not a JSON object.
    init?(file: Data) {
        guard let json = JSONValue.object(from: file) else { return nil }
        self.init(json: json)
    }

    /// The bytes of data.json.
    var file: Data? { JSONValue.file(json) }

    /// The photos that the project knows, also those that are gone.
    var known: Set<String> { Set(groups.flatMap { $0 } + single) }

    /// Adds the new photos as loose photos.
    /// The known photos that the source albums do not have now (seen) become gone. A photo that comes back is no longer gone.
    mutating func addLoose(_ fresh: [String], seen: Set<String>) {
        gone = known.subtracting(seen).sorted()
        single = Set(single + fresh).sorted()
    }

    /// Takes the years that the photos have in Photos now.
    /// A new photo, and a photo whose year changed in Photos, gets the year from Photos. The other photos keep their years.
    /// Thus a scanned photo does not go to the year of the scan before its year is in Photos.
    /// The shown years are the years on the time line. A photo whose shown year is in Photos also gets the year from Photos.
    mutating func readYears(_ now: [String: Int], shown: [String: Int] = [:]) {
        for (photo, year) in now {
            let old = photosYears.updateValue(year, forKey: photo)
            if firstYears[photo] == nil || (old != nil && old != year) || shown[photo] == year { firstYears[photo] = year }
        }
        json["firstYears"] = JSONValue(firstYears)
        json["photosYears"] = JSONValue(photosYears)
    }

    /// Adds or changes the print types of some photos.
    mutating func addTypes(_ new: [String: PrintType]) {
        var o = json["type"]?.object ?? [:]
        for (photo, type) in new {
            types[photo] = type
            o[photo] = type.json
        }
        json["type"] = .object(o)
    }
}

/// The size, the colour and the corners of a paper print.
nonisolated struct PrintType: Hashable, Sendable {
    /// The long side in millimetres.
    var long: Double
    /// The short side in millimetres.
    var short: Double
    /// "värikuva" or "mustavalkoinen".
    var colour: String
    /// "pyöreät kulmat", "suorat kulmat" or empty.
    var corners: String

    init(long: Double, short: Double, colour: String, corners: String = "") {
        self.long = long; self.short = short; self.colour = colour; self.corners = corners
    }

    /// Reads the form of data.json: the long side, the short side, the colour and the corners.
    init?(json: JSONValue) {
        guard case .array(let a) = json, a.count >= 3, let long = a[0].number, let short = a[1].number, let colour = a[2].string else { return nil }
        self.init(long: long, short: short, colour: colour, corners: a.count > 3 ? a[3].string ?? "" : "")
    }

    var json: JSONValue { [.number(long), .number(short), .string(colour), .string(corners)] }

    var isBlackAndWhite: Bool { colour == "mustavalkoinen" }

    /// The name of the type, for example "88 × 125 mm · värikuva · pyöreät kulmat".
    /// Prints with the same name have the same type.
    var name: String {
        "\(jsNumber(long)) × \(jsNumber(short)) mm · \(colour)" + (corners.isEmpty ? "" : " · \(corners)")
    }

    static let unknownName = "Tuntematon koko"
}

/// A date that a caption gives. It can be a full date or only a year.
struct CaptionDate: Equatable {
    let year: Int
    /// The date as the page shows it, for example "23.5.1963" or "1963".
    let text: String
    let sort: Double

    var isFull: Bool { text.contains(".") }

    private static let fullDate = try! Regex(#"\b(\d{1,2})\.(\d{1,2})\.((?:18|19|20)\d\d)\b"#)
        .wordBoundaryKind(.simple).asciiOnlyWordCharacters().asciiOnlyDigits()
    private static let onlyYear = try! Regex(#"\b((?:18|19|20)\d\d)\b"#)
        .wordBoundaryKind(.simple).asciiOnlyWordCharacters().asciiOnlyDigits()

    /// Finds a full date such as 23.5.1963 in a caption. Without a full date, finds a year.
    init?(caption: String) {
        if let m = caption.firstMatch(of: Self.fullDate),
           let d = m.output[1].substring.flatMap({ Int($0) }), let mo = m.output[2].substring.flatMap({ Int($0) }),
           let y = m.output[3].substring.flatMap({ Int($0) }) {
            self.init(year: y, text: "\(d).\(mo).\(y)", sort: Double(y) + Double(mo - 1) / 12 + Double(d - 1) / 372)
        } else if let m = caption.firstMatch(of: Self.onlyYear), let y = m.output[1].substring.flatMap({ Int($0) }) {
            self.init(year: y, text: String(y), sort: Double(y) + 0.5)
        } else {
            return nil
        }
    }

    init(year: Int, text: String, sort: Double) {
        self.year = year; self.text = text; self.sort = sort
    }
}

/// Writes a number as JavaScript writes it: 52 and not 52.0.
nonisolated func jsNumber(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
}

/// Compares two strings as JavaScript compares them, by UTF-16 code units.
/// The import uses it outside the main actor.
nonisolated func jsLess(_ a: String, _ b: String) -> Bool {
    a.utf16.lexicographicallyPrecedes(b.utf16)
}

/// Reads an integer as the JavaScript parseInt reads it: the digits at the start, after spaces and a sign.
nonisolated func jsParseInt(_ text: String) -> Int? {
    var s = Substring(text.drop { $0.isWhitespace })
    var sign = 1
    if let c = s.first, c == "-" || c == "+" { sign = c == "-" ? -1 : 1; s = s.dropFirst() }
    let digits = s.prefix { $0.isASCII && $0.isNumber }
    return Int(digits).map { $0 * sign }
}

/// The name of a decade, for example "1970-luku".
func decadeTitle(_ decade: Int) -> String { "\(decade)-luku" }

func photoCount(_ n: Int) -> String { n == 1 ? "1 kuva" : "\(n) kuvaa" }
