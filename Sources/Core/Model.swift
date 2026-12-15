import Foundation

/// The place of a photo that is in no album.
let loosePlace = "none"
/// The key of the user order of the loose photos. It is saved as an album document, but it is no album.
let looseOrderKey = "loose:order"

/// The prefix of the key of an album that the user made.
let newAlbumPrefix = "new:"

/// The photo data of a project: the result of the import and of the sync (data.json).
struct PhotoData {
    var title = ""
    /// The groups that the grouping found. The first photo of a group is the key of its album.
    var groups: [[String]] = []
    /// The photos that the grouping put in no group.
    var single: [String] = []
    /// The first names of the groups, in the order of the groups.
    var names: [String] = []
    var types: [String: PrintType] = [:]
    var tags: [String: [String]] = [:]
    var captions: [String: String] = [:]
    /// The photos that the source albums do not have now.
    var gone: [String] = []

    init() {}

    init(json: [String: Any]) {
        title = json["title"] as? String ?? ""
        groups = json["groups"] as? [[String]] ?? []
        single = json["single"] as? [String] ?? []
        names = json["names"] as? [String] ?? []
        for (photo, value) in json["type"] as? [String: [Any]] ?? [:] {
            if let type = PrintType(json: value) { types[photo] = type }
        }
        tags = json["tags"] as? [String: [String]] ?? [:]
        captions = json["cap"] as? [String: String] ?? [:]
        gone = json["gone"] as? [String] ?? []
    }
}

/// The size, the colour and the corners of a paper print.
struct PrintType: Hashable {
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

    init?(json: [Any]) {
        guard json.count >= 3, let long = (json[0] as? NSNumber)?.doubleValue, let short = (json[1] as? NSNumber)?.doubleValue,
              let colour = json[2] as? String else { return nil }
        self.init(long: long, short: short, colour: colour, corners: json.count > 3 ? json[3] as? String ?? "" : "")
    }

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
    /// A number that puts the dates in time order.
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
func jsNumber(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
}

/// Compares two strings as JavaScript compares them, by UTF-16 code units.
func jsLess(_ a: String, _ b: String) -> Bool {
    a.utf16.lexicographicallyPrecedes(b.utf16)
}

/// Reads an integer as the JavaScript parseInt reads it: the digits at the start, after spaces and a sign.
func jsParseInt(_ text: String) -> Int? {
    var s = Substring(text.drop { $0.isWhitespace })
    var sign = 1
    if let c = s.first, c == "-" || c == "+" { sign = c == "-" ? -1 : 1; s = s.dropFirst() }
    let digits = s.prefix { $0.isASCII && $0.isNumber }
    return Int(digits).map { $0 * sign }
}

/// Writes a count of photos: 1 kuva, 2 kuvaa.
func photoCount(_ n: Int) -> String { n == 1 ? "1 kuva" : "\(n) kuvaa" }
