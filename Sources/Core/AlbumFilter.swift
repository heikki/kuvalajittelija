import Foundation

/// A filter of the albums: a topic and a search text. Both must match.
/// The topic looks at the name. The search text looks at the name, and a text with a digit also at the year.
struct AlbumFilter: Equatable {
    /// A topic of the albums. A name matches when the pattern finds a part of it.
    struct Topic: Identifiable {
        /// The pattern of the earlier web page. An empty pattern matches all albums.
        let pattern: String
        let title: String
        var id: String { pattern }

        private let regex: Regex<AnyRegexOutput>?

        init(_ pattern: String, _ title: String) {
            self.pattern = pattern
            self.title = title
            // The word boundary and the word characters are as in JavaScript.
            regex = pattern.isEmpty ? nil
                : try? Regex(pattern).ignoresCase().wordBoundaryKind(.simple).asciiOnlyWordCharacters()
        }

        func matches(_ name: String) -> Bool {
            guard let regex else { return true }
            return name.contains(regex)
        }
    }

    /// The topics of the earlier web page, and "Merkkipäivät". The first topic shows all albums.
    static let topics: [Topic] = [
        Topic("", "Kaikki albumit"),
        Topic("hautaj", "Hautajaiset"),
        Topic("hää|vihki", "Häät"),
        Topic("ristiäi|kaste", "Ristiäiset"),
        Topic("rippi", "Rippijuhlat"),
        Topic("vuotispäiv|vuotisjuhl|vuosijuhl|syntymäpäiv|synttär|nimipäiv|merkkipäiv", "Merkkipäivät"),
        Topic("joulu", "Joulu"),
        Topic("juhannus|liputus", "Juhannus ja liputus"),
        Topic("koir|eläin|hevo|poro|lehm", "Eläimet"),
        Topic("talvi|lumi|lume", "Talvi"),
        Topic(#"lapsi|lapset|vauva|pojat|kk\b"#, "Lapset ja vauvat"),
        Topic("muotokuv", "Muotokuvat"),
        // "ryhmäkuv" and not "ryhmä": the import names the groups "Ryhmä 1", "Ryhmä 2" and so on.
        Topic("kahvi|juhlasali|kylässä|ryhmäkuv", "Kahvit ja vierailut"),
    ]

    var topic = "" { didSet { if topic != oldValue { kept = [] } } }
    var text = "" { didSet { if text != oldValue { kept = [] } } }
    /// The keys of the new albums that show although their names do not match.
    /// Without this, an album that the user makes with the filter on goes out of view at once.
    /// The next change of the topic or of the text clears them.
    private(set) var kept: Set<String> = []

    init(topic: String = "", text: String = "") {
        self.topic = topic
        self.text = text
    }

    /// The search text as the filter compares it.
    var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// Shows an album until the next change of the filter.
    mutating func keep(_ key: String) {
        if isOn { kept.insert(key) }
    }

    /// True when the filter shows the album with the key and the name.
    func shows(_ key: String, name: String, year: String = "") -> Bool { kept.contains(key) || matches(name, year: year) }

    var isOn: Bool { !topic.isEmpty || !query.isEmpty }

    /// The year is the year text that the page shows, for example "n. 1974". A text without a digit does not look at it,
    /// because "n" would match each estimate.
    func matches(_ name: String, year: String = "") -> Bool {
        let q = query
        let inYear = q.contains(where: \.isNumber) && year.lowercased().contains(q)
        if !q.isEmpty && !name.lowercased().contains(q) && !inYear { return false }
        guard !topic.isEmpty else { return true }
        return (Self.topics.first { $0.pattern == topic } ?? Topic(topic, "")).matches(name)
    }

    /// The topics with the count of their albums in all albums. The search text does not change the counts.
    /// A topic with no albums is not included, but the selected topic and the first topic always are.
    func topicCounts(_ names: [String]) -> [(topic: Topic, count: Int)] {
        Self.topics.compactMap { t in
            let n = names.filter(t.matches).count
            return n > 0 || t.pattern.isEmpty || t.pattern == topic ? (t, n) : nil
        }
    }

    /// The albums of the time line that show, without the loose photos. The side bar shows the loose photos.
    /// A year with no albums goes away, and a decade with no years goes away.
    func apply(to timeline: [Decade], year: (Album) -> String = { _ in "" }, name: (String) -> String) -> [Decade] {
        timeline.compactMap { d in
            let years = !isOn ? d.years : d.years.compactMap { row -> YearRow? in
                let albums = row.albums.filter { shows($0.key, name: name($0.key), year: year($0)) }
                return albums.isEmpty ? nil : YearRow(year: row.year, albums: albums)
            }
            return years.isEmpty ? nil : Decade(decade: d.decade, years: years, loose: [])
        }
    }
}
