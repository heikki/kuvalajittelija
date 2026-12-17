import AppKit
import SwiftUI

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
        withoutAnimation {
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
                    .background {
                        ScrollViewAccess { scroll in ui.scrollPageTo = { y in scroll()?.scrollAtOnce(y: y) } }
                    }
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
            DecadeHeader(title: decadeTitle(d))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .offset(y: min(0, (headers.nextTop ?? .infinity) - height))
                .clipped()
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
