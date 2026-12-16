import Foundation
import Observation

/// The edge of an album row under the pointer during a drag.
struct DropEdge: Equatable {
    let album: String
    let atStart: Bool
}

/// The drag of a photo or of an album on the page, from the start to the drop or to the release of the mouse button.
/// The drop targets tell the session what the pointer does. The views read the result.
/// Each value is observed alone, so a change of a highlight does not draw the photos again.
@Observable
final class DragSession {
    enum Item: Equatable {
        case photo(String)
        case album(String)
    }

    /// The shortest time between two changes of a drag preview. The photos need this time to move.
    static let previewInterval: TimeInterval = 0.12

    /// The dragged item. The drop targets read it.
    /// It stays after a release without a drop, until the next drag, because the drop call can come after the release.
    @ObservationIgnored private(set) var item: Item?
    /// The dragged item while the drag goes on. Its old place looks empty or faint.
    private(set) var lifted: Item?
    /// The drop targets under the pointer that show a highlight, with their counts.
    /// A strip and its album row give the same key, so the pointer can be on two targets with one key.
    private(set) var highlights: [String: Int] = [:]
    /// The edge of an album row under the pointer. The strip of the album shows the drop place at its start or end.
    private(set) var edge: DropEdge?
    /// The time of the last change of a drag preview.
    @ObservationIgnored private var previewTime: TimeInterval = -.infinity
    /// The photos that a photo drag moves, in the order of the page. The dragged photo is one of them.
    /// A drag of a selected photo moves the whole selection.
    @ObservationIgnored private(set) var group: [String] = []
    @ObservationIgnored private var groupSet: Set<String> = []

    init() {}

    /// The dragged photo.
    var photo: String? { if case .photo(let p) = item { return p }; return nil }
    /// The dragged album.
    var album: String? { if case .album(let a) = item { return a }; return nil }
    /// The photo whose old place looks empty.
    var liftedPhoto: String? { if case .photo(let p) = lifted { return p }; return nil }
    /// True when the photo is one of the photos of the photo drag that goes on. Its old place looks empty.
    func isLifted(_ photo: String) -> Bool {
        guard case .photo(let p) = lifted else { return false }
        return p == photo || groupSet.contains(photo)
    }
    /// The album that looks faint.
    var liftedAlbum: String? { if case .album(let a) = lifted { return a }; return nil }
    /// True while a drag goes on.
    var isActive: Bool { lifted != nil }

    func isHighlighted(_ key: String) -> Bool { (highlights[key] ?? 0) > 0 }

    /// Starts a drag. A photo drag moves the group, or only the photo when the group is empty.
    func begin(_ item: Item, group: [String] = []) {
        if case .photo(let p) = item { self.group = group.contains(p) ? group : [p] } else { self.group = [] }
        groupSet = Set(self.group)
        self.item = item
        lifted = item
        highlights = [:]
        edge = nil
    }

    /// The pointer comes on a drop target with a highlight.
    func enter(_ key: String) {
        highlights[key, default: 0] += 1
    }

    /// The pointer leaves a drop target with a highlight.
    func leave(_ key: String) {
        guard let n = highlights[key] else { return }
        highlights[key] = n > 1 ? n - 1 : nil
    }

    /// Sets the edge of an album row under the pointer, or no edge. Only a photo drag has an edge.
    func set(edge new: DropEdge?) {
        guard photo != nil || new == nil, edge != new else { return }
        edge = new
    }

    /// The pointer leaves the edge of an album row.
    func leaveEdge(of album: String) {
        if edge?.album == album { edge = nil }
    }

    /// Ends the drag after a drop.
    func drop() {
        item = nil
        release()
    }

    /// Ends the look of the drag when the mouse button is up and no drop came. The item stays for a late drop call.
    func release() {
        lifted = nil
        highlights = [:]
        edge = nil
    }

    /// The time to wait before a drag preview can change. Zero means at once.
    func previewWait(at now: TimeInterval) -> TimeInterval {
        max(0, previewTime + Self.previewInterval - now)
    }

    /// Records the change of a drag preview.
    func previewChanged(at now: TimeInterval) {
        previewTime = now
    }
}
