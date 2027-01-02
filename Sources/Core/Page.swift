import Foundation

/// What the window shows now: the decades with their albums, the loose photos of the side bar, and the menus with their counts.
/// All parts follow the same choice. Each part is made when a view reads it, so a view pays only for its own part.
struct Page {
    let choice: PageChoice
    let sorting: Sorting
    /// All decades, with no filter.
    let timeline: [Decade]

    // MARK: Albums

    /// The albums of all years that the filter shows. The loose photos are not included, because the side bar shows them.
    private var matches: [Decade] {
        choice.filter.apply(to: timeline) { sorting.yearLabel(of: $0.key, photos: $0.photos).text } name: { sorting.name(of: $0) }
    }

    private func shown(_ decades: [Decade]) -> [Decade] {
        guard let decade = choice.decade else { return decades }
        return decades.filter { $0.decade == decade }
    }

    /// The decades of the page with the albums that show.
    var decades: [Decade] { shown(matches) }

    /// The count of the albums of all years that the filter shows.
    var foundInAllYears: Int { matches.reduce(0) { $0 + $1.albums.count } }

    /// One decade in the side bar of the decades.
    struct Row: Equatable, Identifiable {
        let decade: Int
        /// The count of the photos in albums, and of the loose photos.
        let inAlbums: Int
        let loose: Int
        /// The count of the albums that the filter finds. It is 0 when no filter is on.
        let found: Int
        var id: Int { decade }
    }

    /// All decades with their counts.
    var rows: [Row] {
        let found = choice.filter.isOn ? Dictionary(uniqueKeysWithValues: matches.map { ($0.decade, $0.albums.count) }) : [:]
        return timeline.map { d in
            Row(decade: d.decade, inAlbums: d.albums.reduce(0) { $0 + $1.photos.count }, loose: d.loose.count, found: found[d.decade] ?? 0)
        }
    }

    /// The topics with the counts of their albums. A topic looks in all years, so its count is of all years.
    /// When the user chose a decade of the result, the counts are of the decade. The first choice always follows the decade.
    var topics: [(topic: AlbumFilter.Topic, title: String, count: Int)] {
        func names(_ decades: [Decade]) -> [String] { decades.flatMap(\.albums).map { sorting.name(of: $0.key) } }
        let here = names(shown(timeline))
        return choice.filter.topicCounts(choice.filter.isOn ? here : names(timeline)).map { t in
            guard t.topic.pattern.isEmpty else { return (t.topic, t.topic.title, t.count) }
            return (t.topic, choice.decade.map { "\($0)-luvun albumit" } ?? t.topic.title, here.count)
        }
    }

    // MARK: Loose photos

    /// The loose photos that the side bar shows, by decade.
    var looseSections: [LooseFilter.Section] { choice.looseFilter.sections(timeline, sorting, decade: choice.decade) }

    /// The menu of the side bar: the choice of all photos, the other choices, and the choice that is on.
    var looseMenu: (all: LooseFilter.Choice, groups: [LooseFilter.Group], now: LooseFilter.Choice) {
        let all = LooseFilter.all(sorting, decade: choice.decade)
        let groups = choice.looseFilter.groups(sorting, decade: choice.decade)
        return (all, groups, groups.flatMap(\.choices).first { $0.id == choice.looseFilter.selection } ?? all)
    }

    // MARK: Order of the photos

    /// The albums in the order of the page, then the sections of the side bar, with their photos.
    var blocks: [[String]] { decades.flatMap(\.albums).map(\.photos) + looseSections.map(\.photos) }

    /// The photos that the arrow keys go through: the album of the photo, or all loose photos that the side bar shows.
    func sequence(of photo: String) -> [String] {
        let place = sorting.place(of: photo)
        if place != loosePlace { return sorting.album(place)?.photos ?? [photo] }
        let shown = looseSections.flatMap(\.photos)
        return shown.contains(photo) ? shown : [photo]
    }

    /// A step from one large photo to another.
    enum Step {
        /// Some photos forward, or back with a negative number. The step stops at the first and at the last photo.
        case photos(Int)
        case first, last
        /// The first photo of the block below (1) or above (-1).
        case block(Int)
    }

    /// The photo after a step, or nil when the step goes nowhere.
    func photo(_ step: Step, from photo: String) -> String? {
        if case .block(let n) = step {
            let blocks = blocks
            guard let b = blocks.firstIndex(where: { $0.contains(photo) }), blocks.indices.contains(b + n) else { return nil }
            return blocks[b + n].first
        }
        let photos = sequence(of: photo)
        guard let i = photos.firstIndex(of: photo) else { return nil }
        let to = switch step {
        case .photos(let n): min(max(i + n, 0), photos.count - 1)
        case .first, .block: 0
        case .last: photos.count - 1
        }
        return to == i ? nil : photos[to]
    }

    /// The place of a photo and the new order of its shown photos when the photo moves some places. Nil when there is no space.
    /// An album and the loose photos of a decade keep their own orders. A loose photo moves among the shown photos of its section.
    func order(moving photo: String, by n: Int) -> (place: Place, photos: [String])? {
        let key = sorting.place(of: photo)
        var photos = key == loosePlace ? looseSections.first { $0.photos.contains(photo) }?.photos ?? [photo] : sequence(of: photo)
        guard let i = photos.firstIndex(of: photo), photos.indices.contains(i + n) else { return nil }
        photos.remove(at: i)
        photos.insert(photo, at: i + n)
        return (key == loosePlace ? .loose(decade: Sorting.decade(sorting.estimate(photo))) : .album(key), photos)
    }
}
