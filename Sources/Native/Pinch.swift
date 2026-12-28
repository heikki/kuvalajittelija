import AppKit
import SwiftUI

/// The pinch of the small photos on the trackpad. A pinch changes the size of the photos of the page,
/// or only the photos of the side bar when it starts over the side bar. The photo nearest to the pinch point stays under it.
/// Only the layouts of the strips read the scale. Thus a pinch makes the layout again, but not the views of the photos.
@Observable
final class Pinch {
    /// The size of the small photos of the page during a pinch, as a multiple of the stored size. It is 1 when no pinch goes on.
    private(set) var pageScale: CGFloat = 1
    /// The size of the small photos of the side bar during a pinch, as a multiple of the stored size of the side bar.
    private(set) var sidebarScale: CGFloat = 1
    @ObservationIgnored private(set) var isActive = false
    /// True when the pinch started over the side bar. Then the pinch changes only the photos of the side bar.
    @ObservationIgnored private(set) var inSidebar = false
    /// The photo that stays under the pinch point. It stays a moment after the end, for the layout with the rounded size.
    @ObservationIgnored private(set) var anchor: PinchAnchor?
    @ObservationIgnored private let frames: PhotoFrames
    /// The next layout of the area of the pinch.
    @ObservationIgnored private var plan: PinchPlan?
    /// The count of the ended pinches. Each strip reads it, so that it gets the size of the end also when the scale did not change.
    private var ended = 0
    /// The size at the end of the last pinch and its area. It stays a short time, until the views have the size.
    @ObservationIgnored private var last: (size: Double, inSidebar: Bool)?
    /// The scroll view of the page. The page sets it.
    @ObservationIgnored var page: () -> NSScrollView? = { nil }
    /// The scroll view of the side bar. The side bar sets it.
    @ObservationIgnored var sidebar: () -> NSScrollView? = { nil }

    /// The sizes that a pinch over the page can give.
    static let pageSizes: ClosedRange<Double> = 48...320

    init(frames: PhotoFrames) {
        self.frames = frames
    }

    func scale(inSidebar: Bool) -> CGFloat { inSidebar ? sidebarScale : pageScale }

    /// The scale of the photos of a strip. The strips far from the view keep an older scale during a pinch,
    /// because a new layout of all strips on each frame is too slow.
    /// The size is the size of the small photos in the view of the strip.
    func scale(of strip: StripFrame, inSidebar: Bool, size: Double) -> CGFloat {
        // Read the values that change, so that each step makes the layout of the strip again.
        _ = (scale(inSidebar: inSidebar), ended)
        if isActive { return strip.pinchScale }
        // The stored size comes to the views one layout after the end of the pinch.
        // Until then, the old size gets a scale. Without it, the photos go back to their old size for one layout, and the page jumps.
        if let last, last.inSidebar == inSidebar { return last.size / size }
        return 1
    }

    /// True when a pinch changes the side bar: the pinch that goes on, else the side bar under the pointer.
    var changesSidebar: Bool { isActive ? inSidebar : frames.pointerInSidebar }

    /// Sets the size of the small photos during a pinch. The first call starts the pinch.
    /// The stored size is the size of the photos of the area before the pinch.
    /// The pinch point is the pointer, or the middle of the area. Each strip keeps the content at its visible left edge in place.
    func change(to size: Double, stored: Double, sidebar: Bool) {
        if !isActive {
            isActive = true
            last = nil
            inSidebar = sidebar
            for strip in frames.allStrips { strip.startPinch() }
            anchor = PinchAnchor(at: sidebar ? frames.sidebarPinchPoint : frames.pinchPoint, in: frames, inSidebar: sidebar)
            plan = anchor.flatMap { a in
                scroller.flatMap { PinchPlan(anchor: a, in: frames, scroll: $0.contentView.bounds.minY, content: $0.documentView?.frame.height ?? 0) }
            }
        }
        let scale = (inSidebar ? LooseSidebar.sizes : Self.pageSizes).clamp(size) / stored
        guard scale != self.scale(inSidebar: inSidebar) else { return }
        // The scroll and the new size go to SwiftUI together, so it makes one layout.
        let step = plan?.step(to: scale)
        if inSidebar { sidebarScale = scale } else { pageScale = scale }
        if let step { scroller?.scrollAtOnce(y: step.scroll, content: step.content) }
        plan?.scrolled(at: scale) { $0.scrollAhead() }
    }

    /// The scroll view of the area of the pinch.
    private var scroller: NSScrollView? { inSidebar ? sidebar() : page() }

    /// Ends the pinch. Gives the new size of the photos in steps of 4 points. The stored size is the size before the pinch.
    /// Without keep, the photos go back to the stored size.
    func end(stored: Double, keep: Bool) -> Double {
        let size = keep ? (stored * scale(inSidebar: inSidebar) / 4).rounded() * 4 : stored
        // Scroll to the place of the last layout, where all strips have the rounded size.
        if let step = plan?.step(to: size / stored, all: true) { scroller?.scrollAtOnce(y: step.scroll, content: step.content) }
        pageScale = 1
        sidebarScale = 1
        isActive = false
        last = (size, inSidebar)
        ended += 1
        plan = nil
        // The rounded size moves the photos a little. The anchor stays for this last layout.
        Task {
            try? await Task.sleep(for: .seconds(0.3))
            if !isActive { anchor = nil; last = nil }
        }
        return size
    }

    /// The vertical distance of the anchor photo from its place under the pinch point.
    func drift() -> CGFloat? { anchor?.drift(in: frames) }

    /// Scrolls the page or the side bar so that the anchor photo stays under the pinch point.
    /// The strip of the photo calls this after the last layout, which has the rounded size.
    func keepAnchor() {
        guard let a = anchor else { return }
        let view = a.inSidebar ? sidebar() : page()
        // The reported places can have the scroll from before the end of the pinch, so use the scroll of now.
        if let y = view?.contentView.bounds.minY {
            if a.inSidebar, let strip = frames.strips[a.photo] {
                strip.rect.origin.y = frames.sidebar.minY + strip.top - y
            } else {
                frames.origin.y = frames.page.minY - y
            }
        }
        guard let dy = drift(), abs(dy) > 0.25 else { return }
        view?.scrollAtOnce(y: (view?.contentView.bounds.minY ?? 0) + dy)
    }
}
