import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
    /// The part of the strip that goes past the right edge of its row, to the edge of the page.
    /// The photos of a closed album thus go below the side bar, and nothing cuts them before it.
    /// The end of the strip has the same free space, so the last photo stops at the edge of the row.
    var bleed: CGFloat = 0

    var scale: CGFloat { ui.pinch.scale(inSidebar: inSidebar) }
    /// The name of the strip in the drop previews and at the row edges. The loose photo strips of the decades share one place, so their names have the decade.
    var key: String { place == loosePlace ? "loose:\(decade ?? 0)" : place }

    /// The width of the visible part of the strip. Only the layout of an open strip and the drag area read it in their bodies,
    /// so a change of the width does not make the photos of all strips again.
    @State private var visible = StripWidth()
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
            StripLayout(ui: ui, strip: frame, isOpen: isOpen, visible: visible, size: size, inSidebar: inSidebar) { thumbnails }
                .padding(.trailing, bleed)
                // The scroll view takes the mouse from the album row, so the free area beside the photos has its own drag of the album.
                .background(alignment: .leading) {
                    if place != loosePlace {
                        StripFreeArea(visible: visible, bleed: bleed)
                            .albumDrag(place, photos: photos, store: store, ui: ui, images: images)
                    }
                }
                .background { ScrollViewAccess { [frame] scroll in frame.scrollTo = { x in scroll()?.scrollAtOnce(x: x) } } }
        }
        .scrollPosition($position)
        .scrollIndicators(.never)
        .scrollDisabled(isOpen)
        // The strip is as high as its photos.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { visible.width = $0 - bleed }
        .onChange(of: isOpen) { _, open in if open { position.scrollTo(edge: .leading) } }
        .onDisappear { for (p, s) in ui.frames.strips where s === frame { ui.frames.strips[p] = nil } }
        // A strip of the side bar measures its place in the time line, because the side bar is not in the content of the page.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(inSidebar ? timelineSpace : contentSpace)) } action: { r in
            frame.inSidebar = inSidebar
            frame.rect = r
            // During a pinch, the strip of the anchor photo keeps the photo under the pinch point.
            if let a = ui.pinch.anchor, frame.places[a.photo] != nil { ui.pinch.keepAnchor() }
        }
        .onScrollGeometryChange(for: CGRect.self) {
            CGRect(x: $0.contentOffset.x, y: $0.contentSize.width - $0.containerSize.width, width: $0.contentSize.width, height: 0)
        } action: { old, v in
            frame.offset = v.minX
            frame.maxOffset = max(0, v.minY)
            frame.contentWidth = v.width - bleed
            // During a pinch, the photos of the strip stay in place. Only a change of the content moves the scroll.
            if ui.pinch.anchor != nil, v.width != old.width { frame.keepScroll() }
            ui.contentMoved()
        }
        .background { Color.clear.id(pageID) }
        .padding(.vertical, inset)
        .contentShape(Rectangle())
        // A photo that is dragged over a strip moves the other photos aside. This is also true for the loose photos.
        .onDrop(of: [.plainText], delegate: ReorderDrop(strip: self, preview: $preview))
        .onChange(of: ui.follow) { _, f in if let f { bringIntoView(f) } }
        .padding(.trailing, -bleed)
    }

    /// Scrolls the strip and the page so that the small photo is in view.
    func bringIntoView(_ f: TimelineState.Follow) {
        guard photos.contains(f.photo), let p = ui.frames.frame(f.photo) else { return }
        let strip = ui.frames.place(of: frame)
        let animation: Animation? = f.animated ? .smooth(duration: 0.3) : nil
        // A closed strip scrolls sideways and puts the photo in its middle.
        if !isOpen, p.minX < strip.minX || p.maxX > strip.maxX - bleed {
            let x = min(max(0, frame.offset + p.midX - (strip.midX - bleed / 2)), frame.maxOffset)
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
                Thumbnail(photo: photo, images: images, size: size, ui: ui, caption: store.sorting.caption(of: photo))
                    // The dragged photo leaves an empty place where the drop puts it.
                    .opacity(showsSlot && ui.dragging.photo == photo ? 0 : 1)
                    .overlay { if showsSlot && ui.dragging.photo == photo { DropSlot() } }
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
        if let image = images.cached(photo, points: size) { return PhotoPicture.fit(image.size, in: side) }
        return ui.frames.size(photo) ?? CGSize(width: side, height: side)
    }

    /// The order that a drop at the point gives.
    /// The test uses the places of the photos as the strip shows them now, with the free place of the dragged photo.
    /// The arrangement is the arrangement of the layout of the strip: one row in a closed strip, rows in an open strip.
    func order(at point: CGPoint, with photo: String) -> [String] {
        let shownNow = shown
        // The right edge of a closed strip is the end of the album, also when the strip shows its middle part.
        if !isOpen, bleed > 0, point.x > visible.width + bleed - 12 { return shownNow.filter { $0 != photo } + [photo] }
        let arrangement = StripArrangement(sizes: shownNow.map(photoSize), width: isOpen ? visible.width : .infinity)
        // The point is in the visible part of the strip. A closed strip adds its scroll. The band above the photos is no part of the strip.
        let p = CGPoint(x: point.x + (isOpen ? 0 : frame.offset), y: point.y - inset)
        return arrangement.order(shownNow, dropping: photo, at: p, height: size * scale)
    }

    /// Puts the dropped photo into the album or the loose photos, at the place of the preview.
    /// The side bar can hide some loose photos of the decade. They keep their places.
    func drop(_ group: [String], order: [String]) {
        ui.put(group, in: place == loosePlace ? .loose(decade: decade ?? 0) : .album(place), shown: order)
    }
}

/// The width of the visible part of a strip, up to the right edge of its row.
@Observable
final class StripWidth {
    var width: CGFloat = 600
}

/// The free area behind the photos of a strip. It is at least as wide as the visible part.
struct StripFreeArea: View {
    let visible: StripWidth
    let bleed: CGFloat

    var body: some View {
        Color.clear.frame(minWidth: visible.width + bleed).contentShape(Rectangle())
    }
}

/// The layout of the photos of a strip. Only this view reads the scale of a pinch.
/// The photos are the same views at each scale, so a pinch makes only the layout again.
struct StripLayout<Content: View>: View {
    let ui: TimelineState
    let strip: StripFrame
    let isOpen: Bool
    let visible: StripWidth
    let size: Double
    /// True for a strip of the side bar. A pinch over the side bar changes it, a pinch over the page does not.
    var inSidebar = false
    @ViewBuilder let content: Content

    var body: some View {
        let live = ui.pinch.scale(inSidebar: inSidebar)
        // During a pinch, only the strips near the visible part of the page or of the side bar change their size.
        // The other strips change at the end of the pinch. A new layout of all strips on each frame is too slow.
        // The strip of the anchor photo always changes. If it did not, the scroll to the photo would move the strip
        // near the view and away from it in turn, and the page would shake.
        let scale = live == 1 || ui.pinch.holds(strip) || ui.frames.isNearView(strip, scale: live) ? live : 1
        // The strip keeps the same views and the same scroll view in both states and changes only the layout.
        // The same layout type in both states keeps the views of the photos. An equal layout value makes no new layout.
        FlowLayout(oneRow: !isOpen, scale: scale, strip: strip, frames: ui.frames) { content }
            // Each strip is at least as high as a small photo. Thus all closed albums have the same height,
            // also an album with only wide photos.
            .frame(width: isOpen ? visible.width : nil, alignment: .leading)
            .frame(minHeight: size * scale)
    }
}
