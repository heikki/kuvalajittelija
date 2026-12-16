import Foundation

/// The selected small photos of the time line and of the side bar.
/// ⌘-click adds or removes one photo. ⇧-click adds the photos from the last clicked photo to the clicked photo in one strip.
/// The selection has no order. The order of the page gives the order of a move.
struct PhotoSelection: Equatable {
    private(set) var photos: Set<String> = []
    /// The last photo that a click added or removed. A ⇧-click starts its range here.
    private(set) var anchor: String?

    init() {}

    var isEmpty: Bool { photos.isEmpty }
    var count: Int { photos.count }
    func contains(_ photo: String) -> Bool { photos.contains(photo) }

    /// Adds the photo, or removes it when it is selected.
    mutating func toggle(_ photo: String) {
        if photos.remove(photo) == nil { photos.insert(photo) }
        anchor = photo
    }

    /// Adds the photos from the anchor to the photo in the group of the photo (an album or a decade of loose photos).
    /// An anchor outside the group adds only the photo. The anchor stays, so the next ⇧-click starts at the same photo.
    mutating func extend(to photo: String, in group: [String]) {
        guard let a = anchor, let i = group.firstIndex(of: a), let j = group.firstIndex(of: photo) else {
            photos.insert(photo)
            anchor = photo
            return
        }
        photos.formUnion(group[min(i, j)...max(i, j)])
    }

    mutating func clear() {
        photos = []
        anchor = nil
    }

    /// The selected photos in the order of the blocks of the page: the albums from the top, then the loose photos of the side bar.
    /// A selected photo that the page does not show comes last, in the order of its name.
    func ordered(in blocks: [[String]]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for block in blocks {
            for p in block where photos.contains(p) && seen.insert(p).inserted { result.append(p) }
        }
        return result + photos.subtracting(seen).sorted()
    }

    /// The photos that a drag or a menu of a photo moves: the whole selection in the order of the page when the photo is in a
    /// selection of more photos, else only the photo.
    func group(of photo: String, in blocks: [[String]]) -> [String] {
        photos.contains(photo) && photos.count > 1 ? ordered(in: blocks) : [photo]
    }
}

/// The order of a place after a drop of a group of photos.
enum GroupMove {
    /// Puts the group at the place of the lead photo in an order. The lead is the dragged photo, and the order has it at the drop place.
    /// The other photos of the order keep their order. The group keeps its own order.
    static func order(_ order: [String], lead: String, group: [String]) -> [String] {
        guard group.count > 1 else { return order }
        let moving = Set(group)
        var result: [String] = []
        for p in order {
            if p == lead { result += group } else if !moving.contains(p) { result.append(p) }
        }
        if !order.contains(lead) { result += group }
        return result
    }

    /// Puts the group at the start or at the end of the photos of a place.
    static func order(_ photos: [String], group: [String], atStart: Bool) -> [String] {
        let moving = Set(group)
        let others = photos.filter { !moving.contains($0) }
        return atStart ? group + others : others + group
    }

    /// The name of an undo action for some photos, for example ”Siirto albumiin (3 kuvaa)”. One photo gives the plain name.
    static func name(_ name: String, count: Int) -> String {
        count > 1 ? "\(name) (\(count) kuvaa)" : name
    }
}
