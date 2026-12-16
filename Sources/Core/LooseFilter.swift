import Foundation

/// A filter of the loose photos by colour, by decade or by topic. It follows the menu of the loose photos on the review page (Web/index.html).
struct LooseFilter: Equatable {
    /// One choice of the menu. Its id is the key of the review page: "", "bw", "col", "d1950" or "tlapset".
    struct Choice: Equatable, Identifiable {
        let id: String
        let title: String
        let count: Int
    }

    /// A group of choices in the menu, with its title.
    struct Group: Equatable, Identifiable {
        let title: String
        let choices: [Choice]
        var id: String { title }
    }

    /// The loose photos of one decade that the filter shows.
    struct Section: Equatable, Identifiable {
        let decade: Int
        let photos: [String]
        var id: Int { decade }
        var title: String { "\(decade)-luku" }
    }

    /// The topic tags of the grouping with their names on the review page.
    static let topics: [(tag: String, title: String)] = [
        ("lapset", "Lapset ja vauvat"), ("talvi", "Talvi ja lumi"), ("kesa", "Kesä ja luonto"),
        ("vesi", "Vesi ja järvet"), ("sisalla", "Sisäkuvat"), ("autot", "Autot ja kulkuneuvot"),
        ("juhla", "Juhlat ja kukat"), ("joukko", "Isot joukot"), ("elaimet", "Eläimet"),
    ]

    /// The id of the selected choice. An empty id shows all loose photos.
    var selection = ""

    init(selection: String = "") { self.selection = selection }

    /// True when a loose photo matches a choice. An unknown choice matches all photos.
    static func matches(_ photo: String, _ choice: String, _ sorting: Sorting) -> Bool {
        let bw = sorting.data.types[photo]?.isBlackAndWhite ?? false
        switch choice {
        case "bw": return bw
        case "col": return !bw
        case let c where c.hasPrefix("d"):
            guard let d = Int(c.dropFirst()) else { return true }
            return Sorting.decade(sorting.estimate(photo)) == d
        case let c where c.hasPrefix("t"):
            return sorting.data.tags[photo]?.contains(String(c.dropFirst())) ?? false
        default: return true
        }
    }

    /// The first choice of the menu: all loose photos.
    static func all(_ sorting: Sorting) -> Choice {
        Choice(id: "", title: "Kaikki irtokuvat", count: sorting.loose.count)
    }

    /// The groups of the menu with the counts of the photos in all loose photos.
    /// A choice with no photos is not included, but the selected choice always is.
    func groups(_ sorting: Sorting) -> [Group] {
        let loose = sorting.loose
        func choice(_ id: String, _ title: String) -> Choice? {
            let n = loose.filter { Self.matches($0, id, sorting) }.count
            return n > 0 || id == selection ? Choice(id: id, title: title, count: n) : nil
        }
        let decades = Set(loose.map { Sorting.decade(sorting.estimate($0)) }).sorted()
        let groups = [
            Group(title: "Väri", choices: [choice("bw", "Mustavalkoiset"), choice("col", "Värikuvat")].compactMap { $0 }),
            Group(title: "Aika", choices: decades.compactMap { choice("d\($0)", "\($0)-luku") }),
            Group(title: "Aihe", choices: Self.topics.compactMap { choice("t" + $0.tag, $0.title) }),
        ]
        return groups.filter { !$0.choices.isEmpty }
    }

    /// The loose photos that the filter shows, by decade. The order in a decade is the order of the time line:
    /// the order of the user first, then the estimated year. A decade with no shown photos is not included.
    func sections(_ timeline: [Decade], _ sorting: Sorting) -> [Section] {
        timeline.compactMap { d in
            let shown = d.loose.filter { Self.matches($0, selection, sorting) }
            return shown.isEmpty ? nil : Section(decade: d.decade, photos: shown)
        }
    }

    /// Puts the new order of the shown photos of a decade into the order of all loose photos of the decade.
    /// The hidden photos keep their places. The shown photos fill the places of the shown photos in the new order.
    /// A photo that is new in the decade gets a place after the shown photo before it in the new order.
    static func merge(_ all: [String], shown order: [String]) -> [String] {
        var result = all
        let set = Set(order)
        for (i, p) in order.enumerated() where !result.contains(p) {
            if let before = order[..<i].last(where: result.contains), let j = result.firstIndex(of: before) {
                result.insert(p, at: j + 1)
            } else if let j = result.firstIndex(where: set.contains) {
                result.insert(p, at: j)
            } else {
                result.append(p)
            }
        }
        var next = order.makeIterator()
        return result.map { set.contains($0) ? next.next()! : $0 }
    }
}

extension [Decade] {
    /// The time line without the loose photos. A decade with no albums goes away.
    var albumsOnly: [Decade] {
        compactMap { $0.years.isEmpty ? nil : Decade(decade: $0.decade, years: $0.years, loose: []) }
    }
}
