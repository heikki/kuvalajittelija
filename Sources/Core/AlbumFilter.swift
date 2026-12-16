import Foundation

/// A filter of the albums by their names: a topic and a search text. Both must match.
/// It follows the filter of the earlier web page.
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

    /// The topics of the earlier web page. The first topic shows all albums.
    static let topics: [Topic] = [
        Topic("", "Kaikki albumit"),
        Topic("hautaj", "Hautajaiset"),
        Topic("hää|vihki", "Häät"),
        Topic("ristiäi|kaste", "Ristiäiset"),
        Topic("rippi", "Rippijuhlat"),
        Topic("joulu", "Joulu"),
        Topic("juhannus|liputus", "Juhannus ja liputus"),
        Topic("koir|eläin|hevo|poro|lehm", "Eläimet"),
        Topic("talvi|lumi|lume", "Talvi"),
        Topic(#"lapsi|lapset|vauva|pojat|kk\b"#, "Lapset ja vauvat"),
        Topic("muotokuv", "Muotokuvat"),
        // "ryhmäkuv" and not "ryhmä": the import names the groups "Ryhmä 1", "Ryhmä 2" and so on.
        Topic("kahvi|juhlasali|kylässä|ryhmäkuv", "Kahvit ja vierailut"),
    ]

    /// The pattern of the selected topic.
    var topic = ""
    /// The search text.
    var text = ""

    init(topic: String = "", text: String = "") {
        self.topic = topic
        self.text = text
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// True when the filter hides albums.
    var isOn: Bool { !topic.isEmpty || !query.isEmpty }

    /// True when an album with this name shows.
    func matches(_ name: String) -> Bool {
        let q = query
        if !q.isEmpty && !name.lowercased().contains(q) { return false }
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

    /// The time line with only the albums that show. A year with no albums goes away.
    /// The loose photos stay, as on the earlier web page. A decade with no years and no loose photos goes away.
    func apply(to timeline: [Decade], name: (String) -> String) -> [Decade] {
        guard isOn else { return timeline }
        return timeline.compactMap { d in
            let years = d.years.compactMap { row -> YearRow? in
                let albums = row.albums.filter { matches(name($0.key)) }
                return albums.isEmpty ? nil : YearRow(year: row.year, albums: albums)
            }
            return years.isEmpty && d.loose.isEmpty ? nil : Decade(decade: d.decade, years: years, loose: d.loose)
        }
    }
}
