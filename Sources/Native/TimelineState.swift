import AppKit
import Combine
import SwiftUI

/// The state of the time line that is not in the project files: what is open and what is in edit.
@Observable
final class TimelineState {
    /// The state of the time line in the window. The window reads the drop place from it.
    @ObservationIgnored static weak var current: TimelineState?

    /// The open album. One album can be open at a time.
    var openAlbum: String?
    /// The album whose name field gets the focus.
    var renaming: String?
    var lightbox: String?
    /// The drag of a photo or of an album. The old place of a dragged photo looks empty for the whole drag,
    /// so the photo never shows in two places. The small photos do not zoom under the pointer during a drag.
    @ObservationIgnored let drag: DragSession
    /// The steps of a drag in the view and the flights of the drag picture.
    @ObservationIgnored let dragging: Dragging
    /// The pinch of the small photos.
    @ObservationIgnored let pinch: Pinch

    init() {
        let frames = PhotoFrames(), drag = DragSession()
        self.frames = frames
        self.drag = drag
        pinch = Pinch(frames: frames)
        dragging = Dragging(drag: drag, frames: frames)
        dragging.endSearch = { [weak self] in self?.endSearch() }
    }
    /// The filter of the albums by name and topic. The top bar sets it.
    /// The filter is a state of the view. It is not a change of the user, so undo does not go back through it.
    var filter = AlbumFilter()
    /// True while the search field has the focus. The search field keeps this value the same as its focus.
    var searching = false

    /// Removes the focus from the search field.
    /// Then ⌘Z and ⇧⌘Z go to the undo manager of the window, not to the text of the field.
    /// The store calls this before each change of the user. Other steps that leave the field call it too.
    func endSearch() {
        if searching { searching = false }
    }

    /// The decades of the page: the albums that the filter shows. The loose photos are in the side bar.
    func timeline(_ store: Store) -> [Decade] {
        let sorting = store.sorting
        return filter.apply(to: store.timeline) { sorting.name(of: $0) }.albumsOnly
    }

    /// The filter of the loose photos in the side bar. The menu of the side bar sets it.
    var looseFilter = LooseFilter()

    /// The loose photos that the side bar shows, by decade.
    func looseSections(_ store: Store) -> [LooseFilter.Section] {
        looseFilter.sections(store.timeline, store.sorting)
    }

    /// The shown loose photos of the decade of a photo, in the order of the side bar. The lightbox moves a photo in this list.
    func looseGroup(of photo: String, _ store: Store) -> [String] {
        let d = Sorting.decade(store.sorting.estimate(photo))
        return looseSections(store).first { $0.decade == d }?.photos ?? [photo]
    }

    /// Puts some loose photos into a decade in one action, with the shown photos of the decade in the given order.
    /// The hidden photos keep their places.
    func putLoose(_ group: [String], decade: Int, shown order: [String], _ store: Store) {
        let all = store.photos(in: .loose(decade: decade))
        store.put(group, in: .loose(decade: decade), order: LooseFilter.merge(all, shown: order))
    }

    // MARK: Selection

    /// The selected small photos. The selection is not observed: each small photo gets the changes as events,
    /// so a click redraws only the photos whose mark changes.
    @ObservationIgnored private(set) var selection = PhotoSelection()
    /// The photos whose selection mark changes.
    @ObservationIgnored let selectionEvents = PassthroughSubject<Set<String>, Never>()
    /// The albums of the page and the loose photos of the side bar, in the order of the page. The time line sets it.
    @ObservationIgnored var pageBlocks: () -> [[String]] = { [] }
    @ObservationIgnored private var escape: Any?

    /// Changes the selection and tells the photos whose mark changes.
    func select(_ change: (inout PhotoSelection) -> Void) {
        let old = selection.photos
        change(&selection)
        let changed = old.symmetricDifference(selection.photos)
        if !changed.isEmpty { selectionEvents.send(changed) }
    }

    /// A click on a small photo. ⌘-click adds or removes the photo. ⇧-click adds the photos from the last clicked photo in the same strip.
    /// A plain click clears a selection. Without a selection, a plain click opens the lightbox.
    func click(_ photo: String) {
        endSearch()
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            select { $0.toggle(photo) }
        } else if flags.contains(.shift) {
            let group = pageBlocks().first { $0.contains(photo) } ?? [photo]
            select { $0.extend(to: photo, in: group) }
        } else if !selection.isEmpty {
            select { $0.clear() }
        } else {
            show(photo)
        }
    }

    /// The photos that a drag or the menu of a photo moves: the selection in the order of the page, or only the photo.
    func group(of photo: String) -> [String] {
        selection.group(of: photo, in: pageBlocks())
    }

    /// Esc clears the selection. A text field and the lightbox keep their own Esc.
    func watchEscape() {
        guard escape == nil else { return }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, !self.selection.isEmpty, self.lightbox == nil, !self.drag.isActive,
                  !(event.window?.firstResponder is NSText) else { return event }
            self.select { $0.clear() }
            return nil
        }
    }

    /// Scrolls the side bar to a view id with an anchor. The side bar sets it.
    @ObservationIgnored var scrollSidebar: (String, UnitPoint) -> Void = { _, _ in }

    /// The small photo under the pointer. The page finds it, not each photo, because a hover area for each photo
    /// makes each scroll and each layout of the page slower.
    @ObservationIgnored private(set) var hovered: String?
    /// Tells a small photo that the pointer comes on it (true) or leaves it (false).
    @ObservationIgnored let hoverEvents = PassthroughSubject<(String, Bool), Never>()

    /// Finds the small photo under the pointer and tells the photos about a change.
    /// The pointer moves, the page scrolls, a strip scrolls or the layout changes. During a pinch nothing changes.
    func updateHover() {
        guard !pinch.isActive else { return }
        let now = lightbox == nil ? frames.photoUnderPointer : nil
        guard now != hovered else { return }
        if let old = hovered { hoverEvents.send((old, false)) }
        hovered = now
        if let now { hoverEvents.send((now, true)) }
    }

    /// The zoom that the small photo of the lightbox takes at once when the lightbox closes.
    var settle: Settle?
    /// The zoom of the small photo when the lightbox opens. The open flight starts from it.
    @ObservationIgnored var openZoom: CGFloat = 1.25
    /// The places of the small photos. The lightbox flies from them.
    @ObservationIgnored let frames: PhotoFrames

    /// The photo that the page shows behind the lightbox. The strip of the photo scrolls the page to it when it is not in view.
    var follow: Follow?
    @ObservationIgnored private var serial = 0
    /// Scrolls the page to a view id with an anchor. The time line sets it.
    @ObservationIgnored var scrollPage: (String, UnitPoint) -> Void = { _, _ in }

    /// A request to bring a photo into view. The serial number makes each request a change, also for the same photo.
    struct Follow: Equatable {
        let photo: String
        let animated: Bool
        let serial: Int
    }

    /// Brings the small copy of a photo into view on the page.
    func follow(_ photo: String, animated: Bool) {
        serial += 1
        follow = Follow(photo: photo, animated: animated, serial: serial)
    }

    /// Shows another photo in the lightbox. The page behind follows it, so that the close flight lands in view.
    /// During the repeat of a held key, the page follows only after the last step. Each scroll of the page costs time.
    func go(to photo: String, repeated: Bool = false) {
        lightbox = photo
        followLater?.cancel()
        followLater = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(repeated ? 0.15 : 0)) } catch { return }
            self?.follow(photo, animated: true)
        }
    }
    /// The follow of the page that waits for the end of a key repeat.
    @ObservationIgnored private var followLater: Task<Void, Never>?

    /// Opens the lightbox. The photo flies from its small copy.
    func show(_ photo: String) {
        // Read the zoom now. The small photo can lose the pointer and change its zoom before the flight starts.
        openZoom = frames.zoom(photo)
        endSearch()
        lightbox = photo
    }

    /// The albums in the order of the page, then the decades of the side bar, with their photos.
    func blocks(_ store: Store) -> [[String]] {
        timeline(store).flatMap { d in d.years.flatMap { $0.albums.map(\.photos) } } + looseSections(store).map(\.photos)
    }

    /// The photos that the arrow keys go through: the album of the photo, or all loose photos that the side bar shows.
    func sequence(of photo: String, _ store: Store) -> [String] {
        let sorting = store.sorting
        let place = sorting.place(of: photo)
        if place != loosePlace { return sorting.album(place)?.photos ?? [photo] }
        let shown = looseSections(store).flatMap(\.photos)
        return shown.contains(photo) ? shown : [photo]
    }

    /// Joins an album to another album and opens the result.
    func join(_ source: String, into target: String, _ store: Store) {
        guard source != target else { return }
        store.merge(source, into: target)
        if openAlbum != target { toggle(album: target) }
    }

    func toggle(album key: String) {
        withAnimation(.snappy(duration: 0.3)) { openAlbum = openAlbum == key ? nil : key }
    }

    /// Opens an album and puts its name in edit.
    func rename(_ key: String) {
        endSearch()
        withAnimation(.snappy(duration: 0.3)) { openAlbum = key }
        renaming = key
    }
}
