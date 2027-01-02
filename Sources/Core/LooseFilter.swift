import Foundation

/// A filter of the loose photos by colour, by decade or by topic. It follows the menu of the loose photos on the earlier web page.
struct LooseFilter: Equatable {
    /// One choice of the menu. Its id is the key of the earlier web page: "", "bw", "col", "d1950" or "tlapset".
    struct Choice: Equatable, Identifiable {
        let id: String
        let title: String
        let count: Int
    }

    struct Group: Equatable, Identifiable {
        let title: String
        let choices: [Choice]
        var id: String { title }
    }

    /// The loose photos of one decade that the filter shows. When the side bar shows one decade,
    /// its colour photos and its black and white photos are apart.
    struct Section: Equatable, Identifiable {
        let decade: Int
        var blackAndWhite: Bool? = nil
        let photos: [String]
        var id: String { "\(decade)" + (blackAndWhite.map { $0 ? "bw" : "col" } ?? "") }
        var title: String { blackAndWhite.map { $0 ? "Mustavalkoiset" : "Värikuvat" } ?? decadeTitle(decade) }
    }

    /// The topic tags of the grouping with their names on the earlier web page.
    static let topics: [(tag: String, title: String)] = [
        ("lapset", "Lapset ja vauvat"), ("talvi", "Talvi ja lumi"), ("kesa", "Kesä ja luonto"),
        ("vesi", "Vesi ja järvet"), ("sisalla", "Sisäkuvat"), ("autot", "Autot ja kulkuneuvot"),
        ("juhla", "Juhlat ja kukat"), ("joukko", "Isot joukot"), ("elaimet", "Eläimet"),
    ]

    /// The id of the selected choice. An empty id shows all loose photos.
    var selection = ""

    /// True when the filter shows only the photos of one decade.
    var isDecade: Bool { selection.hasPrefix("d") }

    init(selection: String = "") { self.selection = selection }

    /// True when a loose photo matches a choice. An unknown choice matches all photos.
    static func matches(_ photo: String, _ choice: String, _ sorting: Sorting) -> Bool {
        let bw = isBlackAndWhite(photo, sorting)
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

    /// The first choice of the menu: all loose photos, or all loose photos of a decade.
    static func all(_ sorting: Sorting, decade: Int? = nil) -> Choice {
        Choice(id: "", title: decade.map { "\($0)-luvun irtokuvat" } ?? "Kaikki irtokuvat", count: loose(sorting, decade).count)
    }

    private static func loose(_ sorting: Sorting, _ decade: Int?) -> [String] {
        guard let decade else { return sorting.loose }
        return sorting.loose.filter { Sorting.decade(sorting.estimate($0)) == decade }
    }

    static func isBlackAndWhite(_ photo: String, _ sorting: Sorting) -> Bool {
        sorting.data.types[photo]?.isBlackAndWhite ?? false
    }

    /// The groups of the menu with the counts of the photos in all loose photos.
    /// A choice with no photos is not included, but the selected choice always is.
    /// With a decade, the counts are the counts of the decade, and the menu has no decades.
    func groups(_ sorting: Sorting, decade: Int? = nil) -> [Group] {
        let loose = Self.loose(sorting, decade)
        func choice(_ id: String, _ title: String) -> Choice? {
            let n = loose.filter { Self.matches($0, id, sorting) }.count
            return n > 0 || id == selection ? Choice(id: id, title: title, count: n) : nil
        }
        let decades = decade == nil ? Set(loose.map { Sorting.decade(sorting.estimate($0)) }).sorted() : []
        let groups = [
            Group(title: "Väri", choices: [choice("bw", "Mustavalkoiset"), choice("col", "Värikuvat")].compactMap { $0 }),
            Group(title: "Aika", choices: decades.compactMap { choice("d\($0)", decadeTitle($0)) }),
            Group(title: "Aihe", choices: Self.topics.compactMap { choice("t" + $0.tag, $0.title) }),
        ]
        return groups.filter { !$0.choices.isEmpty }
    }

    /// The loose photos that the filter shows, by decade. The order in a decade is the order of the time line:
    /// the order of the user first, then the estimated year. A decade with no shown photos is not included.
    /// With a decade, the sections are the colour photos and the black and white photos of the decade.
    func sections(_ timeline: [Decade], _ sorting: Sorting, decade: Int? = nil) -> [Section] {
        let sections = timeline.filter { decade == nil || $0.decade == decade }.flatMap { d in
            let shown = d.loose.filter { Self.matches($0, selection, sorting) }
            guard decade != nil else { return [Section(decade: d.decade, photos: shown)] }
            return [false, true].map { bw in
                Section(decade: d.decade, blackAndWhite: bw, photos: shown.filter { Self.isBlackAndWhite($0, sorting) == bw })
            }
        }
        return sections.filter { !$0.photos.isEmpty }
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
