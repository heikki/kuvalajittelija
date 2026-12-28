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
    /// Scrolls the page to a content offset at once. The page sets it.
    @ObservationIgnored var scrollPageTo: (CGFloat) -> Void = { _ in }
    /// Scrolls the side bar by a vertical distance at once. The side bar sets it.
    @ObservationIgnored var scrollSidebarBy: (CGFloat) -> Void = { _ in }

    /// The sizes that a pinch over the page can give.
    static let pageSizes: ClosedRange<Double> = 48...320

    init(frames: PhotoFrames) {
        self.frames = frames
    }

    func scale(inSidebar: Bool) -> CGFloat { inSidebar ? sidebarScale : pageScale }

    /// True when a pinch changes the side bar: the pinch that goes on, else the side bar under the pointer.
    var changesSidebar: Bool { isActive ? inSidebar : frames.pointerInSidebar }

    /// Sets the size of the small photos during a pinch. The first call starts the pinch.
    /// The stored size is the size of the photos of the area before the pinch.
    /// The pinch point is the pointer, or the middle of the area. Each strip keeps the content at its visible left edge in place.
    func change(to size: Double, stored: Double, sidebar: Bool) {
        if !isActive {
            isActive = true
            inSidebar = sidebar
            for strip in frames.allStrips where strip.inSidebar == sidebar { strip.startPinch() }
            anchor = PinchAnchor(at: sidebar ? frames.sidebarPinchPoint : frames.pinchPoint, in: frames, inSidebar: sidebar)
        }
        if inSidebar {
            sidebarScale = LooseSidebar.sizes.clamp(size) / stored
        } else {
            pageScale = Self.pageSizes.clamp(size) / stored
        }
    }

    /// Ends the pinch. Gives the new size of the photos in steps of 4 points. The stored size is the size before the pinch.
    func end(stored: Double) -> Double {
        let size = (stored * scale(inSidebar: inSidebar) / 4).rounded() * 4
        pageScale = 1
        sidebarScale = 1
        isActive = false
        // The rounded size moves the photos a little. The anchor stays for this last layout.
        Task {
            try? await Task.sleep(for: .seconds(0.3))
            if !isActive { anchor = nil }
        }
        return size
    }

    /// True when the strip has the photo that stays under the pinch point.
    func holds(_ strip: StripFrame) -> Bool { anchor.map { frames.strips[$0.photo] === strip } ?? false }

    /// The vertical distance of the anchor photo from its place under the pinch point.
    func drift() -> CGFloat? { anchor?.drift(in: frames) }

    /// Scrolls the page or the side bar so that the anchor photo stays under the pinch point.
    /// The strips call this after their layout, when the photo has its new place.
    func keepAnchor() {
        guard let a = anchor, let dy = drift(), abs(dy) > 0.25 else { return }
        if a.inSidebar { scrollSidebarBy(dy) } else { scrollPageTo(frames.scroll + dy) }
    }
}
