import AppKit
import SwiftUI

/// The side bar of the loose photos at the right side of the window, as the side bar of the review page.
/// A menu in the header filters the photos by colour, by decade or by topic. The photos show by decade.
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

    static let widthKey = "looseWidth"
    static let defaultWidth: Double = 320
    /// The widths that a drag of the edge can give. One photo of the largest size fits at the smallest width.
    static let widths: ClosedRange<Double> = 228...560
    /// The side of a photo in the side bar. A pinch over the side bar changes it. The time line has its own size.
    @AppStorage(LooseSidebar.sizeKey) private var photoSize: Double = LooseSidebar.defaultSize

    static let sizeKey = "looseThumbSize"
    static let defaultSize: Double = 64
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
        .background(Color.primary.opacity(ui.dragging.isHighlighted("loose") ? 0.1 : 0.03))
        .overlay(alignment: .leading) { Divider() }
        // A photo of an album that comes on the side bar becomes a loose photo. A decade strip takes a drop to its place itself.
        .onDrop(of: [.plainText], delegate: PhotoDrop(ui: ui, key: "loose") { group in
            store.removeFromAlbum(group)
        } accepts: { store.sorting.place(of: $0) != loosePlace })
    }

    var panel: some View {
        let sections = ui.looseSections()
        return VStack(alignment: .leading, spacing: 8) {
            header
                .frame(height: headerHeight)
                .windowHandle()
                // The line continues the line below the header of the time line.
                .overlay(alignment: .bottom) { Divider().padding(.horizontal, -14).offset(y: 1) }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(sections) { section in
                            Text(verbatim: "\(section.title) (\(section.photos.count))")
                                .font(.scaled(15, .semibold, scale))
                                .padding(.top, 8)
                            PhotoStrip(photos: section.photos, place: loosePlace, decade: section.decade, store: store, ui: ui,
                                       images: images, size: photoSize, isOpen: true, inset: 4, inSidebar: true)
                        }
                        if sections.isEmpty {
                            Text("Ei irtokuvia").foregroundStyle(.secondary).padding(.top, 8)
                        }
                    }
                    .padding(.bottom, 24)
                    // A pinch over the side bar scrolls the side bar directly, as a pinch over the page scrolls the page.
                    .background {
                        ScrollViewAccess { scroll in
                            ui.pinch.scrollSidebarBy = { dy in
                                if let s = scroll() { s.scrollAtOnce(y: s.contentView.bounds.minY + dy) }
                            }
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, _ in ui.contentMoved() }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(timelineSpace)) } action: { ui.frames.sidebar = $0 }
                .onAppear { ui.scrollSidebar = { id, anchor in scroll.scrollTo(id, anchor: anchor) } }
                .onDisappear { ui.frames.sidebar = .zero }
            }
        }
        .padding(.horizontal, 14)
        .frame(width: Self.widths.clamp(width))
        // Only the open side bar has a shadow. The narrow strip has none.
        .overlay(alignment: .leading) { SidebarShadow() }
        .overlay(alignment: .leading) { edge }
        .transition(.move(edge: .trailing))
    }

    /// The filter menu and the button that makes the side bar narrow.
    /// The menu is also the title: its first choice tells the name of the side bar and the count of the photos.
    var header: some View {
        HStack(spacing: 12) {
            Picker("Näytä irtokuvat", selection: $ui.looseFilter.selection) {
                let all = LooseFilter.all(store.sorting)
                Text(verbatim: "\(all.title) (\(all.count))").tag(all.id)
                ForEach(ui.looseFilter.groups(store.sorting)) { group in
                    Section(group.title) {
                        ForEach(group.choices) { c in
                            Text(verbatim: "\(c.title) (\(c.count))").tag(c.id)
                        }
                    }
                }
            }
            .labelsHidden()
            .controlSize(.large)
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

/// The shadow of the side bar on the albums, not on the header. It is a gradient at the left of the side bar, not a shadow of the view:
/// a shadow of the view makes the side bar draw again as a picture while its photos scroll.
struct SidebarShadow: View {
    static let width: CGFloat = 28

    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.18), location: 0),
            .init(color: .black.opacity(0.1), location: 0.25),
            .init(color: .black.opacity(0.045), location: 0.55),
            .init(color: .black.opacity(0.012), location: 0.8),
            .init(color: .black.opacity(0), location: 1),
        ], startPoint: .trailing, endPoint: .leading)
        .frame(width: Self.width)
        // The shadow starts below the header of the time line and its line.
        .padding(.top, headerHeight + 1)
        .offset(x: -Self.width)
        .allowsHitTesting(false)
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
