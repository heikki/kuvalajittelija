import CoreGraphics
import Foundation

/// The place of a strip and of its photos. A plain class, so that a scroll does not draw the strip again.
final class StripFrame {
    /// The place of the strip in the content of the page. A strip of the side bar has its place in the time line.
    var rect: CGRect = .zero
    /// The top of the strip in the content of the page or of the side bar.
    var top: CGFloat = 0
    /// True for a strip of the loose photos in the side bar. The side bar scrolls alone, and a pinch does not change its photos.
    var inSidebar = false
    /// The places of the photos in the strip, from its layout.
    var places: [String: CGRect] = [:]
    /// The free place where a drop puts the dragged photo, in the strip. Nil when the strip shows none.
    var slot: CGRect?

    // The strip as its layout makes it. A pinch finds the next layout from these values.

    /// The free band above and below the photos.
    var inset: CGFloat = 0
    /// The photos in the order of the layout, and their sizes without the scale of a pinch. A free place of a drop has no photo.
    var order: [String?] = []
    var sizes: [CGSize] = []
    /// The width of the rows.
    var rowWidth: CGFloat = .infinity
    /// The size of a small photo. The strip is at least as high.
    var side: CGFloat = 0
    /// The scale of the photos in the pinch that goes on. A strip far from the view keeps an older scale.
    var pinchScale: CGFloat = 1

    init() {}

    /// The places of the photos at a scale.
    func arranged(scale: CGFloat) -> StripArrangement { StripArrangement(sizes: sizes, width: rowWidth, scale: scale) }

    /// The height of the strip at a scale, without the free bands.
    func height(scale: CGFloat) -> CGFloat {
        max(side * scale, arranged(scale: scale).size.height)
    }
}

/// The places of the small photos and of the album rows on the time line, and the questions about them.
/// Three spaces meet here: the content of the page, the strip, and the time line,
/// which is the visible window. Only this class changes a place from one space to another.
/// The class is not observable: a change of a place does not draw the view again.
final class PhotoFrames {
    /// The strip of each small photo. The layout of a strip writes it.
    /// The small photos do not measure their own places, because such a measure runs for each photo on each scroll of the page.
    var strips: [String: StripFrame] = [:]
    /// The top left corner of the content of the page in the time line. It changes when the page scrolls.
    var origin: CGPoint = .zero
    /// The visible area of the page, under the top bar.
    var page: CGRect = .zero
    /// The visible area of the side bar of the loose photos. It is empty when the side bar is closed.
    var sidebar: CGRect = .zero
    /// The place of the pointer in the time line, or nil when the pointer is outside the window.
    var pointer: CGPoint?
    /// The small photos that show whole. The other small photos show their middle part a little larger.
    var whole: Set<String> = []

    init() {}

    func toTimeline(_ r: CGRect) -> CGRect { r.offsetBy(dx: origin.x, dy: origin.y) }

    func place(of strip: StripFrame) -> CGRect { strip.inSidebar ? strip.rect : toTimeline(strip.rect) }

    func area(of strip: StripFrame) -> CGRect { strip.inSidebar ? sidebar : page }

    /// The vertical scroll of the page: the content offset at the top of the visible area.
    var scroll: CGFloat { page.minY - origin.y }

    func frame(_ photo: String) -> CGRect? {
        guard let strip = strips[photo], let p = strip.places[photo] else { return nil }
        let s = place(of: strip)
        return p.offsetBy(dx: s.minX, dy: s.minY)
    }

    /// The free place of a drop in the time line, when a strip shows one.
    func slotFrame() -> CGRect? {
        for strip in allStrips {
            if let slot = strip.slot {
                let s = place(of: strip)
                return slot.offsetBy(dx: s.minX, dy: s.minY)
            }
        }
        return nil
    }

    func size(_ photo: String) -> CGSize? { strips[photo]?.places[photo]?.size }

    func zoom(_ photo: String) -> CGFloat { whole.contains(photo) ? 1 : restZoom(photo) }

    /// The zoom of a small photo at rest, from the size of the photo on the page.
    func restZoom(_ photo: String) -> CGFloat { Self.restZoom(size(photo) ?? .zero) }

    /// The zoom of a photo of the given size at rest. A photo with a long side up to 100 points has the zoom 1.25.
    /// The long side of a larger photo grows by 25 points, so the zoom moves the edges by the same distance at each size.
    nonisolated static func restZoom(_ size: CGSize) -> CGFloat { 1 + 25 / max(100, size.width, size.height) }

    var allStrips: [StripFrame] {
        var seen = Set<ObjectIdentifier>()
        return strips.values.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    var visibleStrips: [StripFrame] {
        allStrips.filter { s in
            guard !s.inSidebar else { return false }
            let r = toTimeline(s.rect)
            return r.maxY > page.minY && r.minY < page.maxY
        }.sorted { $0.rect.minY < $1.rect.minY }
    }

    /// The small photo at a point of the time line. A point outside the visible area of the page and of the side bar has none.
    func photo(at p: CGPoint) -> String? {
        guard page.contains(p) || sidebar.contains(p) else { return nil }
        for (photo, strip) in strips {
            guard let place = strip.places[photo], area(of: strip).contains(p) else { continue }
            let s = self.place(of: strip)
            guard s.contains(p) else { continue }
            if place.offsetBy(dx: s.minX, dy: s.minY).contains(p) { return photo }
        }
        return nil
    }

    var photoUnderPointer: String? { pointer.flatMap(photo(at:)) }

    /// The pinch point: the pointer in the visible area, or the middle of the visible area.
    var pinchPoint: CGPoint {
        pointer.flatMap { page.contains($0) ? $0 : nil } ?? CGPoint(x: page.midX, y: page.midY)
    }

    var pointerInSidebar: Bool { pointer.map { sidebar.contains($0) } ?? false }

    /// The pinch point in the side bar: the pointer in the side bar, or the middle of the side bar.
    var sidebarPinchPoint: CGPoint {
        pointer.flatMap { sidebar.contains($0) ? $0 : nil } ?? CGPoint(x: sidebar.midX, y: sidebar.midY)
    }

    /// The small photo of the page or of the side bar nearest to a point of the time line, with its place.
    /// The vertical distance comes first, because a pinch keeps the vertical place of the photo. Thus a point beside a short row
    /// gives the last photo of that row, not a photo of a longer row further up or down.
    /// A pinch changes the photos of one area only, so the search stays in that area.
    func nearest(to p: CGPoint, inSidebar: Bool = false) -> (photo: String, frame: CGRect)? {
        var near: (photo: String, frame: CGRect, d: (CGFloat, CGFloat))?
        for (photo, strip) in strips where strip.inSidebar == inSidebar {
            guard let r = frame(photo), r.width > 0, r.height > 0 else { continue }
            let d = (max(r.minY - p.y, 0, p.y - r.maxY), max(r.minX - p.x, 0, p.x - r.maxX))
            if d < near?.d ?? (.infinity, .infinity) { near = (photo, r, d) }
        }
        return near.map { ($0.photo, $0.frame) }
    }
}

/// The photo that stays under the pinch point during a pinch.
struct PinchAnchor {
    let photo: String
    let point: CGPoint
    /// The vertical place of the point in the photo, from 0 at the top to 1 at the bottom.
    let unit: CGFloat
    /// The vertical distance of the point from the photo, when the point is above it (negative) or below it.
    /// The distance does not grow with the photo. If it did, the photo would go out of view while it grows.
    let outside: CGFloat
    /// True when the photo is in the side bar. Then the side bar scrolls to keep the photo in place, not the page.
    let inSidebar: Bool

    /// The anchor at the photo nearest to the pinch point.
    init?(at point: CGPoint, in frames: PhotoFrames, inSidebar: Bool = false) {
        guard let n = frames.nearest(to: point, inSidebar: inSidebar) else { return nil }
        photo = n.photo
        self.inSidebar = inSidebar
        self.point = point
        let y = min(max(point.y, n.frame.minY), n.frame.maxY)
        unit = (y - n.frame.minY) / n.frame.height
        outside = point.y - y
    }

    /// The vertical distance of the photo from its place under the pinch point.
    func drift(in frames: PhotoFrames) -> CGFloat? {
        guard let r = frames.frame(photo), frames.page.height > 0 else { return nil }
        return r.minY + unit * r.height + outside - point.y
    }
}
