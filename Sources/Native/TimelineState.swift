import AppKit
import Combine
import SwiftUI

/// The state of the time line that is not in the project files: what shows and what is in edit.
@Observable
final class TimelineState {
    /// The state of the time line in the window. The window reads the drop place from it.
    @ObservationIgnored static weak var current: TimelineState?

    /// The album name or the album year in edit.
    var edit: AlbumEdit?
    var lightbox: String?
    /// The drag of a photo or of an album: what the drag moves, its steps and the flights of the drag picture.
    /// The old place of a dragged photo looks empty for the whole drag, so the photo never shows in two places.
    /// The small photos do not zoom under the pointer during a drag.
    @ObservationIgnored let dragging: Dragging
    /// The pinch of the small photos.
    @ObservationIgnored let pinch: Pinch

    /// The albums and the loose photos of the project.
    @ObservationIgnored let store: Store

    init(store: Store) {
        self.store = store
        let frames = PhotoFrames()
        self.frames = frames
        pinch = Pinch(frames: frames)
        dragging = Dragging(frames: frames)
        dragging.endSearch = { [weak self] in self?.endSearch() }
        store.willChange = { [weak self] in self?.endSearch() }
        // The page starts with the decade of the last use.
        let stored = UserDefaults.standard.integer(forKey: Self.decadeKey)
        if store.timeline.contains(where: { $0.decade == stored }) { choice.choose(stored) }
    }

    /// The decade and the filter that the page shows. The side bar of the decades sets the decade.
    var choice = PageChoice()
    private static let decadeKey = "decade"

    /// Shows a decade, or all years. The app keeps the choice between the starts, but not a choice inside a search result.
    func choose(_ decade: Int?) {
        endSearch()
        choice.choose(decade)
        if !choice.filter.isOn { UserDefaults.standard.set(decade ?? 0, forKey: Self.decadeKey) }
        // The other decades have no place in the side bar of the loose photos then.
        if decade != nil, looseFilter.selection.hasPrefix("d") { looseFilter.selection = "" }
    }

    /// Sets the page for a picture of KL_SNAP: KL_DECADE=1970 (0 for all years), KL_TOPIC=<pattern>, KL_SEARCH=<text>,
    /// KL_SCROLL=<points>, KL_LOOK=dark or light.
    func showForTest(_ env: [String: String]) {
        if let d = env["KL_DECADE"].flatMap({ Int($0) }) { choice.choose(d == 0 ? nil : d) }
        if let t = env["KL_TOPIC"] { filter.topic = t }
        if let t = env["KL_SEARCH"] { filter.text = t }
        if let y = env["KL_SCROLL"].flatMap({ Double($0) }) {
            // The page has its height only after its first layout.
            Task { try? await Task.sleep(for: .seconds(2)); pinch.page()?.scrollAtOnce(y: y) }
        }
        if let l = env["KL_LOOK"] { NSApp.appearance = NSAppearance(named: l == "dark" ? .darkAqua : .aqua) }
    }

    /// The filter of the albums by name and topic. The header of the time line sets it.
    /// The filter is a state of the view. It is not a change of the user, so undo does not go back through it.
    var filter: AlbumFilter {
        get { choice.filter }
        set { choice.filter = newValue }
    }
    /// True while the search field has the focus. The search field keeps this value the same as its focus.
    var searching = false

    /// Removes the focus from the search field.
    /// Then ⌘Z and ⇧⌘Z go to the undo manager of the window, not to the text of the field.
    /// The store calls this before each change of the user. Other steps that leave the field call it too.
    func endSearch() {
        if searching { searching = false }
    }

    /// The albums of all years that the filter shows. The loose photos are in the side bar.
    func matches() -> [Decade] {
        let sorting = store.sorting
        return filter.apply(to: store.timeline) { sorting.yearLabel(of: $0.key, photos: $0.photos).text } name: { sorting.name(of: $0) }
    }

    /// The decades of the page.
    func timeline() -> [Decade] { choice.apply(to: matches()) }

    /// The filter of the loose photos in the side bar. The menu of the side bar sets it.
    var looseFilter = LooseFilter()

    /// The loose photos that the side bar shows, by decade.
    func looseSections() -> [LooseFilter.Section] {
        looseFilter.sections(store.timeline, store.sorting, decade: choice.decade)
    }

    /// The shown loose photos of the section of a photo, in the order of the side bar. The lightbox moves a photo in this list.
    func looseGroup(of photo: String) -> [String] {
        looseSections().first { $0.photos.contains(photo) }?.photos ?? [photo]
    }

    /// Puts some photos into a place in one action, with the shown photos of the place in the given order.
    /// The side bar can hide some loose photos of a decade. They keep their places.
    func put(_ group: [String], in place: Place, shown order: [String]) {
        switch place {
        case .album: store.put(group, in: place, order: order)
        case .loose: store.put(group, in: place, order: LooseFilter.merge(store.photos(in: place), shown: order))
        }
    }

    // MARK: Selection

    /// The selected small photos. The selection is not observed: each small photo gets the changes as events,
    /// so a click redraws only the photos whose mark changes.
    @ObservationIgnored private(set) var selection = PhotoSelection()
    /// The photos whose selection mark changes.
    @ObservationIgnored let selectionEvents = PassthroughSubject<Set<String>, Never>()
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
            let group = blocks().first { $0.contains(photo) } ?? [photo]
            select { $0.extend(to: photo, in: group) }
        } else if !selection.isEmpty {
            select { $0.clear() }
        } else {
            show(photo)
        }
    }

    /// The photos that a drag or the menu of a photo moves: the selection in the order of the page, or only the photo.
    func group(of photo: String) -> [String] {
        selection.group(of: photo, in: blocks())
    }

    /// Esc clears the selection. A text field and the lightbox keep their own Esc.
    func watchEscape() {
        guard escape == nil else { return }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, !self.selection.isEmpty, self.lightbox == nil, !self.dragging.isActive,
                  !(event.window?.firstResponder is NSText) else { return event }
            self.select { $0.clear() }
            return nil
        }
    }

    /// Scrolls the side bar to a view id with an anchor. The side bar sets it.
    @ObservationIgnored var scrollSidebar: (String, UnitPoint) -> Void = { _, _ in }

    /// The small photo that shows whole, because the pointer rests on it. The page finds it, not each photo,
    /// because a hover area for each photo makes each scroll and each layout of the page slower.
    @ObservationIgnored private var hovered: String?
    /// The small photo under the pointer now. It becomes the hovered photo after a short rest.
    @ObservationIgnored private var underPointer: String?
    @ObservationIgnored private var hoverRest: Task<Void, Never>?
    /// Tells a small photo to show whole (true) or to go back to rest (false).
    @ObservationIgnored let hoverEvents = PassthroughSubject<(String, Bool), Never>()

    /// Finds the small photo under the pointer and tells the photos about a change.
    /// During a pinch and while the content moves below the pointer, nothing changes.
    /// The change waits for a short rest of the pointer. Then the old photo and the new photo start at the same time.
    /// Thus the free space between two photos and a quick pass over a row do not start a zoom.
    func updateHover() {
        guard !pinch.isActive, !contentMoves else { return }
        let now = lightbox == nil ? frames.photoUnderPointer : nil
        guard now != underPointer else { return }
        underPointer = now
        hoverRest?.cancel()
        guard now != hovered else { return }
        hoverRest = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            self?.changeHover(to: now)
        }
    }

    /// True while the content moves below the pointer, and a short time after that.
    @ObservationIgnored private var contentMoves = false
    @ObservationIgnored private var lastMove = ContinuousClock.now

    /// Stops the zoom of the small photos while the content moves below the pointer:
    /// a scroll of the page, of an album or of the side bar, or a drag of an edge that changes the widths.
    /// The photo under the pointer goes back to rest at once. The zoom starts again when the content is still.
    func contentMoved() {
        // A pinch keeps its own rule. Its last layout, just after the end, moves the content only a little.
        guard !pinch.isActive, pinch.anchor == nil else { updateHover(); return }
        lastMove = .now
        guard !contentMoves else { return }
        contentMoves = true
        hoverRest?.cancel()
        underPointer = nil
        changeHover(to: nil)
        Task { [weak self] in
            let still = Duration.milliseconds(200)
            while let self, self.lastMove.duration(to: .now) < still {
                try? await Task.sleep(until: self.lastMove + still, clock: .continuous)
            }
            self?.contentMoves = false
            self?.updateHover()
        }
    }

    /// The closed lightbox leaves its small photo whole under the pointer. The photo is then the hovered photo,
    /// so that it goes back to rest when the pointer leaves it.
    func hoverStays(on photo: String) {
        hoverRest?.cancel()
        underPointer = photo
        changeHover(to: photo)
    }

    private func changeHover(to now: String?) {
        // The end of the pinch looks for the photo again.
        guard !pinch.isActive else { underPointer = hovered; return }
        if let old = hovered { hoverEvents.send((old, false)) }
        hovered = now
        if let now { hoverEvents.send((now, true)) }
    }

    /// The zoom that the small photo of the lightbox takes at once when the lightbox closes.
    var settle: Settle?
    /// The zoom of the small photo when the lightbox opens. The open flight starts from it.
    @ObservationIgnored var openZoom: CGFloat = 1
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
    /// The selection uses this order.
    func blocks() -> [[String]] {
        timeline().flatMap { d in d.years.flatMap { $0.albums.map(\.photos) } } + looseSections().map(\.photos)
    }

    /// The photos that the arrow keys go through: the album of the photo, or all loose photos that the side bar shows.
    func sequence(of photo: String) -> [String] {
        let sorting = store.sorting
        let place = sorting.place(of: photo)
        if place != loosePlace { return sorting.album(place)?.photos ?? [photo] }
        let shown = looseSections().flatMap(\.photos)
        return shown.contains(photo) ? shown : [photo]
    }

    /// Joins an album to another album and shows the result.
    func join(_ source: String, into target: String) {
        guard source != target else { return }
        store.merge(source, into: target)
        reveal(target)
    }

    /// The album that the page scrolls to. The time line scrolls when the serial number changes.
    struct Reveal: Equatable {
        let album: String
        let serial: Int
    }
    private(set) var revealed: Reveal?

    /// Brings an album into view. The page changes to the decade of the album when it shows another decade.
    func reveal(_ key: String) {
        if let shown = choice.decade, let album = store.sorting.album(key) {
            let decade = Sorting.decade(store.sorting.year(of: key, photos: album.photos))
            if decade != shown { choose(decade) }
        }
        serial += 1
        revealed = Reveal(album: key, serial: serial)
    }

    /// Puts the name or the year of an album in edit.
    func begin(_ new: AlbumEdit) {
        endSearch()
        edit = new
    }

    /// Shows a new album when the lightbox is closed. An open lightbox takes the focus, and that ends the edit of the name.
    func openNewAfterLightbox(album key: String) {
        Task { [weak self] in
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(20))
                guard let self else { return }
                if self.lightbox == nil { self.openNew(album: key); return }
            }
        }
    }

    /// Shows a new album and puts its name in edit. The album shows also when the filter does not match its name.
    func openNew(album key: String) {
        filter.keep(key)
        begin(.name(key))
        reveal(key)
    }
}
