import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The accent colour of the app. The review page uses the same colour.
extension Color {
    static let accentOrange = Color(red: 1, green: 0.42, blue: 0.29)
    /// The background of the page, as on the review page: warm light grey or dark green grey.
    static let page = Color(nsColor: NSColor(name: "page") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x1d / 255, green: 0x21 / 255, blue: 0x1b / 255, alpha: 1)
            : NSColor(srgbRed: 0xf6 / 255, green: 0xf4 / 255, blue: 0xf0 / 255, alpha: 1)
    })
}

/// The size of the text, as a multiple of the normal size. Näytä › Suurenna tekstiä changes it.
extension EnvironmentValues {
    @Entry var textScale: Double = 1
}

extension Font {
    /// A system font at a size of the review page, multiplied by the text scale.
    static func scaled(_ size: Double, _ weight: Font.Weight = .regular, _ scale: Double) -> Font {
        .system(size: size * scale, weight: weight)
    }
}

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
    /// The photo in the lightbox.
    var lightbox: String?
    /// The drag of a photo or of an album. The old place of a dragged photo looks empty for the whole drag,
    /// so the photo never shows in two places. The small photos do not zoom under the pointer during a drag.
    @ObservationIgnored let drag = DragSession()
    /// The size of the small photos during a pinch, as a multiple of the stored size. It is 1 when no pinch goes on.
    /// Only the layouts of the strips read it. Thus a pinch makes the layout again, but not the views of the photos.
    var pinchScale: CGFloat = 1
    /// The size of the small photos of the side bar during a pinch over the side bar, as a multiple of the stored size of the side bar.
    var sidebarScale: CGFloat = 1
    /// True during a pinch.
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

    /// Puts a loose photo into a decade with the shown photos of the decade in the given order. The hidden photos keep their places.
    func putLoose(_ photo: String, decade: Int, shown order: [String], _ store: Store) {
        putLoose([photo], decade: decade, shown: order, store)
    }

    /// Puts some loose photos into a decade in one action, as putLoose of one photo.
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

    /// The vertical distance of the anchor photo from its place under the pinch point.
    func anchorDrift() -> CGFloat? { anchor?.drift(in: frames) }

    /// Scrolls the page so that the anchor photo of the pinch stays under the pinch point.
    /// The strips call this after their layout, when the photo has its new place.
    func keepAnchor() {
        guard let a = anchor, let dy = anchorDrift() else { return }
        guard abs(dy) > 0.25 else { return }
        if a.inSidebar { scrollSidebarBy(dy) } else { scrollPageTo(frames.scroll + dy) }
    }

    /// The scale of a pinch for the strips of the page or of the side bar.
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

    /// Starts the drag of an album.
    func startAlbumDrag(_ key: String) {
        endSearch()
        drag.begin(.album(key))
        TimelineAnchor.shown?.watchDrops()
        watchRelease()
    }

    /// Starts the drag of a photo.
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
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) {
                    self.returning = nil
                    show()
                }
            }
        }
    }

    /// Shows the highlight of a drop target that the pointer enters.
    func enter(_ key: String? = nil) {
        if let key { withAnimation(ReorderDrop.curve) { drag.enter(key) } }
    }

    /// Removes the highlight of a drop target that the pointer leaves.
    func leave(_ key: String? = nil) {
        if let key { withAnimation(ReorderDrop.curve) { drag.leave(key) } }
    }

    /// Shows the drop place at the edge of an album row, or at no edge.
    func set(edge: DropEdge?) {
        guard drag.edge != edge else { return }
        withAnimation(ReorderDrop.curve) { drag.set(edge: edge) }
    }

    /// Ends the drag after a drop.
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

    /// Shows the dragged photo again.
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
        if place != loosePlace { return sorting.albums.first { $0.key == place }?.photos ?? [photo] }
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

/// The native view of the sorting: a time line by decades and years.
struct TimelineView: View {
    let store: Store
    let images: PhotoImages
    @AppStorage("thumbSize") private var thumbSize: Double = 64
    @AppStorage(LooseSidebar.sizeKey) private var looseSize: Double = LooseSidebar.defaultSize
    @AppStorage("textScale") private var textScale: Double = 1
    @State private var ui = TimelineState()
    @State private var headers = DecadePositions()
    /// Sets the size of the small photos during a pinch. The pinch point is the pointer, or the middle of the page.
    /// The photo nearest to the pinch point stays under it.
    /// A pinch that starts over the side bar changes only the photos of the side bar. The side bar keeps its width, and its photos go into new rows.
    func pinch(to size: Double, sidebar: Bool = false) {
        if !ui.pinching {
            ui.pinching = true
            ui.pinchesSidebar = sidebar
            let f = ui.frames
            // Each strip keeps the content at its visible left edge in place.
            for strip in f.allStrips where strip.inSidebar == sidebar { strip.startPinch() }
            ui.anchor = PinchAnchor(at: sidebar ? f.sidebarPinchPoint : f.pinchPoint, in: f, inSidebar: sidebar)
        }
        if ui.pinchesSidebar {
            ui.sidebarScale = min(LooseSidebar.sizes.upperBound, max(LooseSidebar.sizes.lowerBound, size)) / looseSize
        } else {
            ui.pinchScale = min(180, max(48, size)) / thumbSize
        }
    }

    /// The stored size of the photos that a new pinch changes: the side bar under the pointer, else the page.
    func pinchBase() -> (size: Double, sidebar: Bool) {
        let sidebar = ui.pinching ? ui.pinchesSidebar : ui.frames.pointerInSidebar
        return (sidebar ? looseSize : thumbSize, sidebar)
    }

    /// Stores the new size at the end of a pinch. The photos load their images for the new size.
    /// The measure does not keep its size, so that it does not change the settings of the user.
    func endPinch(keep: Bool) {
        guard ui.pinching else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            if ui.pinchesSidebar {
                let size = (looseSize * ui.sidebarScale / 4).rounded() * 4
                if keep { looseSize = size }
                ui.sidebarScale = 1
            } else {
                let size = (thumbSize * ui.pinchScale / 4).rounded() * 4
                if keep { thumbSize = size }
                ui.pinchScale = 1
            }
            ui.pinching = false
        }
        ui.updateHover()
        // The rounded size moves the photos a little. The anchor stays for this last layout.
        Task {
            try? await Task.sleep(for: .seconds(0.3))
            if !ui.pinching { ui.anchor = nil }
        }
    }

    var body: some View {
        let timeline = ui.timeline(store)
        ScrollViewReader { scroll in
        // The top bar and the time line of the albums on the left, the loose photos in the side bar on the right.
        // The side bar has the full height of the window, as an inspector.
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TopBar(store: store, ui: ui)
                Divider()
                // A plain VStack, not a lazy one: the page knows its full height at once, so the scroll bar keeps its size.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(timeline) { decade in
                            DecadeHeader(title: decade.title)
                                // Only a title near the top of the page is of interest. Other places are limited,
                                // so that most titles do not change their value while the page scrolls.
                                .onGeometryChange(for: CGFloat.self) { min(max($0.frame(in: .scrollView).minY, -1), 400) } action: { y in
                                    headers.top[decade.decade] = y
                                }
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                                    if headers.height != h { headers.height = h }
                                }
                            ForEach(decade.years) { row in
                                YearRowView(row: row, store: store, ui: ui, images: images, size: thumbSize, headers: headers)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    // The pinch scrolls the page directly, without a state of the view. A state would make the whole page again on each frame.
                    .background { PageScroller(ui: ui) }
                    .padding(.bottom, 60)
                    // The small photos and the rows measure their places in the content. Only the content itself follows the scroll.
                    .coordinateSpace(.named(contentSpace))
                    .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(timelineSpace)).origin } action: { o in
                        ui.frames.origin = o
                        ui.updateHover()
                    }
                }
                // A click on the page takes the focus from the search field. The click still goes to its target.
                .simultaneousGesture(TapGesture().onEnded { ui.endSearch() })
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(timelineSpace)) } action: { ui.frames.page = $0 }
                .onAppear {
                    TimelineState.current = ui
                    ui.scrollPage = { id, anchor in scroll.scrollTo(id, anchor: anchor) }
                    ui.pageBlocks = { [ui, store] in ui.blocks(store) }
                    ui.watchEscape()
                    if PerfProbe.on { PerfProbe.frames = ui.frames; PerfProbe.drift = { [ui] in ui.anchorDrift() } }
                }
                // The title of the decade at the top of the page stays in view.
                .overlay(alignment: .top) { StickyDecade(headers: headers).padding(.horizontal, 24) }
                // Show an album that opens from a menu, for example a new album.
                .onChange(of: ui.renaming) { _, key in
                    if let key { withAnimation(.snappy(duration: 0.3)) { scroll.scrollTo(key, anchor: .center) } }
                }
            }
            LooseSidebar(store: store, ui: ui, images: images)
        }
        .background(Color.page)
        .overlay { ReturnFlight(ui: ui, images: images) }
        .overlay {
            Lightbox(store: store, ui: ui, images: images) { ui.follow($0, animated: false) }
        }
        }
        .environment(\.textScale, textScale)
        // A pinch on the trackpad changes the size of the small photos, as in Photos.
        // The photos load their sharper images only at the end of the pinch.
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { v in
                    // A pinch in the lightbox zooms the big photo, not the small photos.
                    guard ui.lightbox == nil else { return }
                    let base = pinchBase()
                    pinch(to: base.size * v.magnification, sidebar: base.sidebar)
                }
                .onEnded { _ in endPinch(keep: true) }
        )
        .perfPinch { size in
            if let size {
                pinch(to: size, sidebar: PerfProbe.sidebar)
            } else {
                endPinch(keep: false)
            }
        }
        // Keep the place of the pointer. The close of the lightbox uses it.
        .onContinuousHover(coordinateSpace: .named(timelineSpace)) { phase in
            switch phase {
            case .active(let p): ui.frames.pointer = p
            case .ended: ui.frames.pointer = nil
            }
            ui.updateHover()
        }
        // The drag steps of AppKit read the places of the time line from this view.
        .background(TimelineAnchorView())
        .coordinateSpace(.named(timelineSpace))
    }
}

/// Finds the scroll view of the page, so that a pinch can scroll the page at once.
/// The scroll goes past SwiftUI, so the views of the page do not make their bodies again.
struct PageScroller: NSViewRepresentable {
    let ui: TimelineState

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        ui.scrollPageTo = { [weak v] y in
            guard let scroll = v?.enclosingScrollView else { return }
            let clip = scroll.contentView
            let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: min(max(0, y), maxY)))
            scroll.reflectScrolledClipView(clip)
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The places of the decade titles in the page. Only the sticky title reads them,
/// so the page itself does not draw again while it scrolls.
@Observable
final class DecadePositions {
    var top: [Int: CGFloat] = [:]
    /// The height of a decade title. The years stick below the sticky title.
    var height: CGFloat = 60

    /// The last decade whose title is above the top of the page.
    var current: Int? { top.filter { $0.value < 0 }.max { $0.key < $1.key }?.key }

    /// The place of the first title below the top of the page.
    var nextTop: CGFloat? { top.values.filter { $0 >= 0 }.min() }
}

/// A copy of the title of the decade at the top of the page. It shows when the title itself is above the top.
/// The title of the next decade pushes it up, so that the two titles do not cover each other.
struct StickyDecade: View {
    let headers: DecadePositions
    @State private var height: CGFloat = 0

    var body: some View {
        if let d = headers.current {
            DecadeHeader(title: "\(d)-luku")
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .offset(y: min(0, (headers.nextTop ?? .infinity) - height))
                .clipped()
        }
    }
}

/// The picture of a cancelled photo drag on its flight back to the photo. It has the look of the small photo.
struct ReturnFlight: View {
    let ui: TimelineState
    let images: PhotoImages

    var body: some View {
        if let r = ui.returning {
            Group {
                if let image = images.anyCached(r.photo) {
                    Image(nsImage: image).resizable().interpolation(.high).scaleEffect(r.whole ? 1 : 1.25)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: r.rect.width, height: r.rect.height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .position(x: r.rect.midX, y: r.rect.midY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// The last photos of a list as a stack of squares.
struct PhotoStack: View {
    let photos: [String]
    let images: PhotoImages

    var body: some View {
        let step: CGFloat = photos.count > 1 ? min(26, 52 / CGFloat(photos.count - 1)) : 0
        ZStack(alignment: .leading) {
            ForEach(Array(photos.enumerated()), id: \.element) { j, photo in
                StackPhoto(photo: photo, images: images).offset(x: CGFloat(j) * step)
            }
        }
        .frame(width: 48 + CGFloat(max(0, photos.count - 1)) * step, height: 48, alignment: .leading)
    }
}

/// The picture of an album during its drag: a stack of its first photos, its name and its photo count.
struct AlbumDragPreview: View {
    let name: String
    let photos: [String]
    let images: PhotoImages

    var body: some View {
        HStack(spacing: 10) {
            PhotoStack(photos: Array(photos.prefix(3)), images: images)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .bold))
                Text(photoCount(photos.count)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// The picture of a drag of some selected photos: a stack of the first photos and the count of the photos.
struct GroupDragPreview: View {
    let photos: [String]
    let images: PhotoImages

    var body: some View {
        PhotoStack(photos: Array(photos.prefix(3)), images: images)
            .padding(6)
            .overlay(alignment: .topTrailing) {
                Text(verbatim: "\(photos.count)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Capsule().fill(Color.accentColor))
            }
    }
}

/// One photo of a stack: a square with the middle of the photo.
struct StackPhoto: View {
    let photo: String
    let images: PhotoImages
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.page, lineWidth: 2))
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        .task(id: "\(images.generation)/\(photo)") {
            if let c = images.cached(photo, points: 48) { image = c } else { image = await images.image(photo, points: 48) }
        }
    }
}

/// The title and the counts of the project, and the album filter.
struct TopBar: View {
    @Environment(\.textScale) private var scale
    let store: Store
    let ui: TimelineState

    var body: some View {
        let sorting = store.sorting
        let albums = sorting.albums.filter { !$0.photos.isEmpty }
        let inAlbums = albums.reduce(0) { $0 + $1.photos.count }
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sorting.data.title.isEmpty ? "Kuvalajittelija" : sorting.data.title)
                    .font(.scaled(22, .bold, scale))
                Text(verbatim: "\(albums.count) \(albums.count == 1 ? "albumi" : "albumia") · \(photoCount(inAlbums)) albumeissa · \(sorting.loose.count) \(sorting.loose.count == 1 ? "irtokuva" : "irtokuvaa")")
                    .font(.scaled(14, .regular, scale))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer()
            AlbumFilterBar(names: albums.map { sorting.name(of: $0.key) }, ui: ui)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }
}

/// The topic menu and the search field of the albums. ⌘F goes to the search field, and Esc clears it.
struct AlbumFilterBar: View {
    @Environment(\.textScale) private var scale
    let names: [String]
    @Bindable var ui: TimelineState
    @FocusState private var searching: Bool

    var body: some View {
        HStack(spacing: 10) {
            Picker("Näytä albumit", selection: $ui.filter.topic) {
                ForEach(ui.filter.topicCounts(names), id: \.topic.id) { t in
                    Text(verbatim: "\(t.topic.title) (\(t.count))").tag(t.topic.pattern)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("Näytä albumit")
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Hae nimestä", text: $ui.filter.text)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onExitCommand { clear() }
                    .onChange(of: searching) { _, now in ui.searching = now }
                    .onChange(of: ui.searching) { _, now in if !now { searching = false } }
                if !ui.filter.text.isEmpty {
                    Button { clear() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Tyhjennä haku")
                }
            }
            .font(.scaled(14, .regular, scale))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(width: 200)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searching ? Color.accentColor : Color.primary.opacity(0.15)))
            .accessibilityLabel("Hae albumia nimestä")
            // A button with no size gives the shortcut ⌘F.
            Button("Hae") { searching = true }
                .keyboardShortcut("f")
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    func clear() {
        ui.filter.text = ""
        searching = false
    }
}

/// The title of a decade. It stays at the top while the decade scrolls.
struct DecadeHeader: View {
    @Environment(\.textScale) private var scale
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.scaled(28, .heavy, scale))
            Rectangle().fill(Color.accentOrange).frame(height: 2)
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.page)
    }
}

/// One year of the time line: the year, a dot on the line, and the albums of the year.
struct YearRowView: View {
    @Environment(\.textScale) private var scale
    let row: YearRow
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double
    let headers: DecadePositions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // The year and its dot are in the overlay, so that they can stick at the top while the year scrolls.
            Color.clear.frame(width: 64 * scale, height: 1)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(row.albums) { album in
                    AlbumRow(album: album, store: store, ui: ui, images: images, size: size)
                        .id(album.key)
                    Divider()
                }
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .topLeading) { StickyYear(year: row.year, headers: headers) }
        .background(alignment: .leading) {
            Rectangle().fill(.separator).frame(width: 3).offset(x: -1.5)
        }
        .padding(.leading, 20)
    }
}

/// The year of a year row and its dot on the line. They stay below the sticky decade title until the end of the year row.
/// Only this view follows the scroll, so the albums of the year do not draw again.
struct StickyYear: View {
    @Environment(\.textScale) private var scale
    let year: Int
    let headers: DecadePositions
    /// The move of the year down from the top of the year row.
    @State private var y: CGFloat = 0

    var body: some View {
        // The height of the label: the top padding + the line.
        let label = 12 + 30 * scale
        let top = headers.height
        Color.clear
            // The measure gives the move itself. Thus the view changes only while the year sticks, not on each scroll of the page.
            .onGeometryChange(for: CGFloat.self) { proxy in
                let row = proxy.frame(in: .scrollView)
                return max(0, min(top - row.minY, row.height - label))
            } action: { y = $0 }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    // The dot is on the middle of the first line of the year: the top padding + half the line height.
                    Circle().fill(Color.accentOrange).frame(width: 15, height: 15).offset(x: -7.5, y: 12 + 12 * scale - 7.5)
                    Text(String(year))
                        .font(.scaled(20, .heavy, scale))
                        .monospacedDigit()
                        .padding(.top, 12)
                        .offset(x: 12)
                }
                .offset(y: y)
            }
            .allowsHitTesting(false)
    }
}

/// One album: the name, the year and the count on the left, the photos on the right.
/// A closed album shows its photos in one row that scrolls. An open album shows all its photos in rows,
/// and its name and year can be changed.
struct AlbumRow: View {
    @Environment(\.textScale) private var scale
    let album: Album
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double

    /// The left edge of the strip in the row. A drop left of it puts the photo first.
    @State private var stripX: CGFloat = 200

    var isOpen: Bool { ui.openAlbum == album.key }

    var body: some View {
        let sorting = store.sorting
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if isOpen {
                    NameField(key: album.key, store: store, ui: ui)
                    HStack(spacing: 8) {
                        YearField(album: album, store: store)
                        Text(photoCount(album.photos.count)).foregroundStyle(.secondary)
                    }
                    .font(.scaled(14, .regular, scale))
                } else {
                    // The name and the year of a closed album can be dragged. An album that comes on another album joins it.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sorting.name(of: album.key)).font(.scaled(16, .semibold, scale))
                        HStack(spacing: 8) {
                            Text(YearField.label(album, sorting))
                                .opacity(sorting.yearText(of: album.key, photos: album.photos).isEmpty ? 0.6 : 1)
                            Text(photoCount(album.photos.count))
                        }
                        .font(.scaled(14, .regular, scale))
                        .foregroundStyle(.secondary)
                    }
                    .onDrag {
                        ui.startAlbumDrag(album.key)
                        return NSItemProvider.insideApp(albumDragPrefix + album.key)
                    } preview: {
                        AlbumDragPreview(name: sorting.name(of: album.key), photos: album.photos, images: images)
                    }
                    .onDragSessionUpdated { session in
                        if case .ended = session.phase { ui.dragEnded() }
                    }
                }
            }
            .frame(minWidth: 180, idealWidth: 260, maxWidth: 300, alignment: .leading)
            .padding(.vertical, 12)
            PhotoStrip(photos: album.photos, place: album.key, store: store, ui: ui, images: images, size: size, isOpen: isOpen)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(albumRowSpace)).minX } action: { stripX = $0 }
        }
        // The padding is the same in both states, so that the text and the photos stay in place.
        // The strip has the vertical padding inside its drop target, so the bands above and below the photos act as the strip.
        .padding(.horizontal, 12)
        // The background changes quickly, also when the album opens with a slower animation.
        .background {
            Rectangle().fill(isOpen ? Color.primary.opacity(0.05) : .clear)
                .animation(.easeOut(duration: 0.12), value: isOpen)
        }
        .overlay(alignment: .leading) {
            if isOpen { Rectangle().fill(.primary).frame(width: 3) }
        }
        // An album that would join this album shows a faint frame around it.
        .overlay {
            if ui.drag.isHighlighted("merge:" + album.key) {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
        .opacity(ui.drag.liftedAlbum == album.key ? 0.4 : 1)
        .contentShape(Rectangle())
        // A click that starts, ends or moves in an edit of the name or the year does not close the album.
        .onTapGesture { if !FieldEdit.blocksTap { ui.toggle(album: album.key) } }
        // A photo that comes on the edge of the album goes to its start (the side of the name) or to its end.
        .coordinateSpace(.named(albumRowSpace))
        .onDrop(of: [.plainText], delegate: EdgeDrop(ui: ui, album: album.key, stripX: stripX, action: { group, atStart in
            store.put(group, in: .album(album.key), order: GroupMove.order(album.photos, group: group, atStart: atStart))
        }, merge: { source in ui.join(source, into: album.key, store) }))
        .contextMenu { AlbumMenu(key: album.key, store: store, ui: ui) }
    }
}

/// The prefix of the drag text of an album.
let albumDragPrefix = "album:"

/// The name of an open album. The name is a text, so that a right-click shows the menu of the album.
/// A click on the name or the menu item "Nimeä uudelleen" puts the name in edit.
/// Return, or a click outside the field, keeps the name. Escape cancels the edit.
struct NameField: View {
    @Environment(\.textScale) private var scale
    let key: String
    let store: Store
    let ui: TimelineState
    @State private var editing = false
    @State private var text = ""
    /// The place of the click that started the edit, on the screen. The caret goes to that place.
    @State private var click: NSPoint?
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                // The edit has the look of a text field with a focus ring, so that it differs from the plain name.
                TextField("Albumin nimi", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onAppear { focused = true; FieldEdit.placeCaret(at: click) }
                    .onSubmit(save)
                    .onChange(of: focused) { _, now in if !now { save() } }
                    .onExitCommand { editing = false }
                    .endEditOnOutsideClick { focused = false }
            } else {
                Text(store.sorting.name(of: key))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { click = NSEvent.mouseLocation; edit() }
            }
        }
        .font(.scaled(16, .semibold, scale))
        .onAppear { if ui.renaming == key { ui.renaming = nil; click = nil; edit() } }
        .onChange(of: ui.renaming) { _, k in if k == key { ui.renaming = nil; click = nil; edit() } }
    }

    func edit() {
        text = store.sorting.name(of: key)
        editing = true
    }

    func save() {
        guard editing else { return }
        editing = false
        let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != store.sorting.name(of: key) else { return }
        store.rename(album: key, to: n)
    }
}

extension View {
    /// Calls `end` when a mouse click lands outside the text field in edit.
    /// AppKit keeps the focus in a text field after a click on a plain area, so the edit does not end by itself.
    func endEditOnOutsideClick(_ end: @escaping () -> Void) -> some View {
        modifier(OutsideClick(end: end))
    }
}

/// The state of the edit of an album name or year.
enum FieldEdit {
    /// True while a name or a year is in edit.
    static var active = false
    /// The time of the end of the last edit.
    static var ended = Date.distantPast

    /// True while a click must not open or close an album: during an edit, and just after a click ends an edit.
    static var blocksTap: Bool { active || Date().timeIntervalSince(ended) < 0.4 }

    /// Puts the caret of the field in edit at a place on the screen. Without a place, the caret goes to the end of the text.
    /// The field editor exists only after the field gets the focus, so the step waits a moment.
    static func placeCaret(at screen: NSPoint?) {
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard let window = NSApp.keyWindow, let editor = window.firstResponder as? NSTextView else { return }
            let length = (editor.string as NSString).length
            var index = length
            if let screen {
                index = min(length, max(0, editor.characterIndexForInsertion(at: editor.convert(window.convertPoint(fromScreen: screen), from: nil))))
            }
            editor.setSelectedRange(NSRange(location: index, length: 0))
        }
    }
}

/// Watches the clicks of the window while a text field is in edit.
private struct OutsideClick: ViewModifier {
    let end: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                    guard let window = event.window, let editor = window.firstResponder as? NSTextView,
                          let field = editor.delegate as? NSView else { return event }
                    // A click in the field moves the caret. Compare the place with the frame of the field, because the hit view of SwiftUI can be the window view.
                    let inside = [field, editor].contains { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) }
                    if !inside { end() }
                    return event
                }
                FieldEdit.active = true
            }
            .onDisappear {
                if let m = monitor { NSEvent.removeMonitor(m) }
                monitor = nil
                FieldEdit.active = false
                FieldEdit.ended = Date()
            }
    }
}

/// The year of an open album as a button. A click puts the year in edit, for example "24.6.1976" or "n. 1977".
struct YearField: View {
    @Environment(\.textScale) private var scale
    let album: Album
    let store: Store
    @State private var editing = false
    @State private var text = ""
    @State private var click: NSPoint?
    @FocusState private var focused: Bool

    /// The year text of an album, or the estimate when the user gave no year.
    static func label(_ album: Album, _ sorting: Sorting) -> String {
        let t = sorting.yearText(of: album.key, photos: album.photos)
        return t.isEmpty ? "arvio n. \(sorting.estimate(album: album.key, photos: album.photos))" : t
    }

    var body: some View {
        if editing {
            TextField("24.6.1976 tai n. 1977", text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 150)
                .focused($focused)
                .onAppear { focused = true; FieldEdit.placeCaret(at: click) }
                .onSubmit { save() }
                .onChange(of: focused) { _, now in if !now { save() } }
                .onExitCommand { editing = false }
                .endEditOnOutsideClick { focused = false }
        } else {
            Button(Self.label(album, store.sorting)) {
                click = NSEvent.mouseLocation
                if let info = store.state.albums[album.key], info.userYear != nil {
                    text = (info.approx ? "n. " : "") + (info.date.isEmpty ? info.year : info.date)
                } else {
                    text = ""
                }
                editing = true
            }
            .buttonStyle(.borderless)
            .help("Muuta vuotta")
        }
    }

    func save() {
        guard editing else { return }
        editing = false
        if !store.setYear(album: album.key, from: text) { NSSound.beep() }
    }
}

/// The actions of an album. Each action first takes the focus from the search field, so that ⌘Z undoes the action.
struct AlbumMenu: View {
    let key: String
    let store: Store
    let ui: TimelineState

    var body: some View {
        Button("Nimeä uudelleen") { ui.endSearch(); ui.rename(key) }
        Menu("Yhdistä albumiin") {
            ForEach(otherAlbums(), id: \.key) { a in
                Button(a.name) { ui.endSearch(); ui.join(key, into: a.key, store) }
            }
        }
        Divider()
        Button("Poista albumi", role: .destructive) {
            ui.endSearch()
            store.delete(album: key)
        }
    }

    func otherAlbums() -> [(key: String, name: String)] {
        let sorting = store.sorting
        return sorting.albums.filter { !$0.photos.isEmpty && $0.key != key }
            .map { (key: $0.key, name: sorting.name(of: $0.key)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The actions of one photo. Each action first takes the focus from the search field, so that ⌘Z undoes the action.
struct PhotoMenu: View {
    let photo: String
    let store: Store
    let ui: TimelineState
    /// Closes the lightbox before a new album opens on the page. The small photo has none.
    var close: (() -> Void)? = nil

    var body: some View {
        // The menu of a selected small photo acts on the whole selection. The lightbox acts on its own photo.
        let group = close == nil ? ui.group(of: photo) : [photo]
        let n = group.count
        let sorting = store.sorting
        let inAlbums = group.filter { sorting.place(of: $0) != loosePlace }.count
        if inAlbums > 0 {
            Button(n > 1 ? "Poista albumista (\(inAlbums) kuvaa)" : "Poista albumista") { ui.endSearch(); store.removeFromAlbum(group) }
        }
        Menu(n > 1 ? "Siirrä \(n) kuvaa albumiin" : "Siirrä albumiin") {
            ForEach(targets(group), id: \.key) { a in
                Button(a.name) { ui.endSearch(); store.add(group, to: a.key) }
            }
        }
        // A decade with no albums is not on the page. This menu reaches it too.
        Menu(n > 1 ? "Siirrä \(n) kuvaa vuosikymmenelle" : "Siirrä vuosikymmenelle") {
            ForEach(Array(stride(from: 1900, through: 2020, by: 10)), id: \.self) { d in
                Button(String(d) + "-luku") { ui.endSearch(); store.move(group, toDecade: d) }
            }
        }
        Button(n > 1 ? "Tee uusi albumi näistä \(n) kuvasta" : "Tee uusi albumi tästä kuvasta") {
            ui.endSearch()
            close?()
            ui.rename(store.newAlbum(group))
        }
    }

    /// The albums that the photos can go to. An album that has all the photos already is not in the list.
    func targets(_ group: [String]) -> [(key: String, name: String)] {
        let sorting = store.sorting
        let places = Set(group.map { sorting.place(of: $0) })
        let now = places.count == 1 ? places.first : nil
        return sorting.albums.filter { !$0.photos.isEmpty && $0.key != now }
            .map { (key: $0.key, name: sorting.name(of: $0.key)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Finds the scroll view of a strip, so that a pinch can scroll the strip at once, as the page does.
struct StripScroller: NSViewRepresentable {
    let strip: StripFrame

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        strip.scrollTo = { [weak v] x in
            guard let scroll = v?.enclosingScrollView else { return }
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
            scroll.reflectScrolledClipView(clip)
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The photos of an album or of a loose photo block.
struct PhotoStrip: View {
    let photos: [String]
    /// The album key of the photos, or "none" for loose photos.
    let place: String
    /// The decade of a loose photo strip.
    var decade: Int? = nil
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double
    let isOpen: Bool
    /// The free band above and below the photos. It is a part of the drop target of the strip.
    var inset: CGFloat = 12
    /// True for a decade of the loose photos in the side bar. A pinch over the side bar changes its photos, a pinch over the page does not.
    var inSidebar = false

    /// The scale of a pinch for this strip.
    var scale: CGFloat { ui.scale(inSidebar: inSidebar) }
    /// The name of the strip in the drop previews and at the row edges. The loose photo strips of the decades share one place, so their names have the decade.
    var key: String { place == loosePlace ? "loose:\(decade ?? 0)" : place }

    @State private var width: CGFloat = 600
    @State private var position = ScrollPosition(edge: .leading)
    @State private var frame = StripFrame()
    /// The order of the photos while a photo is dragged over the strip, with the dragged photo at the place of the drop.
    @State private var preview: [String]?

    /// The scroll id of the strip on the page.
    /// The page cannot scroll to the id of a small photo, because the photo is inside the scroll view of the strip.
    var pageID: String { "strip:\(place):\(photos.first ?? "")" }

    var body: some View {
        // The strip keeps the same views and the same scroll view in both states and changes only the layout.
        // Thus the photos move to their new places, and no photo loads again.
        // An open strip gets the width of the strip and puts its photos in rows. It does not scroll.
        ScrollView(.horizontal) {
            StripLayout(ui: ui, strip: frame, isOpen: isOpen, width: width, size: size, inSidebar: inSidebar) { thumbnails }
                .background { StripScroller(strip: frame) }
        }
        .scrollPosition($position)
        .scrollIndicators(.never)
        .scrollDisabled(isOpen)
        // The strip is as high as its photos.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: isOpen) { _, open in if open { position.scrollTo(edge: .leading) } }
        .onDisappear { for (p, s) in ui.frames.strips where s === frame { ui.frames.strips[p] = nil } }
        // A strip of the side bar measures its place in the time line, because the side bar is not in the content of the page.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(inSidebar ? timelineSpace : contentSpace)) } action: { r in
            frame.inSidebar = inSidebar
            frame.rect = r
            // During a pinch, the strip of the anchor photo keeps the photo under the pinch point.
            if let a = ui.anchor, frame.places[a.photo] != nil { ui.keepAnchor() }
        }
        .onScrollGeometryChange(for: CGRect.self) {
            CGRect(x: $0.contentOffset.x, y: $0.contentSize.width - $0.containerSize.width, width: $0.contentSize.width, height: 0)
        } action: { old, v in
            frame.offset = v.minX
            frame.maxOffset = max(0, v.minY)
            frame.contentWidth = v.width
            // During a pinch, the photos of the strip stay in place. Only a change of the content moves the scroll.
            if ui.anchor != nil, v.width != old.width { frame.keepScroll() }
            ui.updateHover()
        }
        .background { Color.clear.id(pageID) }
        .padding(.vertical, inset)
        .contentShape(Rectangle())
        // A photo that is dragged over a strip moves the other photos aside. This is also true for the loose photos.
        .modifier(ReorderTarget(delegate: ReorderDrop(strip: self, preview: $preview)))
        .onChange(of: ui.follow) { _, f in if let f { bringIntoView(f) } }
    }

    /// Scrolls the strip and the page so that the small photo is in view.
    func bringIntoView(_ f: TimelineState.Follow) {
        guard photos.contains(f.photo), let p = ui.frames.frame(f.photo) else { return }
        let strip = ui.frames.place(of: frame)
        let animation: Animation? = f.animated ? .smooth(duration: 0.3) : nil
        // A closed strip scrolls sideways and puts the photo in its middle.
        if !isOpen, p.minX < strip.minX || p.maxX > strip.maxX {
            let x = min(max(0, frame.offset + p.midX - strip.midX), frame.maxOffset)
            withAnimation(animation) { position.scrollTo(x: x) }
        }
        // The page or the side bar scrolls and puts the photo in the middle of the free area.
        // The sticky decade title covers the top 70 points of the page.
        let page = ui.frames.area(of: frame), top = page.minY + (inSidebar ? 0 : 70)
        guard p.minY < top || p.maxY > page.maxY - 20 else { return }
        guard abs(page.height - strip.height) > 1 else { return }
        // The anchor puts the point y of the strip at the point y of the page.
        // Find the anchor that puts the middle of the photo at the middle of the free area.
        let y = (top + page.maxY) / 2 - (p.midY - strip.minY) - page.minY
        let anchor = UnitPoint(x: 0, y: y / (page.height - strip.height))
        let scroll = inSidebar ? ui.scrollSidebar : ui.scrollPage
        withAnimation(animation) { scroll(pageID, anchor) }
    }

    var thumbnails: some View {
        ForEach(shown, id: \.self) { photo in
            if photos.contains(photo) {
                Thumbnail(photo: photo, images: images, size: size, ui: ui)
                    // The dragged photo leaves an empty place where the drop puts it.
                    .opacity(showsSlot && ui.drag.photo == photo ? 0 : 1)
                    .overlay { if showsSlot && ui.drag.photo == photo { DropSlot() } }
                    .layoutValue(key: SlotKey.self, value: showsSlot && ui.drag.photo == photo)
                    .id(Thumbnail.id(photo))
                    .contextMenu { PhotoMenu(photo: photo, store: store, ui: ui) }
                    // The layout of the strip keeps the place of the photo.
                    .layoutValue(key: PhotoKey.self, value: photo)
            } else {
                // A photo from another place keeps a free place of its size.
                Thumbnail(photo: photo, images: images, size: size).opacity(0)
                    .overlay { DropSlot() }
                    .layoutValue(key: SlotKey.self, value: true)
            }
        }
    }

    /// The order when the pointer is on the edge of the album row: the dragged photo first or last.
    var edgeOrder: [String]? {
        guard let e = ui.drag.edge, e.album == key, let d = ui.drag.photo else { return nil }
        let others = photos.filter { $0 != d }
        return e.atStart ? [d] + others : others + [d]
    }

    /// The photos in the order of the drag preview.
    var shown: [String] { preview ?? edgeOrder ?? photos }

    /// True when the strip shows the drop place of the dragged photo.
    var showsSlot: Bool { preview != nil || edgeOrder != nil }

    /// The size of a small photo in this strip.
    /// A photo of this strip has its measured size. A photo from another strip gets the size of its free place here.
    /// The free place has the shape of the cached image. A photo without a cached image gets a square.
    func photoSize(_ photo: String) -> CGSize {
        if photos.contains(photo), let s = ui.frames.size(photo) { return s }
        let side = size * scale
        if let image = images.cached(photo, points: size) { return Thumbnail.fit(image.size, in: side) }
        return ui.frames.size(photo) ?? CGSize(width: side, height: side)
    }

    /// The order that a drop at the point gives.
    /// The test uses the places of the photos as the strip shows them now, with the free place of the dragged photo.
    /// The arrangement is the arrangement of the layout of the strip: one row in a closed strip, rows in an open strip.
    func order(at point: CGPoint, with photo: String) -> [String] {
        let shownNow = shown
        let arrangement = StripArrangement(sizes: shownNow.map(photoSize), width: isOpen ? width : .infinity)
        // The point is in the visible part of the strip. A closed strip adds its scroll. The band above the photos is no part of the strip.
        let p = CGPoint(x: point.x + (isOpen ? 0 : frame.offset), y: point.y - inset)
        return arrangement.order(shownNow, dropping: photo, at: p, height: size * scale)
    }

    /// Puts the dropped photo into the album or the loose photos, at the place of the preview.
    /// The side bar can hide some loose photos of the decade. They keep their places.
    func drop(_ group: [String], order: [String]) {
        if place == loosePlace {
            ui.putLoose(group, decade: decade ?? 0, shown: order, store)
        } else {
            store.put(group, in: .album(place), order: order)
        }
    }
}

/// The layout of the photos of a strip. Only this view reads the scale of a pinch.
/// The photos are the same views at each scale, so a pinch makes only the layout again.
struct StripLayout<Content: View>: View {
    let ui: TimelineState
    let strip: StripFrame
    let isOpen: Bool
    let width: CGFloat
    let size: Double
    /// True for a strip of the side bar. A pinch over the side bar changes it, a pinch over the page does not.
    var inSidebar = false
    @ViewBuilder let content: Content

    var body: some View {
        let live = ui.scale(inSidebar: inSidebar)
        // During a pinch, only the strips near the visible part of the page or of the side bar change their size.
        // The other strips change at the end of the pinch. A new layout of all strips on each frame is too slow.
        let scale = live == 1 || ui.frames.isNearView(strip, scale: live) ? live : 1
        // The strip keeps the same views and the same scroll view in both states and changes only the layout.
        // The same layout type in both states keeps the views of the photos. An equal layout value makes no new layout.
        FlowLayout(oneRow: !isOpen, scale: scale, strip: strip, frames: ui.frames) { content }
            // Each strip is at least as high as a small photo. Thus all closed albums have the same height,
            // also an album with only wide photos.
            .frame(width: isOpen ? width : nil, alignment: .leading)
            .frame(minHeight: size * scale)
    }
}

/// The name of the coordinate space of an album row.
nonisolated let albumRowSpace = "albumRow"

/// The drop target of an album row outside its strip. Left of the strip, the photo goes first. Right of it, the photo goes last.
struct EdgeDrop: DropDelegate {
    let ui: TimelineState
    let album: String
    let stripX: CGFloat
    /// Puts the dragged photos at the start (true) or at the end of the album.
    let action: ([String], Bool) -> Void
    /// Joins a dragged album to this album. A loose photo row has none.
    var merge: ((String) -> Void)? = nil

    /// The dragged album, when this row takes it.
    var albumDrag: String? {
        guard merge != nil, let a = ui.drag.album, a != album else { return nil }
        return a
    }

    func validateDrop(info: DropInfo) -> Bool { ui.drag.photo != nil || albumDrag != nil }

    func dropEntered(info: DropInfo) {
        if albumDrag != nil { ui.enter("merge:" + album) } else { update(info) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if albumDrag != nil { ui.leave("merge:" + album) }
        if ui.drag.edge?.album == album { withAnimation(ReorderDrop.curve) { ui.drag.leaveEdge(of: album) } }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = albumDrag, let merge {
            ui.endDrag()
            merge(source)
            return true
        }
        guard ui.drag.photo != nil else { return false }
        let group = ui.drag.group
        let atStart = info.location.x < stripX
        ui.endDrag()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { action(group, atStart) }
        return true
    }

    func update(_ info: DropInfo) {
        guard ui.drag.photo != nil else { return }
        ui.set(edge: DropEdge(album: album, atStart: info.location.x < stripX))
    }
}

/// A drop target for a dragged photo. It moves the photo, so the pointer shows no plus sign.
/// While the pointer is on the target, the old place of the photo looks empty.
struct PhotoDrop: DropDelegate {
    let ui: TimelineState
    /// The key of the highlight of the target.
    let key: String
    /// Takes the dragged photos: the selection or one photo.
    let action: ([String]) -> Void
    /// True when the target takes one of the dragged photos.
    var accepts: (String) -> Bool = { _ in true }

    func validateDrop(info: DropInfo) -> Bool { ui.drag.photo != nil && ui.drag.group.contains(where: accepts) }

    /// A target that refuses the photo shows no highlight.
    /// The dragged photo does not change during a drag, so the exit call makes the same choice.
    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        ui.enter(key)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func dropExited(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        ui.leave(key)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard ui.drag.photo != nil else { return false }
        let group = ui.drag.group
        ui.endDrag()
        action(group)
        return true
    }
}

/// Adds the drop target of an album strip. A strip without a delegate has no drop target.
struct ReorderTarget: ViewModifier {
    let delegate: ReorderDrop?

    func body(content: Content) -> some View {
        if let delegate {
            content.onDrop(of: [.plainText], delegate: delegate)
        } else {
            content
        }
    }
}

/// The frame of the place where a drop puts the dragged photo.
struct DropSlot: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.primary.opacity(0.3), lineWidth: 1)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.03)))
    }
}

/// Moves the photos of an album strip aside while a photo is dragged over it.
struct ReorderDrop: DropDelegate {
    let strip: PhotoStrip
    @Binding var preview: [String]?

    static let curve = Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.26)

    /// The dragged album, when this strip takes it. The strip of another album takes it and joins the two albums.
    var albumDrag: String? {
        guard strip.place != loosePlace, let a = strip.ui.drag.album, a != strip.place else { return nil }
        return a
    }

    func validateDrop(info: DropInfo) -> Bool {
        (strip.ui.drag.photo != nil || albumDrag != nil) && info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        if albumDrag != nil { strip.ui.enter("merge:" + strip.place); return }
        strip.ui.enter()
        update(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if albumDrag != nil { strip.ui.leave("merge:" + strip.place); return }
        strip.ui.cancelPreview(of: strip.key)
        strip.ui.leave()
        withAnimation(Self.curve) { preview = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = albumDrag {
            strip.ui.endDrag()
            strip.ui.join(source, into: strip.place, strip.store)
            return true
        }
        guard let photo = strip.ui.drag.photo else { return false }
        // A change that still waits is the place of the drop.
        let waiting = strip.ui.previewOwner == strip.key
        strip.ui.cancelPreview()
        let order = waiting ? strip.order(at: info.location, with: photo) : preview ?? strip.order(at: info.location, with: photo)
        let group = strip.ui.drag.group
        strip.ui.endDrag()
        // The new order of the album is the order of the preview, so the photos do not move again.
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            strip.drop(group, order: GroupMove.order(order, lead: photo, group: group))
            preview = nil
        }
        return true
    }

    func update(_ info: DropInfo) {
        guard let photo = strip.ui.drag.photo else { return }
        let order = strip.order(at: info.location, with: photo)
        let ui = strip.ui
        ui.cancelPreview()
        guard order != preview else { return }
        // The first change comes at once. A quick next change waits until the interval is over.
        // Only the last order of the wait is shown, so a fast pass over many photos gives one smooth move.
        let wait = ui.drag.previewWait(at: ProcessInfo.processInfo.systemUptime)
        let binding = $preview
        let apply = {
            ui.previewPending = nil
            ui.previewOwner = nil
            // A drag that ended in the wait does not change the preview.
            guard ui.drag.photo == photo else { return }
            ui.drag.previewChanged(at: ProcessInfo.processInfo.systemUptime)
            withAnimation(Self.curve) { binding.wrappedValue = order }
        }
        if wait <= 0 {
            apply()
        } else {
            ui.previewPending = Task {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                apply()
            }
            ui.previewOwner = strip.key
        }
    }
}

/// One small photo. The photo keeps its own shape inside a square of the given size.
/// The photo can be dragged. The album strips read the dragged photo from the state of the time line.
struct Thumbnail: View {
    let photo: String
    let images: PhotoImages
    let size: Double
    /// The state of the time line. A drag preview has none.
    let ui: TimelineState?
    @State private var image: NSImage?
    /// True when the photo shows whole. At rest, the photo shows its middle part a little larger.
    @State private var whole = false
    @State private var hover: Task<Void, Never>?
    /// True while the pointer is on the photo.
    @State private var hovering = false
    /// True when the photo is in the selection.
    @State private var selected = false
    /// The selection events of a photo without a time line. They never come.
    static let noSelection = PassthroughSubject<Set<String>, Never>()

    /// The hover events of a photo without a time line, as in a drag preview. They never come.
    static let noHover = PassthroughSubject<(String, Bool), Never>()

    /// The scroll id of a small photo. An album key is also a photo name, so the photo id has a prefix.
    static func id(_ photo: String) -> String { "photo:" + photo }

    init(photo: String, images: PhotoImages, size: Double, ui: TimelineState? = nil, whole: Bool = false) {
        self.photo = photo
        _whole = State(initialValue: whole)
        self.images = images
        self.size = size
        self.ui = ui
        _selected = State(initialValue: ui?.selection.contains(photo) ?? false)
        // A photo in the cache shows at once, without an empty frame.
        let cached = images.cached(photo, points: size)
        _image = State(initialValue: cached)
        _loaded = State(initialValue: cached == nil ? 0 : PhotoImages.pixels(for: size))
    }

    /// The pixel size of the image that the photo shows now.
    @State private var loaded: CGFloat = 0

    var body: some View {
        let fit = image.map { Self.fit($0.size, in: size) } ?? CGSize(width: size, height: size)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaleEffect(whole ? 1 : 1.25)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Rectangle().fill(.quaternary).clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        // The ideal size fits the photo in the square of the stored size. The layout of the strip can give another size
        // with the same shape. A pinch does this, so that the view of the photo does not change.
        .frame(minWidth: 0, idealWidth: fit.width, maxWidth: .infinity, minHeight: 0, idealHeight: fit.height, maxHeight: .infinity)
        // The photo in the lightbox hides. Its large copy flies from this place and back, over the empty place.
        // A selected photo has a ring in the accent colour, as in Photos.
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                    .overlay(RoundedRectangle(cornerRadius: 3).inset(by: 3).strokeBorder(Color.page.opacity(0.8), lineWidth: 1))
            }
        }
        .opacity(ui?.lightbox == photo || ui?.drag.isLifted(photo) == true || ui?.landing == photo ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { ui?.click(photo) }
        .onReceive(ui?.selectionEvents ?? Self.noSelection) { changed in
            guard changed.contains(photo), let ui else { return }
            selected = ui.selection.contains(photo)
        }
        // Keep the zoom of the photo for the flight of the lightbox. The layout of the strip keeps the place of the photo.
        .onChange(of: whole, initial: true) { _, w in
            if w { ui?.frames.whole.insert(photo) } else { ui?.frames.whole.remove(photo) }
        }
        .onDisappear { ui?.frames.whole.remove(photo) }
        // The close of the lightbox sets the zoom at once, while the photo is still hidden.
        .onChange(of: ui?.settle) { _, s in
            guard let s, s.photo == photo else { return }
            hover?.cancel()
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { whole = s.whole }
        }
        // During a drag, the photos keep their zoom. The dragged photo keeps its zoom too.
        .onReceive(ui?.hoverEvents ?? Self.noHover) { p, inside in
            guard p == photo else { return }
            hovering = inside
            guard ui?.drag.isActive != true else { return }
            zoom(inside)
        }
        // After the drag, the zoom follows the pointer again.
        .onChange(of: ui?.drag.isActive) { _, now in
            if now == false, whole != hovering { zoom(hovering) }
        }
        .perfHover(photo) { zoom($0) }
        // The photo loads again when the access to the Photos library changes, for example at the first start.
        // A larger size loads a sharper image. The old image shows until the new one comes. During a pinch, nothing loads.
        .task(id: "\(images.generation)/\(photo)/\(Int(PhotoImages.pixels(for: size)))") {
            let need = PhotoImages.pixels(for: size)
            guard image == nil || loaded < need else { return }
            if let i = await images.image(photo, points: size) { image = i; loaded = need }
        }
        // The strips read the dragged photo while the drag goes on, because the dragged data comes only at the drop.
        .onDrag {
            ui?.startDrag(photo)
            return NSItemProvider.insideApp(photo)
        } preview: {
            // A selected photo drags the whole selection: a stack with the count.
            if selected, let ui, ui.selection.count > 1 {
                GroupDragPreview(photos: ui.group(of: photo), images: images)
            } else {
                // The preview gets no size from a layout, so it keeps its ideal size.
                Thumbnail(photo: photo, images: images, size: size, whole: whole).fixedSize()
            }
        }
        // The end of the drag shows the photo again when no drop came.
        // The start gives the place of the pointer in the photo. SwiftUI changes the place of the session only over a drop target,
        // so the end reads the real place of the pointer on the screen.
        .onDragSessionUpdated { session in
            switch session.phase {
            case .initial: ui?.grab = session.location
            case .ended: ui?.dragEnded(at: TimelineAnchor.shown?.pointer)
            default: break
            }
        }
    }

    /// Shows the whole photo after a short rest of the pointer, so that a quick pass over the row does not zoom each photo.
    func zoom(_ inside: Bool) {
        hover?.cancel()
        let curve = Animation.timingCurve(0.75, 0, 0.2, 1, duration: 0.45)
        if inside {
            hover = Task {
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { withAnimation(curve) { whole = true } }
            }
        } else {
            withAnimation(curve) { whole = false }
        }
    }

    /// The size of a photo that fits in a square and keeps its shape.
    static func fit(_ s: CGSize, in side: Double) -> CGSize {
        guard s.width > 0, s.height > 0 else { return CGSize(width: side, height: side) }
        let k = side / max(s.width, s.height)
        return CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
    }
}

extension NSItemProvider {
    /// The data of a drag on the page: the name of a photo or an album as text.
    /// Only this app sees the text. A drop on the desktop or in another app thus finds no data and does nothing.
    /// Without this, Finder makes a text clipping from the name.
    static func insideApp(_ text: String) -> NSItemProvider {
        let p = NSItemProvider()
        p.registerDataRepresentation(for: .plainText, visibility: .ownProcess) { done in
            done(Data(text.utf8), nil)
            return nil
        }
        return p
    }
}
