import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The accent colour of the app. The review page uses the same colour.
extension Color {
    static let accentOrange = Color(red: 1, green: 0.42, blue: 0.29)
    /// The colour of the photos in the basket. The review page uses the same colour.
    static let basketBlue = Color(red: 0.35, green: 0.66, blue: 1)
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
    /// The open album and the open loose photo block. One of each can be open at a time.
    var openAlbum: String?
    var openLoose: Int?
    /// The album whose name field gets the focus.
    var renaming: String?
    /// The photo in the lightbox.
    var lightbox: String?
    /// The photo that the user drags now. A strip reads it to move its photos aside.
    @ObservationIgnored var dragging: String?
    /// The dragged photo. Its old place looks empty for the whole drag, so the photo never shows in two places.
    var lifted: String?
    /// True while a photo is dragged. The small photos do not zoom under the pointer then.
    var isDragging = false
    /// The size of the small photos during a pinch, as a multiple of the stored size. It is 1 when no pinch goes on.
    /// Only the layouts of the strips read it. Thus a pinch makes the layout again, but not the views of the photos.
    var pinchScale: CGFloat = 1
    /// True during a pinch.
    @ObservationIgnored var pinching = false
    /// The photo that stays under the pinch point, the point in the time line, and the relative place of the point in the photo.
    @ObservationIgnored var anchor: (photo: String, point: CGPoint, unit: CGPoint)?
    /// The filter of the albums by name and topic. The top bar sets it.
    var filter = AlbumFilter()

    /// The decades of the page: the albums that the filter shows and all loose photos.
    func timeline(_ store: Store) -> [Decade] {
        let sorting = store.sorting
        return filter.apply(to: store.timeline) { sorting.name(of: $0) }
    }

    /// Scrolls the page to a content offset. The time line sets it.
    @ObservationIgnored var scrollPageTo: (CGFloat) -> Void = { _ in }

    /// True when a place in the content of the page is in the visible part of the page or near it.
    /// The margin is one page height above and below, so a strip changes its size before it comes into view.
    func isNearView(_ r: CGRect) -> Bool {
        let page = frames.page
        let top = page.minY - frames.origin.y
        return r.maxY > top - page.height && r.minY < top + 2 * page.height
    }

    /// The small photo under the pointer. The page finds it, not each photo, because a hover area for each photo
    /// makes each scroll and each layout of the page slower.
    @ObservationIgnored private(set) var hovered: String?
    /// Tells a small photo that the pointer comes on it (true) or leaves it (false).
    @ObservationIgnored let hoverEvents = PassthroughSubject<(String, Bool), Never>()

    /// Finds the small photo under the pointer and tells the photos about a change.
    /// The pointer moves, the page scrolls, a strip scrolls or the layout changes. During a pinch nothing changes.
    func updateHover() {
        guard !pinching else { return }
        var now: String?
        if let p = frames.pointer, lightbox == nil, frames.page.contains(p) {
            for (photo, strip) in frames.strips {
                guard let place = strip.places[photo] else { continue }
                let s = frames.toTimeline(strip.rect)
                guard s.contains(p) else { continue }
                if place.offsetBy(dx: s.minX - strip.offset, dy: s.minY).contains(p) { now = photo; break }
            }
        }
        guard now != hovered else { return }
        if let old = hovered { hoverEvents.send((old, false)) }
        hovered = now
        if let now { hoverEvents.send((now, true)) }
    }

    /// The vertical distance of the anchor photo from its place under the pinch point.
    func anchorDrift() -> CGFloat? {
        guard let a = anchor, let r = frames.frame(a.photo), frames.page.height > 0 else { return nil }
        return r.minY + a.unit.y * r.height - a.point.y
    }

    /// Scrolls the page so that the anchor photo of the pinch stays under the pinch point.
    /// The strips call this after their layout, when the photo has its new place.
    func keepAnchor() {
        guard let dy = anchorDrift() else { return }
        guard abs(dy) > 0.25 else { return }
        let offset = frames.page.minY - frames.origin.y
        scrollPageTo(offset + dy)
    }
    /// The drop targets under the pointer that show a highlight, with their counts. A strip and its album row give the same key.
    var highlights: [String: Int] = [:]
    /// The edge of an album row under the pointer during a drag. The strip of the album shows the drop place at its start or end.
    var dropEdge: DropEdge?

    /// True when the target with the key shows a highlight.
    func isHighlighted(_ key: String) -> Bool { (highlights[key] ?? 0) > 0 }
    /// Looks for the release of the mouse button. A cancelled drag can end without an exit call.
    @ObservationIgnored private var watch: Timer?

    /// The album that the user drags now. An album that comes on another album joins it.
    @ObservationIgnored var draggingAlbum: String?
    /// The dragged album. It looks faint on the page during the drag.
    var liftedAlbum: String?

    /// The time of the last change of a drag preview, and the change that waits for its turn.
    /// The preview changes at most once in each interval, so that the photos have time to move.
    @ObservationIgnored var previewTime: TimeInterval = 0
    @ObservationIgnored var previewPending: DispatchWorkItem?
    /// The album strip of the change that waits.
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
        dragging = nil
        lifted = nil
        draggingAlbum = key
        liftedAlbum = key
        highlights = [:]
        dropEdge = nil
        isDragging = true
        watchRelease()
    }

    /// Starts the drag of a photo.
    func startDrag(_ photo: String) {
        draggingAlbum = nil
        liftedAlbum = nil
        dragging = photo
        lifted = photo
        highlights = [:]
        dropEdge = nil
        isDragging = true
        // A drag that goes on no target can also end without a call. The watch then ends it.
        watchRelease()
    }

    /// Shows the highlight of a drop target that the pointer enters.
    func enter(_ key: String? = nil) {
        if let key { withAnimation(ReorderDrop.curve) { highlights[key, default: 0] += 1 } }
        watchRelease()
    }

    /// Removes the highlight of a drop target that the pointer leaves.
    func leave(_ key: String? = nil) {
        if let key, let n = highlights[key] { withAnimation(ReorderDrop.curve) { highlights[key] = n > 1 ? n - 1 : nil } }
    }

    /// Ends the drag after a drop.
    func endDrag() {
        cancelPreview()
        dragging = nil
        lifted = nil
        draggingAlbum = nil
        liftedAlbum = nil
        highlights = [:]
        dropEdge = nil
        isDragging = false
        watch?.invalidate()
        watch = nil
    }

    /// Shows the dragged photo again when the mouse button is up and no drop came.
    /// The timer runs in the common modes, because the drag runs the event loop in the tracking mode.
    private func watchRelease() {
        guard watch == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard NSEvent.pressedMouseButtons == 0 else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.watch?.invalidate()
                self.watch = nil
                self.lifted = nil
                self.liftedAlbum = nil
                self.highlights = [:]
                self.dropEdge = nil
                self.isDragging = false
            }
        }
        watch = timer
        RunLoop.main.add(timer, forMode: .common)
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
    func go(to photo: String) {
        lightbox = photo
        follow(photo, animated: true)
    }

    /// Opens the lightbox. The photo flies from its small copy.
    func show(_ photo: String) {
        // Read the zoom now. The small photo can lose the pointer and change its zoom before the flight starts.
        openZoom = frames.zoom(photo)
        lightbox = photo
    }

    /// The albums and the loose photo blocks in the order of the page, with their photos.
    func blocks(_ store: Store) -> [[String]] {
        timeline(store).flatMap { d in d.years.flatMap { $0.albums.map(\.photos) } + (d.loose.isEmpty ? [] : [d.loose]) }
    }

    /// The photos that the arrow keys go through: the album of the photo, or the loose photos of its decade.
    func sequence(of photo: String, _ store: Store) -> [String] {
        if basketView, basket.contains(photo) { return basket }
        let sorting = store.sorting
        let place = sorting.place(of: photo)
        if place != loosePlace { return sorting.albums.first { $0.key == place }?.photos ?? [photo] }
        let d = Sorting.decade(sorting.estimate(photo))
        return store.timeline.first { $0.decade == d }?.loose ?? [photo]
    }

    // MARK: Basket

    /// The photos for a new album, in the order of the user. The basket stays between the starts of the app.
    var basket: [String] = UserDefaults.standard.stringArray(forKey: "basket") ?? [] {
        didSet { UserDefaults.standard.set(basket, forKey: "basket") }
    }
    /// True while the lightbox goes through the photos of the basket.
    var basketView = false

    func addToBasket(_ photo: String) {
        guard !basket.contains(photo) else { return }
        withAnimation(.snappy(duration: 0.25)) { basket.append(photo) }
    }

    func removeFromBasket(_ photo: String) {
        withAnimation(.snappy(duration: 0.25)) { basket.removeAll { $0 == photo } }
    }

    func clearBasket() {
        withAnimation(.snappy(duration: 0.25)) { basket = [] }
    }

    /// Shows the photos of the basket in the lightbox, in the order of the basket.
    func showBasket() {
        guard let first = basket.first else { return }
        basketView = true
        show(first)
    }

    /// Makes a new album from the basket. The album opens, and its name is in edit.
    func makeAlbum(from store: Store) {
        guard !basket.isEmpty else { return }
        var key = ""
        store.perform("Uusi albumi") { key = store.newAlbum(basket) }
        clearBasket()
        rename(key)
    }

    func toggle(album key: String) {
        openAway = false
        withAnimation(.snappy(duration: 0.3)) { openAlbum = openAlbum == key ? nil : key }
    }

    /// True when the open album is out of view. The bottom of the page then shows it as a drop target.
    var openAway = false

    /// Shows the open album at the bottom of the page when its row is out of view.
    /// The page calls this when it scrolls, and the row calls it when its place changes.
    func updateOpenAway() {
        guard let key = openAlbum, let row = frames.rows[key] else { return }
        let r = frames.toTimeline(row), page = frames.page
        let away = r.maxY < page.minY + 40 || r.minY > page.maxY - 110
        if openAway != away { withAnimation(.snappy(duration: 0.25)) { openAway = away } }
    }

    /// Scrolls the page to an album and puts it in the middle.
    func scrollTo(album key: String) {
        withAnimation(.snappy(duration: 0.35)) { scrollPage(key, .center) }
    }

    func toggle(loose decade: Int) {
        withAnimation(.snappy(duration: 0.3)) { openLoose = openLoose == decade ? nil : decade }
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
    @AppStorage("textScale") private var textScale: Double = 1
    @State private var ui = TimelineState()
    @State private var headers = DecadePositions()
    /// Sets the size of the small photos during a pinch. The pinch point is the pointer, or the middle of the page.
    /// The photo nearest to the pinch point stays under it.
    func pinch(to size: Double) {
        if !ui.pinching {
            ui.pinching = true
            let f = ui.frames
            let p = f.pointer.flatMap { f.page.contains($0) ? $0 : nil } ?? CGPoint(x: f.page.midX, y: f.page.midY)
            var near: (photo: String, r: CGRect, d: CGFloat)?
            for photo in f.strips.keys {
                guard let r = f.frame(photo), r.width > 0, r.height > 0 else { continue }
                let d = hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
                if d < near?.d ?? .infinity { near = (photo, r, d) }
            }
            // Each strip keeps the content at its visible left edge in place.
            var seen = Set<ObjectIdentifier>()
            for strip in f.strips.values where seen.insert(ObjectIdentifier(strip)).inserted {
                strip.startPinch()
            }
            ui.anchor = near.map { n in
                // A point outside the photo keeps its distance from the photo in units of the photo.
                (n.photo, p, CGPoint(x: (p.x - n.r.minX) / n.r.width, y: (p.y - n.r.minY) / n.r.height))
            }
        }
        ui.pinchScale = min(180, max(48, size)) / thumbSize
    }

    /// Stores the new size at the end of a pinch. The photos load their images for the new size.
    /// The measure does not keep its size, so that it does not change the settings of the user.
    func endPinch(keep: Bool) {
        guard ui.pinching else { return }
        let size = (thumbSize * ui.pinchScale / 4).rounded() * 4
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            if keep { thumbSize = size }
            ui.pinchScale = 1
            ui.pinching = false
        }
        ui.updateHover()
        // The rounded size moves the photos a little. The anchor stays for this last layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if !ui.pinching { ui.anchor = nil } }
    }

    var body: some View {
        let timeline = ui.timeline(store)
        ScrollViewReader { scroll in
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
                            if !decade.loose.isEmpty {
                                LooseView(decade: decade, store: store, ui: ui, images: images, size: thumbSize)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    // The pinch scrolls the page directly, without a state of the view. A state would make the whole page again on each frame.
                    .background { PageScroller(ui: ui) }
                    // The basket at the bottom does not cover the last photos.
                    .padding(.bottom, ui.basket.isEmpty && !ui.openAway ? 60 : 140)
                    // The small photos and the rows measure their places in the content. Only the content itself follows the scroll.
                    .coordinateSpace(.named(contentSpace))
                    .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(timelineSpace)).origin } action: { o in
                        ui.frames.origin = o
                        ui.updateOpenAway()
                        ui.updateHover()
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(timelineSpace)) } action: { ui.frames.page = $0 }
                .onAppear {
                    ui.scrollPage = { id, anchor in scroll.scrollTo(id, anchor: anchor) }
                    if PerfProbe.on { PerfProbe.frames = ui.frames; PerfProbe.drift = { [ui] in ui.anchorDrift() } }
                }
                // The title of the decade at the top of the page stays in view.
                .overlay(alignment: .top) { StickyDecade(headers: headers).padding(.horizontal, 24) }
                // The bottom of the page gets darker, as on the review page, so that the boxes at the bottom stand out.
                .overlay(alignment: .bottom) {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.9), location: 0),
                        .init(color: .black.opacity(0.82), location: 0.14),
                        .init(color: .black.opacity(0.66), location: 0.30),
                        .init(color: .black.opacity(0.46), location: 0.47),
                        .init(color: .black.opacity(0.26), location: 0.64),
                        .init(color: .black.opacity(0.1), location: 0.82),
                        .init(color: .black.opacity(0), location: 1),
                    ], startPoint: .bottom, endPoint: .top)
                    .frame(height: 280)
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: 12) {
                        OpenAlbumDock(store: store, ui: ui, images: images)
                        BasketDock(store: store, ui: ui, images: images)
                    }
                    .padding(.bottom, 20)
                }
                // Show an album that opens from a menu, for example a new album.
                .onChange(of: ui.renaming) { _, key in
                    if let key { withAnimation(.snappy(duration: 0.3)) { scroll.scrollTo(key, anchor: .center) } }
                }
        }
        .background(Color.page)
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
                    pinch(to: thumbSize * v.magnification)
                }
                .onEnded { _ in endPinch(keep: true) }
        )
        .perfPinch { size in
            if let size {
                pinch(to: size)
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

/// The basket at the bottom of the page: the last photos as a stack, the name "Uusi albumi" and the count.
/// A click on the stack shows the photos in the lightbox. A click on the text makes the album. A photo that comes on it goes into the basket.
struct BasketDock: View {
    @Environment(\.textScale) private var scale
    let store: Store
    let ui: TimelineState
    let images: PhotoImages

    var body: some View {
        let basket = ui.basket
        if !basket.isEmpty {
            let last = Array(basket.suffix(5))
            let step: CGFloat = last.count > 1 ? min(26, 52 / CGFloat(last.count - 1)) : 0
            HStack(spacing: 12) {
                ZStack(alignment: .leading) {
                    ForEach(Array(last.enumerated()), id: \.element) { j, photo in
                        BasketPhoto(photo: photo, images: images).offset(x: CGFloat(j) * step)
                    }
                }
                .frame(width: 48 + CGFloat(last.count - 1) * step, height: 48, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { ui.showBasket() }
                .help("Näytä kerätyt kuvat")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Uusi albumi").font(.scaled(15, .bold, scale))
                    Text("\(photoCount(basket.count)) · luo napsauttamalla")
                        .font(.scaled(12, .regular, scale))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Button { ui.clearBasket() } label: {
                    Image(systemName: "xmark.circle.fill").imageScale(.large).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Peru uusi albumi")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(width: 360)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.basketBlue.opacity(0.8), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .onTapGesture { ui.makeAlbum(from: store) }
            .help("Tee kerätyistä kuvista albumi")
            .onDrop(of: [.plainText], delegate: PhotoDrop(ui: ui, key: "basket") { photo in
                ui.addToBasket(photo)
            } accepts: { !ui.basket.contains($0) })
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// The open album at the bottom of the page, when the album itself is out of view.
/// A photo that comes on it goes to the end of the album. A click shows the album. The × closes it.
struct OpenAlbumDock: View {
    @Environment(\.textScale) private var scale
    let store: Store
    let ui: TimelineState
    let images: PhotoImages

    var body: some View {
        if ui.openAway, let key = ui.openAlbum, let album = store.sorting.albums.first(where: { $0.key == key }) {
            HStack(spacing: 12) {
                PhotoStack(photos: Array(album.photos.suffix(5)), images: images)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.sorting.name(of: key)).font(.scaled(15, .bold, scale))
                    Text("\(YearField.label(album, store.sorting)) · \(photoCount(album.photos.count))")
                        .font(.scaled(12, .regular, scale))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Button { ui.toggle(album: key) } label: {
                    Image(systemName: "xmark.circle.fill").imageScale(.large).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Sulje albumi")
            }
            .dockBox(border: Color.primary.opacity(0.5))
            .onTapGesture { ui.scrollTo(album: key) }
            .help("Näytä albumi")
            .onDrop(of: [.plainText], delegate: PhotoDrop(ui: ui, key: "open") { photo in
                store.perform("Siirto albumiin") { store.add(photo, to: key) }
            } accepts: { store.sorting.place(of: $0) != key })
            .transition(.move(edge: .bottom).combined(with: .opacity))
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
                BasketPhoto(photo: photo, images: images).offset(x: CGFloat(j) * step)
            }
        }
        .frame(width: 48 + CGFloat(max(0, photos.count - 1)) * step, height: 48, alignment: .leading)
    }
}

extension View {
    /// The look of a box at the bottom of the page.
    func dockBox(border: Color) -> some View {
        self
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(width: 360)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(border, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 12))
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

/// One photo of the basket stack: a square with the middle of the photo.
struct BasketPhoto: View {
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

/// The title and the counts of the project, and a drop target for a new album.
struct TopBar: View {
    @Environment(\.textScale) private var scale
    let store: Store
    let ui: TimelineState
    var targeted: Bool { ui.isHighlighted("new") }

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
            Label("Uusi albumi", systemImage: "plus.rectangle.on.rectangle")
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(targeted ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary))
                .help("Raahaa kuvia tähän. Ne kerätään alalaitaan, ja niistä tulee uusi albumi.")
                .onDrop(of: [.plainText], delegate: PhotoDrop(ui: ui, key: "new") { photo in
                    ui.addToBasket(photo)
                } accepts: { !ui.basket.contains($0) })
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
                        return NSItemProvider(object: (albumDragPrefix + album.key) as NSString)
                    } preview: {
                        AlbumDragPreview(name: sorting.name(of: album.key), photos: album.photos, images: images)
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
            if ui.isHighlighted("merge:" + album.key) {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
        .opacity(ui.liftedAlbum == album.key ? 0.4 : 1)
        .contentShape(Rectangle())
        .onTapGesture { ui.toggle(album: album.key) }
        // The bottom of the page shows the open album when it is out of view.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(contentSpace)) } action: { r in
            ui.frames.rows[album.key] = r
            if ui.openAlbum == album.key { ui.updateOpenAway() }
        }
        // A photo that comes on the edge of the album goes to its start (the side of the name) or to its end.
        .coordinateSpace(.named(albumRowSpace))
        .onDrop(of: [.plainText], delegate: EdgeDrop(ui: ui, album: album.key, stripX: stripX, action: { photo, atStart in
            var order = album.photos.filter { $0 != photo }
            order.insert(photo, at: atStart ? 0 : order.count)
            guard order != album.photos else { return }
            store.perform("Siirto albumiin") {
                if store.sorting.place(of: photo) != album.key { store.move(photo, to: album.key) }
                store.reorder(album: album.key, order)
            }
        }, merge: { source in merge(source) }))
        .contextMenu { AlbumMenu(key: album.key, store: store, ui: ui) }
    }
}

extension AlbumRow {
    /// Joins a dragged album to this album and opens this album.
    func merge(_ source: String) {
        guard source != album.key else { return }
        store.perform("Albumien yhdistäminen") { store.merge(source, into: album.key) }
        if ui.openAlbum != album.key { ui.toggle(album: album.key) }
    }
}

/// The prefix of the drag text of an album.
let albumDragPrefix = "album:"

/// The name of an open album in a field. Return or a click outside keeps the name. Escape cancels the edit.
struct NameField: View {
    @Environment(\.textScale) private var scale
    let key: String
    let store: Store
    let ui: TimelineState
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Albumin nimi", text: $text)
            .textFieldStyle(.plain)
            .font(.scaled(16, .semibold, scale))
            .focused($focused)
            .onAppear {
                text = store.sorting.name(of: key)
                if ui.renaming == key { focused = true; ui.renaming = nil }
            }
            .onChange(of: ui.renaming) { _, k in
                if k == key { focused = true; ui.renaming = nil }
            }
            .onSubmit(save)
            .onChange(of: focused) { _, now in if !now { save() } }
            .onExitCommand { text = store.sorting.name(of: key); focused = false }
    }

    func save() {
        let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != store.sorting.name(of: key) else { text = store.sorting.name(of: key); return }
        store.perform("Nimen muutos") { store.rename(album: key, to: n) }
    }
}

/// The year of an open album as a button. A click puts the year in edit, for example "24.6.1976" or "n. 1977".
struct YearField: View {
    @Environment(\.textScale) private var scale
    let album: Album
    let store: Store
    @State private var editing = false
    @State private var text = ""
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
                .onAppear { focused = true }
                .onSubmit { save() }
                .onChange(of: focused) { _, now in if !now { save() } }
                .onExitCommand { editing = false }
        } else {
            Button(Self.label(album, store.sorting)) {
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
        var ok = true
        store.perform("Vuoden muutos") { ok = store.setYear(album: album.key, from: text) }
        if !ok { NSSound.beep() }
    }
}

/// The actions of an album.
struct AlbumMenu: View {
    let key: String
    let store: Store
    let ui: TimelineState

    var body: some View {
        Button("Nimeä uudelleen") { ui.rename(key) }
        Menu("Yhdistä albumiin") {
            ForEach(otherAlbums(), id: \.key) { a in
                Button(a.name) {
                    store.perform("Albumien yhdistäminen") { store.merge(key, into: a.key) }
                    ui.toggle(album: a.key)
                }
            }
        }
        Divider()
        Button("Poista albumi", role: .destructive) {
            store.perform("Albumin poisto") { store.delete(album: key) }
        }
    }

    func otherAlbums() -> [(key: String, name: String)] {
        let sorting = store.sorting
        return sorting.albums.filter { !$0.photos.isEmpty && $0.key != key }
            .map { (key: $0.key, name: sorting.name(of: $0.key)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The actions of one photo.
struct PhotoMenu: View {
    let photo: String
    let store: Store
    let ui: TimelineState

    var body: some View {
        if store.sorting.place(of: photo) != loosePlace {
            Button("Poista albumista") { store.perform("Poisto albumista") { store.move(photo, to: loosePlace) } }
        }
        Menu("Siirrä albumiin") {
            ForEach(targets(), id: \.key) { a in
                Button(a.name) { store.perform("Siirto albumiin") { store.add(photo, to: a.key) } }
            }
        }
        // A decade with no albums is not on the page. This menu reaches it too.
        Menu("Siirrä vuosikymmenelle") {
            ForEach(Array(stride(from: 1900, through: 2020, by: 10)), id: \.self) { d in
                Button(String(d) + "-luku") { store.perform("Siirto vuosikymmenelle") { store.move(photo, toDecade: d) } }
            }
        }
        Button("Tee uusi albumi tästä kuvasta") {
            var key = ""
            store.perform("Uusi albumi") { key = store.newAlbum([photo]) }
            ui.rename(key)
        }
    }

    func targets() -> [(key: String, name: String)] {
        let sorting = store.sorting
        let now = sorting.place(of: photo)
        return sorting.albums.filter { !$0.photos.isEmpty && $0.key != now }
            .map { (key: $0.key, name: sorting.name(of: $0.key)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The loose photos of a decade, after the albums of the decade. A photo that comes here leaves its album.
struct LooseView: View {
    @Environment(\.textScale) private var scale
    let decade: Decade
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double

    /// The left edge of the strip in the row. A drop left of it puts the photo first.
    @State private var stripX: CGFloat = 200

    var isOpen: Bool { ui.openLoose == decade.decade }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text((decade.years.isEmpty ? "" : "Muut ") + "\(decade.decade)-luvun kuvat")
                    .font(.scaled(16, .semibold, scale))
                    .foregroundStyle(.secondary)
                Text(photoCount(decade.loose.count))
                    .font(.scaled(14, .regular, scale))
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 180, idealWidth: 260, maxWidth: 300, alignment: .leading)
            .padding(.vertical, 12)
            PhotoStrip(photos: decade.loose, place: loosePlace, decade: decade.decade, store: store, ui: ui, images: images, size: size, isOpen: isOpen)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(albumRowSpace)).minX } action: { stripX = $0 }
        }
        // The padding is the same as the padding of an album, so that the texts are in one line.
        .padding(.horizontal, 12)
        // The background changes quickly, also when the album opens with a slower animation.
        .background {
            Rectangle().fill(isOpen ? Color.primary.opacity(0.05) : .clear)
                .animation(.easeOut(duration: 0.12), value: isOpen)
        }
        .contentShape(Rectangle())
        .onTapGesture { ui.toggle(loose: decade.decade) }
        // As in an album, the side of the title puts the photo first, and the right side puts it last.
        // A photo that comes from another decade gets the middle year of this decade.
        .coordinateSpace(.named(albumRowSpace))
        .onDrop(of: [.plainText], delegate: EdgeDrop(ui: ui, album: PhotoStrip.edgeID(loosePlace, decade.decade), stripX: stripX) { photo, atStart in
            var order = decade.loose.filter { $0 != photo }
            order.insert(photo, at: atStart ? 0 : order.count)
            guard order != decade.loose else { return }
            store.perform("Irtokuvien järjestys") {
                if Sorting.decade(store.sorting.estimate(photo)) != decade.decade { store.setYear(photo: photo, decade.decade + 5) }
                if store.sorting.place(of: photo) != loosePlace { store.move(photo, to: loosePlace) }
                store.reorderLoose(order)
            }
        })
        // Put the block under the albums: the line (20) + the gap (12) + the year (64 × text scale) + the gap (12).
        .padding(.leading, 20 + 12 + 64 * scale + 12)
        .background(alignment: .leading) {
            Rectangle().fill(.separator).frame(width: 3).offset(x: 20 - 1.5)
        }
    }
}

/// The place and the scroll of a strip. A plain class, so that a scroll does not draw the strip again.
final class StripFrame {
    /// The place of the strip in the content of the page.
    var rect: CGRect = .zero
    /// The places of the photos in the scroll content of the strip, from its layout.
    var places: [String: CGRect] = [:]
    var offset: CGFloat = 0
    var maxOffset: CGFloat = 0
    /// The width of the scroll content of the strip.
    var contentWidth: CGFloat = 0
    /// The place of the visible left edge of the strip at the start of a pinch, as a part of the content width.
    var pinchPoint: CGFloat?
    /// Scrolls the strip to a horizontal offset at once. The strip sets it.
    var scrollTo: (CGFloat) -> Void = { _ in }

    /// Records the place of the visible left edge at the start of a pinch.
    func startPinch() {
        pinchPoint = contentWidth > 0 ? offset / contentWidth : 0
    }

    /// Keeps the content at the visible left edge in place during a pinch. All strips use this one rule.
    /// The scroll stays between the start and the end of the strip.
    func keepScroll() {
        guard let p = pinchPoint else { return }
        let x = min(max(0, p * contentWidth), maxOffset)
        if abs(x - offset) > 0.25 { scrollTo(x) }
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
            StripLayout(ui: ui, strip: frame, isOpen: isOpen, width: width, size: size) { thumbnails }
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
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(contentSpace)) } action: { r in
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
        let strip = ui.frames.toTimeline(frame.rect)
        let animation: Animation? = f.animated ? .smooth(duration: 0.3) : nil
        // A closed strip scrolls sideways and puts the photo in its middle.
        if !isOpen, p.minX < strip.minX || p.maxX > strip.maxX {
            let x = min(max(0, frame.offset + p.midX - strip.midX), frame.maxOffset)
            withAnimation(animation) { position.scrollTo(x: x) }
        }
        // The page scrolls and puts the photo in the middle of the free page area.
        // The sticky decade title covers the top 70 points of the page.
        let page = ui.frames.page, top = page.minY + 70
        guard p.minY < top || p.maxY > page.maxY - 20 else { return }
        guard abs(page.height - strip.height) > 1 else { return }
        // The anchor puts the point y of the strip at the point y of the page.
        // Find the anchor that puts the middle of the photo at the middle of the free area.
        let y = (top + page.maxY) / 2 - (p.midY - strip.minY) - page.minY
        let anchor = UnitPoint(x: 0, y: y / (page.height - strip.height))
        withAnimation(animation) { ui.scrollPage(pageID, anchor) }
    }

    var thumbnails: some View {
        ForEach(shown, id: \.self) { photo in
            if photos.contains(photo) {
                Thumbnail(photo: photo, images: images, size: size, ui: ui)
                    // The dragged photo leaves an empty place where the drop puts it.
                    .opacity(showsSlot && ui.dragging == photo ? 0 : 1)
                    .overlay { if showsSlot && ui.dragging == photo { DropSlot() } }
                    .id(Thumbnail.id(photo))
                    .contextMenu { PhotoMenu(photo: photo, store: store, ui: ui) }
                    // The layout of the strip keeps the place of the photo.
                    .layoutValue(key: PhotoKey.self, value: photo)
            } else {
                // A photo from another place keeps a free place of its size.
                Thumbnail(photo: photo, images: images, size: size).opacity(0)
                    .overlay { DropSlot() }
            }
        }
    }

    /// The order when the pointer is on the edge of the album row: the dragged photo first or last.
    /// The id of the row edge of a strip. The loose photo strips of the decades share one place, so their ids have the decade.
    static func edgeID(_ place: String, _ decade: Int?) -> String {
        place == loosePlace ? "loose:\(decade ?? 0)" : place
    }

    var edgeOrder: [String]? {
        guard let e = ui.dropEdge, e.album == Self.edgeID(place, decade), let d = ui.dragging else { return nil }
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
        if let image = images.cached(photo, points: size) { return Thumbnail.fit(image.size, in: size) }
        return ui.frames.size(photo) ?? CGSize(width: size, height: size)
    }

    /// The order that a drop at the point gives.
    /// The test uses the places of the photos as the strip shows them now, with the empty place of the dragged photo.
    /// The empty place moves past a photo when the pointer goes past the middle of that photo on the screen.
    /// After the move, the photo is on the other side of the pointer, so the place does not jump back.
    func order(at point: CGPoint, with photo: String) -> [String] {
        let shownNow = shown
        let others = shownNow.filter { $0 != photo }
        guard !others.isEmpty else { return [photo] }
        let gap: CGFloat = 4
        // The point is in the visible part of the strip. A closed strip adds its scroll.
        let x = point.x + (isOpen ? 0 : frame.offset)
        // The place of each shown photo, its row, and the bottom of each row. The layout is the layout of the strip:
        // one row in a closed strip, the rows of FlowLayout in an open strip.
        var places: [(photo: String, x: CGFloat, w: CGFloat, row: Int)] = []
        var bottoms: [CGFloat] = []
        var px: CGFloat = 0, top: CGFloat = 0, rowHeight: CGFloat = 0
        for p in shownNow {
            let s = photoSize(p)
            if isOpen, px > 0, px + s.width > width {
                bottoms.append(top + rowHeight)
                top += rowHeight + gap
                px = 0; rowHeight = 0
            }
            places.append((p, px, s.width, bottoms.count))
            px += s.width + gap
            rowHeight = max(rowHeight, s.height)
        }
        bottoms.append(top + rowHeight)
        // The strip is at least as high as a small photo and centers lower rows vertically.
        // Remove the free space above the rows from the point.
        let y = point.y - inset - max(0, (size - (top + rowHeight)) / 2)
        // Find the row under the pointer. A point in a gap goes to the row above it.
        let r = bottoms.firstIndex { y < $0 + gap / 2 } ?? bottoms.count - 1
        // Put the photo before the first other photo of the row whose middle is right of the pointer.
        let inRow = places.filter { $0.row == r && $0.photo != photo }
        // A row with only the empty place keeps the order. Without this test, the photo goes to the end of the strip.
        if inRow.isEmpty, shownNow.contains(photo) { return shownNow }
        var i = others.count
        if let next = inRow.first(where: { x < $0.x + $0.w / 2 }) {
            i = others.firstIndex(of: next.photo) ?? i
        } else if let last = inRow.last {
            i = (others.firstIndex(of: last.photo) ?? i - 1) + 1
        }
        var order = others
        order.insert(photo, at: min(i, order.count))
        return order
    }

    /// Puts the dropped photo into the album, at the place of the preview.
    func drop(_ photo: String, order: [String]) {
        guard order != photos else { return }
        // The loose photos of a decade keep the order of the user. A photo from another decade gets the middle year of this decade.
        if place == loosePlace {
            store.perform("Irtokuvien järjestys") {
                if let decade, Sorting.decade(store.sorting.estimate(photo)) != decade { store.setYear(photo: photo, decade + 5) }
                if store.sorting.place(of: photo) != loosePlace { store.move(photo, to: loosePlace) }
                store.reorderLoose(order)
            }
            return
        }
        store.perform("Siirto") {
            if store.sorting.place(of: photo) != place { store.move(photo, to: place) }
            store.reorder(album: place, order)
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
    @ViewBuilder let content: Content

    var body: some View {
        let live = ui.pinchScale
        // During a pinch, only the strips near the visible part of the page change their size.
        // The other strips change at the end of the pinch. A new layout of all strips on each frame is too slow.
        let scale = live == 1 || ui.isNearView(strip.rect) ? live : 1
        // The strip keeps the same views and the same scroll view in both states and changes only the layout.
        // The same layout type in both states keeps the views of the photos. An equal layout value makes no new layout.
        FlowLayout(spacing: 4, oneRow: !isOpen, scale: scale, strip: strip, frames: ui.frames) { content }
            // Each strip is at least as high as a small photo. Thus all closed albums have the same height,
            // also an album with only wide photos.
            .frame(width: isOpen ? width : nil, alignment: .leading)
            .frame(minHeight: size * scale)
    }
}

/// The name of the coordinate space of an album row.
let albumRowSpace = "albumRow"

/// The edge of an album row under the pointer during a drag.
struct DropEdge: Equatable {
    let album: String
    let atStart: Bool
}

/// The drop target of an album row outside its strip. Left of the strip, the photo goes first. Right of it, the photo goes last.
struct EdgeDrop: DropDelegate {
    let ui: TimelineState
    let album: String
    let stripX: CGFloat
    let action: (String, Bool) -> Void
    /// Joins a dragged album to this album. A loose photo row has none.
    var merge: ((String) -> Void)? = nil

    /// The dragged album, when this row takes it.
    var albumDrag: String? {
        guard merge != nil, let a = ui.draggingAlbum, a != album else { return nil }
        return a
    }

    func validateDrop(info: DropInfo) -> Bool { ui.dragging != nil || albumDrag != nil }

    func dropEntered(info: DropInfo) {
        if albumDrag != nil { ui.enter("merge:" + album) } else { update(info) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if albumDrag != nil { ui.leave("merge:" + album) }
        if ui.dropEdge?.album == album { withAnimation(ReorderDrop.curve) { ui.dropEdge = nil } }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = albumDrag, let merge {
            ui.endDrag()
            merge(source)
            return true
        }
        guard let photo = ui.dragging else { return false }
        let atStart = info.location.x < stripX
        ui.endDrag()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { action(photo, atStart) }
        return true
    }

    func update(_ info: DropInfo) {
        guard ui.dragging != nil else { return }
        let e = DropEdge(album: album, atStart: info.location.x < stripX)
        if ui.dropEdge != e { withAnimation(ReorderDrop.curve) { ui.dropEdge = e } }
    }
}

/// A drop target for a dragged photo. It moves the photo, so the pointer shows no plus sign.
/// While the pointer is on the target, the old place of the photo looks empty.
struct PhotoDrop: DropDelegate {
    let ui: TimelineState
    /// The key of the highlight of the target.
    let key: String
    let action: (String) -> Void
    var accepts: (String) -> Bool = { _ in true }

    func validateDrop(info: DropInfo) -> Bool { ui.dragging.map(accepts) ?? false }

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
        guard let photo = ui.dragging else { return false }
        ui.endDrag()
        action(photo)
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
    /// The shortest time between two changes of the preview.
    static let interval: TimeInterval = 0.12

    /// The dragged album, when this strip takes it. The strip of another album takes it and joins the two albums.
    var albumDrag: String? {
        guard strip.place != loosePlace, let a = strip.ui.draggingAlbum, a != strip.place else { return nil }
        return a
    }

    func validateDrop(info: DropInfo) -> Bool {
        (strip.ui.dragging != nil || albumDrag != nil) && info.hasItemsConforming(to: [.plainText])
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
        strip.ui.cancelPreview(of: strip.place)
        strip.ui.leave()
        withAnimation(Self.curve) { preview = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = albumDrag {
            strip.ui.endDrag()
            strip.store.perform("Albumien yhdistäminen") { strip.store.merge(source, into: strip.place) }
            if strip.ui.openAlbum != strip.place { strip.ui.toggle(album: strip.place) }
            return true
        }
        guard let photo = strip.ui.dragging else { return false }
        // A change that still waits is the place of the drop.
        let waiting = strip.ui.previewOwner == strip.place
        strip.ui.cancelPreview()
        let order = waiting ? strip.order(at: info.location, with: photo) : preview ?? strip.order(at: info.location, with: photo)
        strip.ui.endDrag()
        // The new order of the album is the order of the preview, so the photos do not move again.
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            strip.drop(photo, order: order)
            preview = nil
        }
        return true
    }

    func update(_ info: DropInfo) {
        guard let photo = strip.ui.dragging else { return }
        let order = strip.order(at: info.location, with: photo)
        let ui = strip.ui
        ui.cancelPreview()
        guard order != preview else { return }
        // The first change comes at once. A quick next change waits until the interval is over.
        // Only the last order of the wait is shown, so a fast pass over many photos gives one smooth move.
        let wait = ui.previewTime + Self.interval - ProcessInfo.processInfo.systemUptime
        let binding = $preview
        let apply = {
            ui.previewPending = nil
            ui.previewOwner = nil
            // A drag that ended in the wait does not change the preview.
            guard ui.dragging == photo else { return }
            ui.previewTime = ProcessInfo.processInfo.systemUptime
            withAnimation(Self.curve) { binding.wrappedValue = order }
        }
        if wait <= 0 {
            apply()
        } else {
            let item = DispatchWorkItem(block: apply)
            ui.previewPending = item
            ui.previewOwner = strip.place
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: item)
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
        // A photo in the basket has a blue frame.
        .overlay {
            if ui?.basket.contains(photo) == true {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.basketBlue, lineWidth: 3)
            }
        }
        // The photo in the lightbox hides. Its large copy flies from this place and back, over the empty place.
        .opacity(ui?.lightbox == photo || ui?.lifted == photo ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { ui?.show(photo) }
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
            guard ui?.isDragging != true else { return }
            zoom(inside)
        }
        // After the drag, the zoom follows the pointer again.
        .onChange(of: ui?.isDragging) { _, now in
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
            return NSItemProvider(object: photo as NSString)
        } preview: {
            // The preview gets no size from a layout, so it keeps its ideal size.
            Thumbnail(photo: photo, images: images, size: size, whole: whole).fixedSize()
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
