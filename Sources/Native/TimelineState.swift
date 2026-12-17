import AppKit
import Combine
import SwiftUI

/// The state of the time line that is not in the project files: what is open and what is in edit.
@Observable
final class TimelineState {
    /// The state of the time line in the window. The window reads the drop place from it.
    @ObservationIgnored static weak var current: TimelineState?
    /// The photo that the drag picture flies to after a drop. The photo shows when the drag picture arrives.
    var landing: String?

    /// The open album. One album can be open at a time.
    var openAlbum: String?
    /// The album whose name field gets the focus.
    var renaming: String?
    var lightbox: String?
    /// The drag of a photo or of an album. The old place of a dragged photo looks empty for the whole drag,
    /// so the photo never shows in two places. The small photos do not zoom under the pointer during a drag.
    @ObservationIgnored let drag = DragSession()
    /// The size of the small photos during a pinch, as a multiple of the stored size. It is 1 when no pinch goes on.
    /// Only the layouts of the strips read it. Thus a pinch makes the layout again, but not the views of the photos.
    var pinchScale: CGFloat = 1
    /// The size of the small photos of the side bar during a pinch over the side bar, as a multiple of the stored size of the side bar.
    var sidebarScale: CGFloat = 1
    @ObservationIgnored var pinching = false
    /// True when the pinch started over the side bar. Then the pinch changes only the photos of the side bar.
    @ObservationIgnored var pinchesSidebar = false
    /// The photo that stays under the pinch point.
    @ObservationIgnored var anchor: PinchAnchor?
    /// The filter of the albums by name and topic. The top bar sets it.
    /// The filter is a state of the view. It is not a change of the user, so undo does not go back through it.
    var filter = AlbumFilter()
    /// True while the search field has the focus. The search field keeps this value the same as its focus.
    var searching = false

    /// Removes the focus from the search field.
    /// Then ⌘Z and ⇧⌘Z go to the undo manager of the window, not to the text of the field.
    /// Call this before each change of the user outside the field.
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
    /// Scrolls the side bar by a vertical distance at once. The side bar sets it.
    @ObservationIgnored var scrollSidebarBy: (CGFloat) -> Void = { _ in }

    /// Scrolls the page to a content offset. The time line sets it.
    @ObservationIgnored var scrollPageTo: (CGFloat) -> Void = { _ in }

    /// The small photo under the pointer. The page finds it, not each photo, because a hover area for each photo
    /// makes each scroll and each layout of the page slower.
    @ObservationIgnored private(set) var hovered: String?
    /// Tells a small photo that the pointer comes on it (true) or leaves it (false).
    @ObservationIgnored let hoverEvents = PassthroughSubject<(String, Bool), Never>()

    /// Finds the small photo under the pointer and tells the photos about a change.
    /// The pointer moves, the page scrolls, a strip scrolls or the layout changes. During a pinch nothing changes.
    func updateHover() {
        guard !pinching else { return }
        let now = lightbox == nil ? frames.photoUnderPointer : nil
        guard now != hovered else { return }
        if let old = hovered { hoverEvents.send((old, false)) }
        hovered = now
        if let now { hoverEvents.send((now, true)) }
    }

    func anchorDrift() -> CGFloat? { anchor?.drift(in: frames) }

    /// Scrolls the page so that the anchor photo of the pinch stays under the pinch point.
    /// The strips call this after their layout, when the photo has its new place.
    func keepAnchor() {
        guard let a = anchor, let dy = anchorDrift() else { return }
        guard abs(dy) > 0.25 else { return }
        if a.inSidebar { scrollSidebarBy(dy) } else { scrollPageTo(frames.scroll + dy) }
    }

    func scale(inSidebar: Bool) -> CGFloat { inSidebar ? sidebarScale : pinchScale }
    /// Looks for the release of the mouse button during the drag.
    @ObservationIgnored private var watch: Timer?

    /// The change of a drag preview that waits for its turn, and the album strip of the change.
    @ObservationIgnored var previewPending: Task<Void, Never>?
    @ObservationIgnored var previewOwner: String?

    /// Cancels the change of the preview that waits.
    /// With a place, only a change of the strip at that place is cancelled. The pointer can enter the next strip before it leaves the last one.
    func cancelPreview(of place: String? = nil) {
        if let place, previewOwner != place { return }
        previewPending?.cancel()
        previewPending = nil
        previewOwner = nil
    }

    func startAlbumDrag(_ key: String) {
        endSearch()
        drag.begin(.album(key))
        TimelineAnchor.shown?.watchDrops()
        watchRelease()
    }

    func startDrag(_ photo: String) {
        endSearch()
        returning = nil
        returnsItself = false
        grab = nil
        drag.begin(.photo(photo), group: group(of: photo))
        TimelineAnchor.shown?.watchDrops()
        // A photo drag that ends without a drop flies back to the photo (flyBack).
        // The watch of the mouse button stays for a drag that AppKit returns itself.
        TimelineAnchor.takeReturns()
        watchRelease()
    }

    // MARK: Return of a cancelled drag

    /// True when AppKit does not return the picture of the photo drag. The app then flies it back itself.
    @ObservationIgnored var returnsItself = false
    /// The place of the pointer in the dragged photo at the start of the drag.
    @ObservationIgnored var grab: CGPoint?

    /// The picture of a cancelled photo drag on its flight back to the photo.
    struct Return: Equatable {
        let photo: String
        var rect: CGRect
        let whole: Bool
    }
    var returning: Return?

    /// Flies the drag picture from the pointer back to the photo. The photo shows, without animation, exactly when the picture arrives.
    /// Without the place of the picture or of the photo, the photo shows at once.
    /// The pointer is in the space of the time line.
    private func flyBack(pointer: CGPoint) {
        guard let photo = drag.liftedPhoto, let to = frames.frame(photo), let from = picture(at: pointer, size: to.size) else { release(); return }
        stopWatch()
        cancelPreview()
        fly(photo, from: from, to: to) { self.release() }
    }

    /// The place of the drag picture when the pointer is at a point of the time line.
    /// The picture keeps the place of the pointer in the photo (grab), so its top left corner is at the pointer minus the grab.
    func picture(at pointer: CGPoint, size: CGSize) -> CGRect? {
        guard let grab else { return nil }
        return CGRect(origin: CGPoint(x: pointer.x - grab.x, y: pointer.y - grab.y), size: size)
    }

    /// Flies the drag picture of a dropped photo from the pointer to its free place.
    /// The drop hid the photo (land). The photo shows, without animation, exactly when the picture arrives.
    /// AppKit removes its drag picture at the drop, so no frame shows the empty place without a picture.
    func flyDrop(_ photo: String, from: CGRect, to: CGRect) {
        fly(photo, from: from, to: to) {
            if self.landing == photo { self.landing = nil }
        }
    }

    /// Flies a picture of a photo from one place to another. The picture shows at the start place in the first frame.
    /// The last step shows the photo in the same frame as the picture goes away.
    private func fly(_ photo: String, from: CGRect, to: CGRect, then show: @escaping () -> Void) {
        returning = Return(photo: photo, rect: from, whole: frames.whole.contains(photo))
        let distance = hypot(to.midX - from.midX, to.midY - from.midY)
        let duration = min(0.45, max(0.25, Double(distance) / 1500))
        Task {
            // The picture first shows at the pointer. The flight starts in the next frame.
            try? await Task.sleep(for: .milliseconds(20))
            guard returning?.photo == photo else { return }
            withAnimation(Lightbox.curve(duration)) {
                returning?.rect = to
            } completion: {
                guard self.returning?.photo == photo else { return }
                // The photo shows in the same frame as the picture goes away, without a fade.
                withoutAnimation {
                    self.returning = nil
                    show()
                }
            }
        }
    }

    func enter(_ key: String? = nil) {
        if let key { withAnimation(ReorderDrop.curve) { drag.enter(key) } }
    }

    func leave(_ key: String? = nil) {
        if let key { withAnimation(ReorderDrop.curve) { drag.leave(key) } }
    }

    func set(edge: DropEdge?) {
        guard drag.edge != edge else { return }
        withAnimation(ReorderDrop.curve) { drag.set(edge: edge) }
    }

    func endDrag() {
        endSearch()
        cancelPreview()
        drag.drop()
        stopWatch()
    }

    /// Shows the dragged photo again when the drag ended and no drop came, for example after Esc or a release outside a target.
    /// The source of the drag calls this at the end of each drag. After a drop, the drag is already over.
    /// A photo drag gives the place of the pointer in the time line. The picture of the drag then flies back to the photo.
    /// The call waits for one turn of the main actor, because the drop call can come after the end of the session.
    /// For an album drag, the end comes only after the system moved the drag picture back. The watch of the mouse button is quicker after a release.
    func dragEnded(at pointer: CGPoint? = nil) {
        // The photo of a drop shows at the end of the flight to its place.
        if returning?.photo != landing { landing = nil }
        Task {
            guard drag.isActive else { return }
            if returnsItself, let pointer { flyBack(pointer: pointer) } else { release() }
        }
    }

    /// Hides a dropped photo while the drag picture flies to it.
    /// The end of the drag session shows it. A second wait shows it also when no end comes.
    func land(_ photo: String) {
        landing = photo
        Task {
            try? await Task.sleep(for: .seconds(1))
            if landing == photo, returning?.photo != photo { landing = nil }
        }
    }

    private func release() {
        stopWatch()
        cancelPreview()
        drag.release()
    }

    /// Shows the dragged photo again when the mouse button is up and no drop came.
    /// The photo then shows while the system moves the drag picture back to it.
    /// The timer runs in the common modes, because the drag runs the event loop in the tracking mode.
    private func watchRelease() {
        guard watch == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard NSEvent.pressedMouseButtons == 0 else { return }
            MainActor.assumeIsolated {
                guard let self, self.drag.isActive else { self?.stopWatch(); return }
                // The photo of a drag that the app returns shows at the end of the flight back.
                guard !self.returnsItself else { return }
                self.release()
            }
        }
        watch = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopWatch() {
        watch?.invalidate()
        watch = nil
    }

    /// The zoom that the small photo of the lightbox takes at once when the lightbox closes.
    var settle: Settle?
    /// The zoom of the small photo when the lightbox opens. The open flight starts from it.
    @ObservationIgnored var openZoom: CGFloat = 1.25
    /// The places of the small photos. The lightbox flies from them.
    @ObservationIgnored let frames = PhotoFrames()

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
        withAnimation(.snappy(duration: 0.3)) { openAlbum = key }
        renaming = key
    }
}
