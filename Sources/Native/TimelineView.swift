import AppKit
import SwiftUI

/// The native view of the sorting: the decades at the left, the albums in the middle, the loose photos at the right.
struct TimelineView: View {
    let model: AppModel
    let store: Store
    let images: PhotoImages
    @AppStorage(TimelineView.sizeKey) private var thumbSize: Double = 128
    @AppStorage(LooseSidebar.sizeKey) private var looseSize: Double = LooseSidebar.defaultSize
    @AppStorage("textScale") private var textScale: Double = 1
    /// The height of a small photo of the page.
    static let sizeKey = "photoHeight"
    /// The free space at the left, at the right and at the top of the page.
    static let leading: CGFloat = 28, margin: CGFloat = 24, top: CGFloat = 5
    @State private var ui: TimelineState
    @State private var headers = DecadePositions()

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
            let size = ui.pinch.end(stored: storedSize(sidebar: sidebar), keep: keep)
            if keep { if sidebar { looseSize = size } else { thumbSize = size } }
        }
        ui.updateHover()
    }

    var body: some View {
        let timeline = ui.timeline(), titles = ui.choice.showsTitles
        ScrollViewReader { scroll in
        // The decades on the left, the albums in the middle, the loose photos on the right.
        // Each has its header at the top of the window.
        HStack(spacing: 0) {
            DecadeRail(model: model, store: store, ui: ui)
            VStack(spacing: headerGap) {
                TimelineHeader(model: model, ui: ui)
                // A plain VStack, not a lazy one: the page knows its full height at once, so the scroll bar keeps its size.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(timeline) { decade in
                            if titles {
                                DecadeHeader(title: decade.title, trailing: Self.margin)
                                    // Only a title near the top of the page is of interest. Other places are limited,
                                    // so that most titles do not change their value while the page scrolls.
                                    .onGeometryChange(for: CGFloat.self) { min(max($0.frame(in: .scrollView).minY, -1), 400) } action: { y in
                                        headers.top[decade.decade] = y
                                    }
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                                        if headers.height != h { headers.height = h }
                                    }
                                    // A title that goes away must not choose the sticky title with its old place.
                                    .onDisappear { headers.top[decade.decade] = nil }
                            }
                            ForEach(decade.years.flatMap(\.albums)) { album in
                                AlbumRow(album: album, store: store, ui: ui, images: images, size: thumbSize)
                                    .id(album.key)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Self.top)
                    .padding(.leading, Self.leading)
                    .padding(.trailing, Self.margin)
                    // The pinch scrolls the page directly, without a state of the view. A state would make the whole page again on each frame.
                    .background {
                        ScrollViewAccess { ui.pinch.page = $0 }
                    }
                    .padding(.bottom, 60)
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
                .overlay(alignment: .top) { if titles { StickyDecade(headers: headers) } }
                .overlay { if timeline.allSatisfy(\.years.isEmpty) { EmptyPage(store: store, ui: ui) } }
                // Another decade starts at its top. A new album or a joined album then comes into view.
                .onChange(of: ui.choice.decade) { ui.pinch.page()?.scrollAtOnce(y: 0) }
                .onChange(of: ui.revealed) { _, r in
                    if let r { withAnimation(.snappy(duration: 0.3)) { scroll.scrollTo(r.album, anchor: .center) } }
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
    /// The height of a decade title.
    var height: CGFloat = 60

    /// The last decade whose title is above the top of the page.
    var current: Int? { top.filter { $0.value < 0 }.max { $0.key < $1.key }?.key }

    /// The place of the first title below the top of the page.
    var nextTop: CGFloat? { top.values.filter { $0 >= 0 }.min() }
}

/// The text of a page with no albums. It tells why, and its button shows more.
struct EmptyPage: View {
    let store: Store
    let ui: TimelineState

    var body: some View {
        let filter = ui.filter, elsewhere = ui.matches().reduce(0) { $0 + $1.years.reduce(0) { $0 + $1.albums.count } }
        let topic = AlbumFilter.topics.first { $0.pattern == filter.topic }?.title ?? ""
        // An empty project has nothing to look for.
        if filter.isOn || ui.choice.decade != nil {
            VStack(spacing: 8) {
                Text(filter.query.isEmpty ? "Ei albumeja" : "Ei osumia haulla ”\(filter.text)”").font(.title3.bold())
                Group {
                    if !filter.isOn {
                        Text("Tällä vuosikymmenellä on vain irtokuvia.")
                    } else if ui.choice.decade != nil, elsewhere > 0 {
                        Text(verbatim: "Muilta vuosikymmeniltä löytyy \(elsewhere).")
                    } else if !filter.topic.isEmpty, !filter.query.isEmpty {
                        Text(verbatim: "Haku koskee nyt vain aihetta \(topic).")
                    } else {
                        Text("Haku etsii albumin nimestä ja vuodesta.")
                    }
                }
                .foregroundStyle(.secondary)
                Group {
                    if !filter.isOn || (ui.choice.decade != nil && elsewhere > 0) {
                        Button("Näytä kaikki vuodet") { ui.choose(nil) }
                    } else if !filter.topic.isEmpty, !filter.query.isEmpty {
                        Button("Hae kaikista aiheista") { ui.filter.topic = "" }
                    } else {
                        Button("Tyhjennä haku") { ui.filter = AlbumFilter() }
                    }
                }
                .controlSize(.large)
                .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .padding(24)
        }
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
            DecadeHeader(title: decadeTitle(d), trailing: TimelineView.margin)
                // The photos go to the right edge of the page, so the background of the title does too.
                .padding(.leading, TimelineView.leading)
                .padding(.trailing, TimelineView.margin)
                .background(Color.page)
                .frame(height: end, alignment: .top)
                .clipped()
                // The copy takes no clicks. The clip hides a part of it, but that part still takes clicks.
                .allowsHitTesting(false)
        }
    }
}

/// The title of a decade and a thin line below it. The page and the side bar of the loose photos use the same title.
struct DecadeHeader: View {
    @Environment(\.textScale) private var scale
    let title: String
    /// The free space right of the title. The line goes over it to the edge.
    let trailing: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.scaled(19, .bold, scale))
            Rectangle().fill(Color.rule).frame(height: 1).padding(.trailing, -trailing)
        }
        .padding(.top, AlbumRow.top)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
