import Foundation

/// What the page shows: one decade or all years, and the filter of the albums.
/// A topic or a search text looks in all years. The user can then choose a decade of the result.
/// The page goes back to its decade when the filter goes off.
struct PageChoice: Equatable {
    /// The decade that the page shows, or nil for all years.
    private(set) var decade: Int?
    /// The decade from before the filter.
    private var before: Int?

    var filter = AlbumFilter() {
        didSet {
            guard filter.isOn != oldValue.isOn else { return }
            if filter.isOn {
                before = decade
                decade = nil
            } else if decade == nil {
                // A decade that the user chose during the filter stays.
                decade = before
            }
        }
    }

    init(decade: Int? = nil) { self.decade = decade }

    mutating func choose(_ decade: Int?) { self.decade = decade }

    /// True when the page has the titles of the decades: all years with no filter.
    var showsTitles: Bool { decade == nil && !filter.isOn }

    /// The decades that the page shows.
    func apply(to timeline: [Decade]) -> [Decade] {
        guard let decade else { return timeline }
        return timeline.filter { $0.decade == decade }
    }
}
