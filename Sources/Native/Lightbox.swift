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
    /// The zoom and the move of the photo. A pinch, a drag and a scroll change them.
    @State private var zoomPan = ZoomPan()
    /// The full size image of the photo. It loads when the zoom goes past the pixels of the big image.
    @State private var sharp: NSImage?
    /// The photo whose full size image the lightbox asked for. The lightbox asks only once for each photo.
    @State private var sharpAsked: String?
    /// The frame of the lightbox in the coordinate space of the time line. The pinch point and the pan limits use it.
    @State private var area: CGRect = .zero
    /// The monitor of the scroll events. A scroll with two fingers moves the zoomed photo.
    @State private var scrollMonitor: Any?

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
                // The zoom is the same as the zoom of the small copy, so the start and the end do not jump.
                PhotoImage(image: image, zoom: open ? 1 : restZoom ?? ui.openZoom)
                .frame(width: r.width, height: r.height)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: open ? 0 : 6))
                // The zoom grows the photo around the middle of its fit frame. The pan then moves it.
                .scaleEffect(zoomPan.zoom)
                .offset(zoomPan.pan)
                .position(x: r.midX, y: r.midY)
                // A click on the photo closes the lightbox. A click on a zoomed photo does nothing, because it is often the start of a drag.
                .onTapGesture { if !moving, !zoomPan.isZoomed { close() } }
                // A drag with the mouse moves the zoomed photo.
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { v in zoomPan.drag(by: v.translation, fit: end, area: area) }
                        .onEnded { _ in zoomPan.endDrag() }
                )
                // The same menu as on the small photo. The lightbox stays on the photo after a move.
                .contextMenu { PhotoMenu(photo: photo, store: store, ui: ui, close: closeAfterMove) }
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
                        MovePicker(photo: photo, store: store, ui: ui) { moving = false; closeAfterMove() }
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
                        let point = CGPoint(x: v.startLocation.x + area.minX, y: v.startLocation.y + area.minY)
                        zoomPan.pinch(by: v.magnification, at: point, fit: end)
                        loadSharp(photo, shown: image, fit: end)
                    }
                    .onEnded { _ in
                        withAnimation(.spring(duration: 0.3, bounce: 0)) { zoomPan.endPinch(fit: end, area: area) }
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

    /// Shows the photo at the fit size at once.
    func resetZoom() {
        withoutAnimation { zoomPan.reset() }
    }

    /// Loads the full size image when the zoomed photo needs more pixels than the shown image has.
    /// The shown image stays until the full size image comes.
    func loadSharp(_ photo: String, shown: NSImage?, fit: CGRect) {
        guard sharp == nil, sharpAsked != photo, let shown else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let pixels = shown.representations.map { CGFloat($0.pixelsWide) }.max() ?? shown.size.width
        guard fit.width * zoomPan.zoom * scale > pixels * 1.1 else { return }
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
            guard ui.lightbox != nil, open, !moving, zoomPan.isZoomed, zoomPan.pinchStart == nil else { return event }
            // A wheel gives lines. A trackpad gives points.
            let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            let fit = Self.fit((sharp ?? big ?? images.anyCached(ui.lightbox!))?.size ?? CGSize(width: 3, height: 2), in: box)
            withoutAnimation {
                zoomPan.move(by: CGSize(width: event.scrollingDeltaX * k, height: event.scrollingDeltaY * k), fit: fit, area: area)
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
        if !zoomPan.isAtFit {
            // Go back to the fit size first, quickly. The close flight then starts from the fit frame.
            withAnimation(.easeOut(duration: 0.15)) { zoomPan.reset() }
            Task {
                try? await Task.sleep(for: .seconds(0.16))
                if ui.lightbox == photo { flyOut(photo) }
            }
        } else {
            flyOut(photo)
        }
    }

    /// Closes the lightbox after a move of the photo to another place.
    /// The page first shows the small copy at its new place. Then the page can scroll to it, and the photo flies there.
    func closeAfterMove() {
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            close()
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
            restZoom = whole ? 1 : ui.frames.restZoom(photo)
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
        if let s = ui.settle, s.whole { ui.hoverStays(on: s.photo) }
        ui.settle = nil
        // The window can give the free focus to the search field.
        Task { ui.endSearch() }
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
        if place == loosePlace {
            t = "Irtokuvat · " + decadeTitle(Sorting.decade(sorting.estimate(photo)))
        } else {
            t = sorting.name(of: place)
        }
        let seq = ui.sequence(of: photo)
        if seq.count > 1, let i = seq.firstIndex(of: photo) { t += " · \(i + 1)/\(seq.count)" }
        return t
    }

    /// The year of the photo, for example "1968" or "n. 1975".
    func year(_ photo: String) -> String { store.sorting.yearLabel(ofPhoto: photo) }

    /// The caption of the photo in quotes, or nil when it has none or when it is only the year.
    func photoCaption(_ photo: String) -> String? {
        store.sorting.caption(of: photo).map { "“\($0)”" }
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
            let blocks = ui.blocks()
            guard let b = blocks.firstIndex(where: { $0.contains(photo) }) else { return true }
            let t = b + (press.key == .downArrow ? 1 : -1)
            if t >= 0, t < blocks.count, let first = blocks[t].first { ui.go(to: first, repeated: repeated) }
            return true
        }
        let seq = ui.sequence(of: photo)
        guard let i = seq.firstIndex(of: photo) else { return false }
        let place = store.sorting.place(of: photo)
        if press.modifiers.contains(.option), press.key == .leftArrow || press.key == .rightArrow {
            // The loose photos of a decade and an album keep their own orders.
            // A loose photo moves among the shown loose photos of its decade.
            let group = place == loosePlace ? ui.looseGroup(of: photo) : seq
            guard let k = group.firstIndex(of: photo) else { return true }
            let t = k + (press.key == .rightArrow ? 1 : -1)
            guard t >= 0, t < group.count else { return true }
            var order = group
            order.remove(at: k)
            order.insert(photo, at: t)
            let target: Place = place == loosePlace ? .loose(decade: Sorting.decade(store.sorting.estimate(photo))) : .album(place)
            ui.put([photo], in: target, shown: order)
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
