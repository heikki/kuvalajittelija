import Foundation

/// What the user chose to see: one decade or all years, the filter of the albums, and the filter of the loose photos.
/// A topic or a search text looks in all years. The user can then choose a decade of the result.
/// The page goes back to its decade when the filter goes off.
struct PageChoice: Equatable {
    /// The decade that the page shows, or nil for all years.
    private(set) var decade: Int? {
        // The side bar of a decade has only the loose photos of the decade, so the choice of another decade goes away.
        didSet { if decade != nil, looseFilter.isDecade { looseFilter.selection = "" } }
    }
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

    /// The filter of the loose photos in the side bar. The menu of the side bar sets it.
    var looseFilter = LooseFilter()

    init(decade: Int? = nil) { self.decade = decade }

    mutating func choose(_ decade: Int?) { self.decade = decade }

    /// True when the page has the titles of the decades: all years with no filter.
    var showsTitles: Bool { decade == nil && !filter.isOn }

    /// The page that the choice gives. The timeline is the time line of the sorting.
    func page(of sorting: Sorting, _ timeline: [Decade]) -> Page { Page(choice: self, sorting: sorting, timeline: timeline) }
}
