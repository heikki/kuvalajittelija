import CoreGraphics

/// The zoom and the move of the photo of the lightbox.
/// The photo has a fit frame in the area of the lightbox. The zoom grows the photo around the middle of the fit frame. The pan then moves it.
/// All places are in one coordinate space, the space of the time line.
nonisolated struct ZoomPan: Equatable {
    /// The largest zoom. A pinch can go a little past it and then springs back.
    static let maxZoom: CGFloat = 8

    /// The zoom of the photo over its fit size. One is the fit size.
    private(set) var zoom: CGFloat = 1
    /// The move of the middle of the zoomed photo from the middle of the fit frame, in points.
    private(set) var pan: CGSize = .zero
    /// The zoom and the pan at the start of a pinch, or nil when no pinch runs.
    private(set) var pinchStart: Start?
    /// The pan at the start of a drag, or nil when no drag runs.
    private var dragStart: CGSize?

    struct Start: Equatable {
        let zoom: CGFloat
        let pan: CGSize
    }

    init() {}

    var isZoomed: Bool { zoom > 1 }
    var isAtFit: Bool { zoom == 1 && pan == .zero }

    /// Zooms around the point between the fingers. The point of the photo under the fingers stays under the fingers.
    mutating func pinch(by magnification: CGFloat, at point: CGPoint, fit: CGRect) {
        let s = pinchStart ?? Start(zoom: zoom, pan: pan)
        pinchStart = s
        let z = min(Self.maxZoom * 1.15, max(0.5, s.zoom * magnification))
        let q = CGPoint(x: point.x - fit.midX, y: point.y - fit.midY)
        zoom = z
        pan = CGSize(width: q.x - (q.x - s.pan.width) * z / s.zoom, height: q.y - (q.y - s.pan.height) * z / s.zoom)
    }

    /// Ends a pinch. A zoom under the fit size goes back to the fit size.
    /// A zoom over the largest zoom goes back to the largest zoom around the middle of the area.
    mutating func endPinch(fit: CGRect, area: CGRect) {
        pinchStart = nil
        if zoom <= 1 {
            zoom = 1
            pan = .zero
        } else {
            let z = min(zoom, Self.maxZoom)
            pan = Self.clamp(CGSize(width: pan.width * z / zoom, height: pan.height * z / zoom), zoom: z, fit: fit, area: area)
            zoom = z
        }
    }

    /// Moves the zoomed photo with a drag. A photo at the fit size does not move.
    mutating func drag(by translation: CGSize, fit: CGRect, area: CGRect) {
        guard isZoomed else { return }
        let s = dragStart ?? pan
        dragStart = s
        pan = Self.clamp(CGSize(width: s.width + translation.width, height: s.height + translation.height), zoom: zoom, fit: fit, area: area)
    }

    mutating func endDrag() {
        dragStart = nil
    }

    /// Moves the zoomed photo by a distance, for example with a scroll.
    mutating func move(by d: CGSize, fit: CGRect, area: CGRect) {
        pan = Self.clamp(CGSize(width: pan.width + d.width, height: pan.height + d.height), zoom: zoom, fit: fit, area: area)
    }

    /// Goes back to the fit size and ends a pinch or a drag.
    mutating func reset() {
        self = ZoomPan()
    }

    /// The pan that keeps the zoomed photo in the area. A photo that is larger than the area covers it with no gaps.
    /// A photo that is smaller than the area stays in it.
    static func clamp(_ p: CGSize, zoom z: CGFloat, fit: CGRect, area: CGRect) -> CGSize {
        func limit(_ v: CGFloat, _ mid: CGFloat, _ length: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            // The limits of the middle of the photo.
            let a = lo + length / 2 - mid, b = hi - length / 2 - mid
            return min(max(a, b), max(min(a, b), v))
        }
        return CGSize(width: limit(p.width, fit.midX, fit.width * z, area.minX, area.maxX),
                      height: limit(p.height, fit.midY, fit.height * z, area.minY, area.maxY))
    }
}
