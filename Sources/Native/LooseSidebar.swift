import AppKit
import SwiftUI

/// The side bar of the loose photos at the right side of the window, as the side bar of the review page.
/// A menu in the header filters the photos by colour, by decade or by topic. The photos show by decade.
/// When the page shows one decade, the side bar shows the loose photos of that decade.
/// A photo from an album that comes on the side bar leaves its album. The button in the header makes the side bar a narrow strip.
///
/// The side bar is a plain part of the window, not an inspector. Thus it can become a narrow strip that stays a drop target,
/// and the time line and the side bar share one coordinate space for the drops, the hover and the flights of the lightbox.
struct LooseSidebar: View {
    @Environment(\.textScale) private var scale
    let store: Store
    @Bindable var ui: TimelineState
    let images: PhotoImages
    /// True when the side bar is open. The app keeps it between the starts. Näytä › Irtokuvat changes it too.
    @AppStorage(LooseSidebar.openKey) private var open = true

    static let openKey = "looseOpen"
    /// The width of the open side bar. The user changes it with a drag of the left edge. The app keeps it between the starts.
    @AppStorage(LooseSidebar.widthKey) private var width: Double = LooseSidebar.defaultWidth
    @State private var dragStart: Double?

    /// The free space at the left and at the right of the photos.
    static let margin: CGFloat = 16
    static let widthKey = "looseWidth"
    static let defaultWidth: Double = 340
    /// The widths that a drag of the edge can give. One photo of the largest size fits at the smallest width.
    static let widths: ClosedRange<Double> = 228...560
    /// The height of a photo in the side bar. A pinch over the side bar changes it. The time line has its own size.
    @AppStorage(LooseSidebar.sizeKey) private var photoSize: Double = LooseSidebar.defaultSize

    static let sizeKey = "looseHeight"
    static let defaultSize: Double = 76
    /// The sizes that a pinch over the side bar can give. Two photos of the largest size fit in a row at a large width.
    static let sizes: ClosedRange<Double> = 40...200

    var body: some View {
        let count = store.sorting.loose.count
        Group {
            if open {
                panel
            } else {
                strip(count)
            }
        }
        .background(Color.primary.opacity(ui.dragging.isHighlighted("loose") ? 0.07 : 0))
        .background(Color.looseBar)
        .overlay(alignment: .leading) { Rectangle().fill(Color.edge).frame(width: 1) }
        // A photo of an album that comes on the side bar becomes a loose photo. A decade strip takes a drop to its place itself.
        .onDrop(of: [.plainText], delegate: PhotoDrop(ui: ui, key: "loose") { group in
            store.removeFromAlbum(group)
        } accepts: { store.sorting.place(of: $0) != loosePlace })
    }

    var panel: some View {
        let sections = ui.looseSections()
        return VStack(alignment: .leading, spacing: headerGap) {
            header
                .padding(.horizontal, Self.margin)
                .frame(height: headerHeight)
                .windowHandle()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sections) { section in
                            if section.blackAndWhite == nil {
                                DecadeHeader(title: section.title, trailing: Self.margin)
                            } else {
                                Text(verbatim: section.title).font(.scaled(15, .semibold, scale)).padding(.top, AlbumRow.top)
                            }
                            PhotoStrip(photos: section.photos, place: loosePlace, section: section, store: store, ui: ui,
                                       images: images, size: photoSize, inset: AlbumRow.band, inSidebar: true)
                        }
                        if sections.isEmpty {
                            Text("Ei irtokuvia").foregroundStyle(.secondary).padding(.top, AlbumRow.top)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, TimelineView.top)
                    .padding(.horizontal, Self.margin)
                    .padding(.bottom, 24)
                    .coordinateSpace(.named(contentSpace))
                    // A pinch over the side bar scrolls the side bar directly, as a pinch over the page scrolls the page.
                    .background {
                        ScrollViewAccess { ui.pinch.sidebar = $0 }
                    }
                }
                .scrollIndicators(.automatic)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, _ in ui.contentMoved() }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(timelineSpace)) } action: { ui.frames.sidebar = $0 }
                .onAppear { ui.scrollSidebar = { id, anchor in scroll.scrollTo(id, anchor: anchor) } }
                .onDisappear { ui.frames.sidebar = .zero }
            }
        }
        .frame(width: Self.widths.clamp(width))
        .overlay(alignment: .leading) { edge }
        .transition(.move(edge: .trailing))
    }

    /// The filter menu and the button that makes the side bar narrow.
    /// The menu is also the title: its first choice tells the name of the side bar and the count of the photos.
    var header: some View {
        HStack(spacing: 12) {
            let decade = ui.choice.decade
            let all = LooseFilter.all(store.sorting, decade: decade)
            let groups = ui.looseFilter.groups(store.sorting, decade: decade)
            let now = groups.flatMap(\.choices).first { $0.id == ui.looseFilter.selection } ?? all
            PillMenu(title: "\(now.title) (\(now.count))") {
                Picker("Näytä irtokuvat", selection: $ui.looseFilter.selection) {
                    Text(verbatim: "\(all.title) (\(all.count))").tag(all.id)
                    ForEach(groups) { group in
                        Section(group.title) {
                            ForEach(group.choices) { c in
                                Text(verbatim: "\(c.title) (\(c.count))").tag(c.id)
                            }
                        }
                    }
                }
            }
            .help("Näytä irtokuvat")
            Spacer(minLength: 0)
            LooseSidebarButton(ui: ui)
        }
    }

    /// The left edge of the open side bar. A drag of the edge changes the width. A double click gives the default width.
    var edge: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .offset(x: -4)
            .pointerStyle(.frameResize(position: .leading))
            // The global space does not move with the edge, so the drag does not shake.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let start = dragStart ?? Self.widths.clamp(width)
                    dragStart = start
                    width = Self.widths.clamp(start - g.translation.width)
                    ui.contentMoved()
                }
                .onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { width = Self.defaultWidth }
            .help("Muuta irtokuvien leveyttä vetämällä")
    }

    /// The narrow strip at the right edge: the button, the name and the count. A click opens the side bar.
    func strip(_ count: Int) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "sidebar.right")
            Text(verbatim: "Irtokuvat \(count)")
                .font(.scaled(13, .semibold, scale))
                .fixedSize()
                .rotationEffect(.degrees(90))
                .frame(width: 20, height: 110)
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.top, 19)
        .frame(width: 34)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { Self.toggle(ui, $open) }
        .help("Näytä irtokuvat (⌃⌘S)")
    }

    static func toggle(_ ui: TimelineState, _ open: Binding<Bool>) {
        ui.endSearch()
        withAnimation(.snappy(duration: 0.3)) { open.wrappedValue.toggle() }
    }
}

/// The button in the header of the side bar that minimizes the side bar of the loose photos.
struct LooseSidebarButton: View {
    let ui: TimelineState
    @AppStorage(LooseSidebar.openKey) private var open = true

    var body: some View {
        Button { LooseSidebar.toggle(ui, $open) } label: {
            Image(systemName: "sidebar.right").imageScale(.large)
        }
        .buttonStyle(.borderless)
        .help(open ? "Pienennä irtokuvat reunaan (⌃⌘S)" : "Näytä irtokuvat (⌃⌘S)")
        .accessibilityLabel(open ? "Pienennä irtokuvat" : "Näytä irtokuvat")
    }
}

extension ClosedRange where Bound == Double {
    func clamp(_ value: Double) -> Double { Swift.min(Swift.max(value, lowerBound), upperBound) }
}
