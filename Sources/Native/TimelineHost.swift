import AppKit
import SwiftUI

/// The view of the native time line in the window.
/// After a drop, the drag picture flies to the free place of the photo.
/// The photo shows when the picture arrives. Without this, the photo shows at once at its new place,
/// and the drag picture fades out slowly at the drop point.
final class TimelineHost: NSHostingView<TimelineView> {
    required init(rootView: TimelineView) {
        super.init(rootView: rootView)
    }

    /// Adds the step of the app to the drops of SwiftUI. The drag calls this at its start, when the drop views exist.
    func watchDrops() {
        guard !Self.watching else { return }
        var found: AnyClass?
        func walk(_ v: NSView) {
            if found == nil, NSStringFromClass(type(of: v)).contains("PlatformDraggingDestinationView") { found = type(of: v) }
            v.subviews.forEach(walk)
        }
        walk(self)
        guard let found else { return }
        Self.watching = true
        Self.watch(found)
    }

    private static var watching = false

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// SwiftUI takes each drop of onDrop in its own small AppKit view. The class is private, so the app adds its step to the drop of that class.
    /// The step hides the photo, calls the drop of SwiftUI and sends the drag picture to the place of the photo.
    /// Without the class, drops work as before, without the flight.
    private static func watch(_ cls: AnyClass) {
        let sel = #selector(NSDraggingDestination.performDragOperation(_:))
        guard let m = class_getInstanceMethod(cls, sel) else { return }
        originalDrop = method_getImplementation(m)
        // AppKit calls a drop on the main thread.
        let new: @MainActor @convention(block) (NSView, NSDraggingInfo) -> Bool = { view, info in
            do {
                // Read the free place before the drop. The drop removes it.
                let ui = TimelineState.current
                let photo = ui?.drag.photo
                let target = ui?.frames.slotFrame()
                // Hide the photo before the drop. The drop of SwiftUI can draw the page at once,
                // and the page then does not draw again until the drag picture arrives.
                if let ui, let photo, target != nil { ui.land(photo) }
                typealias Drop = @convention(c) (NSView, Selector, NSDraggingInfo) -> Bool
                let done = originalDrop.map { unsafeBitCast($0, to: Drop.self)(view, sel, info) } ?? false
                guard done, ui != nil, photo != nil, let host = view.timelineHost else {
                    if ui?.landing != nil { ui?.landing = nil }
                    return done
                }
                if let target { fly(info, to: view.convert(target, from: host), in: view) }
                return done
            }
        }
        let imp = imp_implementationWithBlock(new)
        if !class_addMethod(cls, sel, imp, method_getTypeEncoding(m)) { method_setImplementation(m, imp) }
    }

    /// The drop of SwiftUI before the app added its step.
    private static var originalDrop: IMP?

    /// Moves the drag picture to a place in a view, in the size of the place.
    static func fly(_ info: NSDraggingInfo, to place: CGRect, in view: NSView) {
        info.animatesToDestination = true
        info.enumerateDraggingItems(options: [], for: view, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            item.draggingFrame = place
        }
    }
}

extension NSView {
    /// The view of the time line that holds this view.
    var timelineHost: TimelineHost? {
        var v: NSView? = self
        while let x = v { if let h = x as? TimelineHost { return h }; v = x.superview }
        return nil
    }
}
