import AppKit
import SwiftUI

/// The coordinate space of the time line. The flight of the lightbox uses it.
nonisolated let timelineSpace = "timeline"
/// The coordinate space of the content of the page. It moves with the vertical scroll of the page.
/// The small photos measure their places in it, so that a scroll of the page does not measure them again.
nonisolated let contentSpace = "content"

/// The final zoom of a small photo when the lightbox closes.
struct Settle: Equatable {
    let photo: String
    let whole: Bool
}

/// A large view of one photo over the page. The photo flies from its small copy and back.
/// The small copy stays in its place under the lightbox.
/// The arrow keys show the other photos of the same album or loose photo block.
struct Lightbox: View {
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    /// Scrolls the page so that the small copy of a photo is in view. The close flight then lands in view.
    let reveal: (String) -> Void
    @Environment(\.textScale) private var scale
    @State private var big: NSImage?
    @State private var moving = false
    /// False at the small copy, true at the full size. The flight animates this value.
    @State private var open = false
    /// The free area for the photo, above the texts. It is zero until the layout measures it.
    @State private var box: CGRect = .zero
    /// True from the start of the lightbox until the open flight starts. The flight waits for the measure of the free area.
    @State private var waiting = false
    /// The zoom of the small copy at the end of the close flight, or nil before the close.
    /// The open flight starts from the zoom that the time line read at the click.
    @State private var restZoom: CGFloat?
    @FocusState private var focused: Bool
    /// The zoom of the photo over its fit size. One is the fit size. A pinch changes it.
    @State private var zoom: CGFloat = 1
    /// The move of the middle of the zoomed photo from the middle of the free area, in points.
    @State private var pan: CGSize = .zero
    /// The zoom and the move at the start of a pinch or a drag, or nil when no pinch or drag runs.
    @State private var pinchStart: (zoom: CGFloat, pan: CGSize)?
    @State private var dragStart: CGSize?
    /// The full size image of the photo. It loads when the zoom goes past the pixels of the big image.
    @State private var sharp: NSImage?
    /// The photo whose full size image the lightbox asked for. The lightbox asks only once for each photo.
    @State private var sharpAsked: String?
    /// The frame of the lightbox in the coordinate space of the time line. The pinch point and the pan limits use it.
    @State private var area: CGRect = .zero
    /// The monitor of the scroll events. A scroll with two fingers moves the zoomed photo.
    @State private var scrollMonitor: Any?

    /// The largest zoom.
    static let maxZoom: CGFloat = 8

    var body: some View {
        if let photo = ui.lightbox {
            let image = sharp ?? big ?? images.anyCached(photo)
            let size = image?.size ?? CGSize(width: 3, height: 2)
            let end = Self.fit(size, in: box)
            // A photo without a small copy on the page grows a little from the middle of the free area.
            let start = ui.frames.frame(photo) ?? end.insetBy(dx: end.width * 0.1, dy: end.height * 0.1)
            let r = open ? end : start
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(.black.opacity(0.85))
                    .background(.ultraThinMaterial)
                    .opacity(open ? 1 : 0)
                    .onTapGesture { if moving { moving = false } else { close() } }
                Group {
                    if let image {
                        // The zoom is the same as the zoom of the small copy, so the start and the end do not jump.
                        Image(nsImage: image).resizable().interpolation(.high)
                            .scaleEffect(open ? 1 : restZoom ?? ui.openZoom)
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: r.width, height: r.height)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: open ? 0 : 6))
                // The zoom grows the photo around the middle of its fit frame. The pan then moves it.
                .scaleEffect(zoom)
                .offset(pan)
                .position(x: r.midX, y: r.midY)
                // A click on the photo closes the lightbox. A click on a zoomed photo does nothing, because it is often the start of a drag.
                .onTapGesture { if !moving, zoom == 1 { close() } }
                // A drag with the mouse moves the zoomed photo.
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { v in
                            guard zoom > 1 else { return }
                            let s = dragStart ?? pan
                            dragStart = s
                            pan = clamp(CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height), zoom: zoom, fit: end)
                        }
                        .onEnded { _ in dragStart = nil }
                )
                // The same menu as on the small photo. The lightbox stays on the photo after a move.
                .contextMenu { PhotoMenu(photo: photo, store: store, ui: ui, close: close) }
                VStack(spacing: 10) {
                    // The free area for the photo. The photo itself flies in the layer below.
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(timelineSpace)) } action: { box = $0 }
                    // The texts sit in a box over the photo. The zoomed photo moves under the box, and the box stays in its place.
                    VStack(spacing: 6) {
                    // One line: the album and the place of the photo in it, then the year in a dimmer color.
                    // A long name is cut, so that the year stays in view.
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(title(photo))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(year(photo))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .font(.scaled(15, .regular, scale))
                    // A button with no size gives the key M. The move is also in the menu of the photo.
                    .background {
                        Button("Siirrä albumiin…") { moving = true }
                            .keyboardShortcut("m", modifiers: [])
                            .frame(width: 0, height: 0)
                            .opacity(0)
                            .accessibilityHidden(true)
                            .disabled(moving)
                    }
                    if let text = photoCaption(photo) {
                        Text(text)
                            .font(.scaled(15, .regular, scale).italic())
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.35))
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .environment(\.colorScheme, .dark)
                    // The box is as wide as its texts, up to a limit.
                    .frame(maxWidth: 900 * scale)
                    if moving {
                        MovePicker(photo: photo, store: store) { moving = false; close() }
                            .frame(width: 480 * scale)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(open ? 1 : 0)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(timelineSpace)) } action: { area = $0 }
            // A pinch zooms the photo around the point between the fingers. A zoom under the fit size springs back at the end.
            .gesture(
                MagnifyGesture()
                    .onChanged { v in
                        guard open, !moving else { return }
                        let s = pinchStart ?? (zoom, pan)
                        pinchStart = s
                        let z = min(Self.maxZoom * 1.15, max(0.5, s.zoom * v.magnification))
                        let q = CGPoint(x: v.startLocation.x + area.minX - end.midX, y: v.startLocation.y + area.minY - end.midY)
                        // The point of the photo under the fingers stays under the fingers.
                        zoom = z
                        pan = CGSize(width: q.x - (q.x - s.pan.width) * z / s.zoom, height: q.y - (q.y - s.pan.height) * z / s.zoom)
                        loadSharp(photo, shown: image, fit: end)
                    }
                    .onEnded { _ in
                        pinchStart = nil
                        withAnimation(.spring(duration: 0.3, bounce: 0)) {
                            if zoom <= 1 {
                                zoom = 1
                                pan = .zero
                            } else {
                                let z = min(zoom, Self.maxZoom)
                                // A zoom over the largest zoom springs back around the middle of the view.
                                pan = clamp(CGSize(width: pan.width * z / zoom, height: pan.height * z / zoom), zoom: z, fit: end)
                                zoom = z
                            }
                        }
                    }
            )
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear {
                focused = true
                waiting = true
                // Let the layout measure the free area first. Then fly.
                Task { flyIn() }
                watchScroll()
            }
            .onDisappear { stopScroll() }
            // Another photo shows at the fit size.
            .onChange(of: photo) { resetZoom() }
            .onChange(of: box) { flyIn() }
            // The page behind does not take the focus while the lightbox is open. Get the focus back when it goes away.
            .onChange(of: focused) { _, now in if !now && !moving { focused = true } }
            // The lightbox takes the focus again when the move picker closes.
            .onChange(of: moving) { _, now in if !now { focused = true } }
            // Tab and Shift-Tab do not move the focus to the page behind.
            .onKeyPress(.tab, phases: [.down, .repeat]) { _ in .handled }
            // A held key repeats the step. The closure reads the photo from the state, because a repeat can come before the next body.
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .escape], phases: [.down, .repeat]) { press in
                guard let now = ui.lightbox else { return .ignored }
                return key(press, now) ? .handled : .ignored
            }
            .task(id: "\(images.generation)/\(photo)") {
                big = nil
                sharp = nil
                big = await images.image(photo, points: 1000)
            }
        }
    }

    /// Starts the open flight when the free area has its size. The flight starts only once for each opening.
    func flyIn() {
        guard waiting, box.width > 0, box.height > 0 else { return }
        waiting = false
        withAnimation(Self.curve(0.32)) { open = true }
    }

    // MARK: Zoom

    /// The pan that keeps the zoomed photo in the lightbox. A photo that is larger than the lightbox covers it with no gaps.
    /// A photo that is smaller than the lightbox stays in it.
    func clamp(_ p: CGSize, zoom z: CGFloat, fit: CGRect) -> CGSize {
        func limit(_ v: CGFloat, _ mid: CGFloat, _ length: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            // The limits of the middle of the photo.
            let a = lo + length / 2 - mid, b = hi - length / 2 - mid
            return min(max(a, b), max(min(a, b), v))
        }
        return CGSize(width: limit(p.width, fit.midX, fit.width * z, area.minX, area.maxX),
                      height: limit(p.height, fit.midY, fit.height * z, area.minY, area.maxY))
    }

    /// Shows the photo at the fit size at once.
    func resetZoom() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            zoom = 1
            pan = .zero
            pinchStart = nil
            dragStart = nil
        }
    }

    /// Loads the full size image when the zoomed photo needs more pixels than the shown image has.
    /// The shown image stays until the full size image comes.
    func loadSharp(_ photo: String, shown: NSImage?, fit: CGRect) {
        guard sharp == nil, sharpAsked != photo, let shown else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let pixels = shown.representations.map { CGFloat($0.pixelsWide) }.max() ?? shown.size.width
        guard fit.width * zoom * scale > pixels * 1.1 else { return }
        sharpAsked = photo
        Task {
            let image = await images.full(photo)
            // The user can go to another photo before the image comes.
            if ui.lightbox == photo, let image { sharp = image }
        }
    }

    /// Moves the zoomed photo with a scroll on the trackpad or with the wheel of the mouse.
    /// A scroll that comes when the photo has the fit size goes on to the views as before.
    func watchScroll() {
        stopScroll()
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard ui.lightbox != nil, open, !moving, zoom > 1, pinchStart == nil else { return event }
            // A wheel gives lines. A trackpad gives points.
            let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            let fit = Self.fit((sharp ?? big ?? images.anyCached(ui.lightbox!))?.size ?? CGSize(width: 3, height: 2), in: box)
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                pan = clamp(CGSize(width: pan.width + event.scrollingDeltaX * k, height: pan.height + event.scrollingDeltaY * k), zoom: zoom, fit: fit)
            }
            return nil
        }
    }

    func stopScroll() {
        if let m = scrollMonitor { NSEvent.removeMonitor(m) }
        scrollMonitor = nil
    }

    /// Flies the photo back to its small copy and then closes the lightbox.
    func close() {
        guard let photo = ui.lightbox else { return }
        moving = false
        guard open else {
            // The open flight did not start. Close at once.
            finish()
            return
        }
        if zoom != 1 || pan != .zero {
            // Go back to the fit size first, quickly. The close flight then starts from the fit frame.
            pinchStart = nil
            dragStart = nil
            withAnimation(.easeOut(duration: 0.15)) {
                zoom = 1
                pan = .zero
            }
            Task {
                try? await Task.sleep(for: .seconds(0.16))
                if ui.lightbox == photo { flyOut(photo) }
            }
        } else {
            flyOut(photo)
        }
    }

    /// Flies the photo from the fit frame back to its small copy.
    func flyOut(_ photo: String) {
        reveal(photo)
        // The scroll moves the small copy. Its new place is known after the next layout.
        Task {
            // The small copy gets its final zoom now, from the place of the pointer. The flight lands on that zoom,
            // and the small copy does not zoom again after the landing.
            let whole = ui.frames.pointer.map { ui.frames.frame(photo)?.contains($0) ?? false } ?? false
            ui.settle = Settle(photo: photo, whole: whole)
            restZoom = whole ? 1 : 1.25
            // The lightbox goes away only when the animation has ended in full, so that the photo does not jump at the end.
            withAnimation(Self.curve(0.26), completionCriteria: .removed) { open = false } completion: { finish() }
        }
    }

    /// Removes the lightbox. The state of this view stays, so reset it for the next opening.
    func finish() {
        waiting = false
        open = false
        box = .zero
        big = nil
        restZoom = nil
        sharp = nil
        sharpAsked = nil
        resetZoom()
        stopScroll()
        ui.lightbox = nil
        ui.settle = nil
        ui.basketView = false
    }

    /// The curve of the flights. It has no spring, so the photo stops exactly at the end.
    static func curve(_ duration: Double) -> Animation { .timingCurve(0.45, 0, 0.2, 1, duration: duration) }

    /// The largest rectangle with the shape of the photo in the middle of the box.
    static func fit(_ s: CGSize, in box: CGRect) -> CGRect {
        guard s.width > 0, s.height > 0, box.width > 0, box.height > 0 else { return CGRect(x: box.midX, y: box.midY, width: 0, height: 0) }
        let k = min(box.width / s.width, box.height / s.height)
        let w = s.width * k, h = s.height * k
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    // MARK: Texts

    /// The album of the photo and its place in it, for example "Juhannus · 3/12".
    func title(_ photo: String) -> String {
        let sorting = store.sorting
        let place = sorting.place(of: photo)
        var t: String
        if ui.basketView, ui.basket.contains(photo) {
            t = "Uusi albumi (keskeneräinen)"
        } else if place == loosePlace {
            t = "Irtokuvat · \(Sorting.decade(sorting.estimate(photo)))-luku"
        } else {
            t = sorting.name(of: place)
        }
        let seq = ui.sequence(of: photo, store)
        if seq.count > 1, let i = seq.firstIndex(of: photo) { t += " · \(i + 1)/\(seq.count)" }
        return t
    }

    /// The year of the photo. An album gives its year. A loose photo gives the year of the user, of its caption, or an estimate.
    func year(_ photo: String) -> String {
        let sorting = store.sorting
        let place = sorting.place(of: photo)
        if place != loosePlace, let album = sorting.albums.first(where: { $0.key == place }) {
            let t = sorting.yearText(of: place, photos: album.photos)
            return t.isEmpty ? "n. \(sorting.estimate(album: place, photos: album.photos))" : t
        } else if let y = store.state.years[photo] {
            return String(y)
        } else if let d = sorting.captionDate(of: photo) {
            return d.text
        }
        return "n. \(sorting.estimate(photo))"
    }

    /// The caption of the photo in quotes, or nil when it has none or when it is only the year.
    func photoCaption(_ photo: String) -> String? {
        let cap = (store.data.captions[photo] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return cap.isEmpty || cap == year(photo) ? nil : "“\(cap)”"
    }

    // MARK: Keys

    /// Arrow: one photo. Shift and arrow: ten photos. Home and End: the first and the last photo.
    /// Up and down: the album above or below. Option and arrow: move the photo one place in its album. Escape: close.
    /// A held arrow key repeats its step. The page behind follows only when the repeat stops.
    /// Escape and Option with an arrow do not repeat, so that a held key does not move the photo far by accident.
    func key(_ press: KeyPress, _ photo: String) -> Bool {
        let repeated = press.phase == .repeat
        if repeated, press.key == .escape || press.modifiers.contains(.option) { return true }
        if press.key == .escape {
            if moving { moving = false } else { close() }
            return true
        }
        guard !moving else { return false }
        if press.key == .upArrow || press.key == .downArrow {
            // Up and down: the first photo of the album or loose photo block above or below, in the order of the page.
            let blocks = ui.blocks(store)
            guard let b = blocks.firstIndex(where: { $0.contains(photo) }) else { return true }
            let t = b + (press.key == .downArrow ? 1 : -1)
            if t >= 0, t < blocks.count, let first = blocks[t].first { ui.go(to: first, repeated: repeated) }
            return true
        }
        let seq = ui.sequence(of: photo, store)
        guard let i = seq.firstIndex(of: photo) else { return false }
        let place = store.sorting.place(of: photo)
        if press.modifiers.contains(.option), press.key == .leftArrow || press.key == .rightArrow {
            // The basket, the loose photos of a decade and an album keep their own orders.
            // A loose photo moves among the shown loose photos of its decade.
            let inBasket = ui.basketView && ui.basket.contains(photo)
            let group = place == loosePlace && !inBasket ? ui.looseGroup(of: photo, store) : seq
            guard let k = group.firstIndex(of: photo) else { return true }
            let t = k + (press.key == .rightArrow ? 1 : -1)
            guard t >= 0, t < group.count else { return true }
            var order = group
            order.remove(at: k)
            order.insert(photo, at: t)
            if inBasket {
                ui.basket = order
            } else if place == loosePlace {
                ui.putLoose(photo, decade: Sorting.decade(store.sorting.estimate(photo)), shown: order, store)
            } else {
                store.put(photo, in: .album(place), order: order)
            }
            return true
        }
        var j = i
        switch press.key {
        case .leftArrow: j = max(0, i - (press.modifiers.contains(.shift) ? 10 : 1))
        case .rightArrow: j = min(seq.count - 1, i + (press.modifiers.contains(.shift) ? 10 : 1))
        case .home: j = 0
        case .end: j = seq.count - 1
        default: return false
        }
        if j != i { ui.go(to: seq[j], repeated: repeated) }
        return true
    }
}

/// A search field and a list of albums. The choice moves the photo to that album, to a new album or to the loose photos.
struct MovePicker: View {
    let photo: String
    let store: Store
    let done: () -> Void
    @Environment(\.textScale) private var scale
    @State private var query = ""
    @FocusState private var focused: Bool

    struct Option: Identifiable {
        let id: String
        let text: String
    }

    var options: [Option] {
        let sorting = store.sorting
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = sorting.sortedAlbums().map { a -> Option in
            let y = sorting.yearText(of: a.key, photos: a.photos)
            let year = y.isEmpty ? "n. \(sorting.estimate(album: a.key, photos: a.photos))" : y
            return Option(id: a.key, text: "\(year) · \(sorting.name(of: a.key)) (\(a.photos.count))")
        }
        if !q.isEmpty {
            list = list.filter { $0.text.localizedCaseInsensitiveContains(q) }
            // A decade, for example "1950", "50" or "50-luku", gives the loose photos of that decade first.
            if let d = Self.decade(q) { list.insert(Option(id: Self.decadePrefix + String(d), text: "\(d)-luvun irtokuvat"), at: 0) }
            list.append(Option(id: newAlbumPrefix + q, text: "Uusi albumi: \(q)"))
        }
        list.append(Option(id: loosePlace, text: "Ei albumia (irtokuva)"))
        return list
    }

    var body: some View {
        let now = store.sorting.place(of: photo)
        VStack(spacing: 6) {
            TextField("Hae albumia, esim. rippi", text: $query)
                .textFieldStyle(.roundedBorder)
                .font(.scaled(16, .regular, scale))
                .focused($focused)
                .onAppear { focused = true }
                // Tab does not move the focus out of the lightbox.
                .onKeyPress(.tab, phases: [.down, .repeat]) { _ in .handled }
                .onSubmit { if let first = options.first { choose(first.id) } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(options) { o in
                        Button { choose(o.id) } label: {
                            Text(o.text)
                                .font(.scaled(13, .regular, scale))
                                .fontWeight(o.id == now ? .bold : .regular)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
            }
            .frame(maxHeight: 260)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.page))
        }
    }

    static let decadePrefix = "decade:"

    /// Reads a decade from a search text: "1950", "195", "50", "50-luku" or "1950-luku".
    static func decade(_ q: String) -> Int? {
        let digits = q.prefix { $0.isASCII && $0.isNumber }
        var rest = q.dropFirst(digits.count).lowercased()
        if rest.hasPrefix("-") { rest.removeFirst() }
        guard (2...4).contains(digits.count), ["", "luku", "l", "l.", "s"].contains(rest), var n = Int(digits) else { return nil }
        switch digits.count {
        case 2: n = n < 30 ? 2000 + n : 1900 + n
        case 3: n *= 10
        default: break
        }
        guard n % 10 == 0, (1850...2090).contains(n) else { return nil }
        return n
    }

    func choose(_ key: String) {
        let now = store.sorting.place(of: photo)
        if key.hasPrefix(Self.decadePrefix), let d = Int(key.dropFirst(Self.decadePrefix.count)) {
            store.move(photo, toDecade: d)
        } else if key.hasPrefix(newAlbumPrefix), store.sorting.albums.first(where: { $0.key == key }) == nil {
            store.newAlbum([photo], name: String(key.dropFirst(newAlbumPrefix.count)))
        } else if key == loosePlace {
            store.removeFromAlbum(photo)
        } else if key != now {
            store.add(photo, to: key)
        }
        done()
    }
}
