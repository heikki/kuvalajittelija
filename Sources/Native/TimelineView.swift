import AppKit
import SwiftUI

/// The native view of the sorting: a time line by decades and years.
struct TimelineView: View {
    let model: AppModel
    let store: Store
    let images: PhotoImages
    @AppStorage("thumbSize") private var thumbSize: Double = 64
    @AppStorage(LooseSidebar.sizeKey) private var looseSize: Double = LooseSidebar.defaultSize
    @AppStorage("textScale") private var textScale: Double = 1
    /// The free space at the left and at the right of the page.
    static let margin: CGFloat = 24
    @State private var ui: TimelineState
    @State private var headers = DecadePositions()
    @State private var end = PageEnd()

    init(model: AppModel) {
        self.model = model
        store = model.store
        images = model.images
        _ui = State(initialValue: TimelineState(store: model.store))
    }
    /// The stored size of the photos that a pinch changes: the side bar, or the page.
    func storedSize(sidebar: Bool) -> Double { sidebar ? looseSize : thumbSize }

    /// Stores the new size at the end of a pinch. The photos load their images for the new size.
    /// The measure does not keep its size, so that it does not change the settings of the user.
    func endPinch(keep: Bool) {
        guard ui.pinch.isActive else { return }
        let sidebar = ui.pinch.inSidebar
        withoutAnimation {
            let size = ui.pinch.end(stored: storedSize(sidebar: sidebar))
            if keep { if sidebar { looseSize = size } else { thumbSize = size } }
        }
        ui.updateHover()
    }

    var body: some View {
        let timeline = ui.timeline()
        ScrollViewReader { scroll in
        // The time line of the albums on the left, the loose photos in the side bar on the right.
        // Each has its header at the top of the window.
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TimelineHeader(model: model, ui: ui)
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
                                // A decade that the filter hides has no title on the page. Its old place must not choose the sticky title.
                                .onDisappear { headers.top[decade.decade] = nil }
                            ForEach(decade.years) { row in
                                YearRowView(row: row, store: store, ui: ui, images: images, size: thumbSize, headers: headers)
                            }
                        }
                    }
                    .overlay { NameColumnHandle(column: ui.names) { ui.contentMoved() } }
                    .padding(.horizontal, Self.margin)
                    // The pinch scrolls the page directly, without a state of the view. A state would make the whole page again on each frame.
                    .background {
                        ScrollViewAccess { scroll in ui.pinch.scrollPageTo = { y in scroll()?.scrollAtOnce(y: y) } }
                    }
                    .padding(.bottom, 60)
                    // Only the last part of the page is of interest, so the value does not change on each scroll.
                    .onGeometryChange(for: CGFloat.self) { page in
                        guard let shown = page.bounds(of: .scrollView) else { return 0 }
                        return min(max(page.size.height - shown.maxY, 0), PageFade.height)
                    } action: { end.below = $0 }
                    // The small photos and the rows measure their places in the content. Only the content itself follows the scroll.
                    .coordinateSpace(.named(contentSpace))
                    .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(timelineSpace)).origin } action: { o in
                        ui.frames.origin = o
                        ui.contentMoved()
                    }
                }
                // A click on the page takes the focus from the search field. The click still goes to its target.
                .simultaneousGesture(TapGesture().onEnded { ui.endSearch() })
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(timelineSpace)) } action: { ui.frames.page = $0 }
                .onAppear {
                    TimelineState.current = ui
                    ui.scrollPage = { id, anchor in scroll.scrollTo(id, anchor: anchor) }
                    ui.watchEscape()
                    if PerfProbe.on { PerfProbe.frames = ui.frames; PerfProbe.drift = { [ui] in ui.pinch.drift() } }
                }
                // The title of the decade at the top of the page stays in view.
                .overlay(alignment: .top) { StickyDecade(headers: headers) }
                .overlay(alignment: .bottom) { PageFade(end: end) }
                // Show a new album. Its name is in edit.
                .onChange(of: ui.openAlbum) { _, key in
                    if let key, ui.edit == .name(key) { withAnimation(.snappy(duration: 0.3)) { scroll.scrollTo(key, anchor: .center) } }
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
                    let sidebar = ui.pinch.changesSidebar
                    let stored = storedSize(sidebar: sidebar)
                    ui.pinch.change(to: stored * v.magnification, stored: stored, sidebar: sidebar)
                }
                .onEnded { _ in endPinch(keep: true) }
        )
        .perfPinch { size in
            if let size {
                ui.pinch.change(to: size, stored: storedSize(sidebar: PerfProbe.sidebar), sidebar: PerfProbe.sidebar)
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

/// The part of the page below the window, up to the height of the fade. Only the fade reads it.
@Observable
final class PageEnd {
    var below: CGFloat = 0
}

/// The bottom of the page gets darker. The fade goes away at the end of the page, so that the last albums are clear.
struct PageFade: View {
    nonisolated static let height: CGFloat = 280
    let end: PageEnd

    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.36), location: 0),
            .init(color: .black.opacity(0.32), location: 0.14),
            .init(color: .black.opacity(0.26), location: 0.30),
            .init(color: .black.opacity(0.18), location: 0.47),
            .init(color: .black.opacity(0.1), location: 0.64),
            .init(color: .black.opacity(0.04), location: 0.82),
            .init(color: .black.opacity(0), location: 1),
        ], startPoint: .bottom, endPoint: .top)
        .frame(height: Self.height)
        .opacity(end.below / Self.height)
        .allowsHitTesting(false)
    }
}

/// A copy of the title of the decade at the top of the page. It shows when the title itself is above the top.
/// The title of the next decade slides over it. The copy does not move, so its line does not flash in a fast scroll.
struct StickyDecade: View {
    let headers: DecadePositions

    var body: some View {
        if let d = headers.current {
            // The next title is in the page, below this copy. The copy ends where the next title starts, so the next title seems to cover it.
            let end = headers.nextTop.flatMap { $0 < headers.height ? $0 : nil }
            DecadeHeader(title: decadeTitle(d))
                // The photos go to the right edge of the page, so the background of the title does too.
                .padding(.horizontal, TimelineView.margin)
                .background(Color.page)
                .frame(height: end, alignment: .top)
                .clipped()
                // The copy takes no clicks. The clip hides a part of it, but that part still takes clicks.
                .allowsHitTesting(false)
        }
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
                // The line goes to the right edge of the page, as the photos do, so it continues below the side bar.
                .padding(.trailing, -TimelineView.margin)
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
                        // The line continues below the side bar, as the line of the decade does.
                        .padding(.trailing, -TimelineView.margin)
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
