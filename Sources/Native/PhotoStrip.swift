import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The photos of an album or of a loose photo block.
struct PhotoStrip: View {
    let photos: [String]
    /// The album key of the photos, or "none" for loose photos.
    let place: String
    /// The section of a loose photo strip.
    var section: LooseFilter.Section? = nil
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double
    /// The free band above and below the photos. It is a part of the drop target of the strip.
    var inset: CGFloat = 12
    /// True for a decade of the loose photos in the side bar. A pinch over the side bar changes its photos, a pinch over the page does not.
    var inSidebar = false

    var scale: CGFloat { ui.pinch.scale(inSidebar: inSidebar) }
    /// The name of the strip in the drop previews and at the row edges. The loose photo strips share one place, so their names have the section.
    var key: String { place == loosePlace ? "loose:" + (section?.id ?? "") : place }

    @State private var frame = StripFrame()
    /// The order of the photos while a photo is dragged over the strip, with the dragged photo at the place of the drop.
    @State private var preview: [String]?

    /// The scroll id of the strip on the page.
    var pageID: String { "strip:\(place):\(photos.first ?? "")" }

    var body: some View {
        StripLayout(ui: ui, strip: frame, size: size, inSidebar: inSidebar) { thumbnails }
        // The strip fills its row, so a drop beside the photos goes to the end of the album.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onDisappear { for (p, s) in ui.frames.strips where s === frame { ui.frames.strips[p] = nil } }
        // A strip of the side bar measures its place in the time line, because the side bar is not in the content of the page.
        // Its place in the content of the side bar does not change with the scroll. The end of a pinch needs it.
        .onGeometryChange(for: [CGRect].self) { g in
            let content = g.frame(in: .named(contentSpace))
            return inSidebar ? [g.frame(in: .named(timelineSpace)), content] : [content]
        } action: { r in
            frame.inSidebar = inSidebar
            frame.rect = r[0]
            frame.top = r[r.count - 1].minY
            frame.inset = inset
            // After a pinch, the strip of the anchor photo keeps the photo under the pinch point.
            // During the pinch the page is already scrolled, but its new place comes only after the places of the strips.
            if let a = ui.pinch.anchor, !ui.pinch.isActive, frame.places[a.photo] != nil { ui.pinch.keepAnchor() }
        }
        .background { Color.clear.id(pageID) }
        .padding(.vertical, inset)
        .contentShape(Rectangle())
        // A photo that is dragged over a strip moves the other photos aside. This is also true for the loose photos.
        .onDrop(of: [.plainText], delegate: ReorderDrop(strip: self, preview: $preview))
        .onChange(of: ui.follow) { _, f in if let f { bringIntoView(f) } }
    }

    /// Scrolls the page or the side bar so that the small photo is in view.
    func bringIntoView(_ f: TimelineState.Follow) {
        guard photos.contains(f.photo), let p = ui.frames.frame(f.photo) else { return }
        let strip = ui.frames.place(of: frame)
        let animation: Animation? = f.animated ? .smooth(duration: 0.3) : nil
        // The page or the side bar scrolls and puts the photo in the middle of the free area.
        // The sticky decade title covers the top of the page.
        let page = ui.frames.area(of: frame), top = page.minY + (inSidebar || !ui.choice.showsTitles ? 0 : 60)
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
                Thumbnail(photo: photo, images: images, size: size, ui: ui, caption: store.sorting.caption(of: photo),
                          isSlot: showsSlot && ui.dragging.photo == photo)
                    .layoutValue(key: SlotKey.self, value: showsSlot && ui.dragging.photo == photo)
                    .id(Thumbnail.id(photo))
                    .contextMenu { PhotoMenu(photo: photo, store: store, ui: ui) }
                    // The layout of the strip keeps the place of the photo.
                    .layoutValue(key: PhotoKey.self, value: photo)
            } else {
                // A photo from another place keeps a free place of its size.
                PhotoPicture(photo: photo, images: images, size: size).opacity(0)
                    .overlay { DropSlot() }
                    .layoutValue(key: SlotKey.self, value: true)
            }
        }
    }

    /// The order when the pointer is on the edge of the album row: the dragged photo first or last.
    var edgeOrder: [String]? {
        guard let e = ui.dragging.edge, e.album == key, let d = ui.dragging.photo else { return nil }
        let others = photos.filter { $0 != d }
        return e.atStart ? [d] + others : others + [d]
    }

    var shown: [String] { preview ?? edgeOrder ?? photos }

    var showsSlot: Bool { preview != nil || edgeOrder != nil }

    /// The size of a small photo in this strip.
    /// A photo of this strip has its measured size. A photo from another strip gets the size of its free place here.
    /// The free place has the shape of the cached image. A photo without a cached image gets a square.
    func photoSize(_ photo: String) -> CGSize {
        if photos.contains(photo), let s = ui.frames.size(photo) { return s }
        let side = size * scale
        if let image = images.cached(photo, points: PhotoPicture.points(size)) { return PhotoPicture.fit(image.size, in: side) }
        return ui.frames.size(photo) ?? CGSize(width: side, height: side)
    }

    /// The order that a drop at the point gives.
    /// The test uses the places of the photos as the strip shows them now, with the free place of the dragged photo.
    func order(at point: CGPoint, with photo: String) -> [String] {
        let shownNow = shown
        let arrangement = StripArrangement(sizes: shownNow.map(photoSize), width: frame.rowWidth)
        // The band above the photos is no part of the arrangement.
        let p = CGPoint(x: point.x, y: point.y - inset)
        return arrangement.order(shownNow, dropping: photo, at: p, height: size * scale)
    }

    /// True when the strip takes a dragged photo. The colour photos and the black and white photos of a decade have their own strips.
    func takes(_ photo: String) -> Bool {
        section?.blackAndWhite.map { $0 == LooseFilter.isBlackAndWhite(photo, store.sorting) } ?? true
    }

    /// Puts the dropped photo into the album or the loose photos, at the place of the preview.
    /// The side bar can hide some loose photos of the decade. They keep their places.
    func drop(_ group: [String], order: [String]) {
        ui.put(group, in: place == loosePlace ? .loose(decade: section?.decade ?? 0) : .album(place), shown: order)
    }
}

/// The layout of the photos of a strip. Only this view reads the scale of a pinch.
/// The photos are the same views at each scale, so a pinch makes only the layout again.
struct StripLayout<Content: View>: View {
    let ui: TimelineState
    let strip: StripFrame
    let size: Double
    /// True for a strip of the side bar. A pinch over the side bar changes it, a pinch over the page does not.
    var inSidebar = false
    @ViewBuilder let content: Content

    var body: some View {
        let scale = ui.pinch.scale(of: strip, inSidebar: inSidebar, size: size)
        FlowLayout(scale: scale, side: size, strip: strip, frames: ui.frames) { content }
    }
}
