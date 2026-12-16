import AppKit
import SwiftUI

/// An AppKit view behind the time line, in the same frame as the time line.
/// The drag steps of AppKit use it: the places of the view are the places of the time line in its coordinate space.
/// After a drop, the drag picture flies to the free place of the photo.
/// The photo shows when the picture arrives. Without this, the photo shows at once at its new place,
/// and the drag picture fades out slowly at the drop point.
final class TimelineAnchor: NSView {
    override var isFlipped: Bool { true }

    /// The view takes no clicks. The clicks go to the time line.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { Self.shown = self }
    }

    /// Adds the step of the app to the drops of SwiftUI. The drag calls this at its start, when the drop views exist.
    func watchDrops() {
        guard !Self.watching else { return }
        var found: AnyClass?
        func walk(_ v: NSView) {
            if found == nil, NSStringFromClass(type(of: v)).contains("PlatformDraggingDestinationView") { found = type(of: v) }
            v.subviews.forEach(walk)
        }
        guard let root = window?.contentView else { return }
        walk(root)
        guard let found else { return }
        Self.watching = true
        Self.watch(found)
    }

    private static var watching = false

    /// AppKit moves the picture of a cancelled drag back to its start and then fades it out. The photo shows only after the fade,
    /// so the photo seems to fade out and in again. For a photo drag, the app turns off this return and flies the picture back itself
    /// (TimelineState.flyBack). SwiftUI starts the session in its own code, so the app adds its step where AppKit sets the start of a session.
    static func takeReturns() {
        guard !takesReturns else { return }
        takesReturns = true
        guard let m = class_getInstanceMethod(NSDraggingSession.self, NSSelectorFromString("setStartLocation:")),
              let k = class_getInstanceMethod(NSDraggingSession.self, #selector(NSDraggingSession.kl_setStartLocation(_:))) else { return }
        method_exchangeImplementations(m, k)
    }

    private static var takesReturns = false

    /// The view behind the time line in the window.
    static weak var shown: TimelineAnchor?

    /// The place of the pointer in the time line. The place can be outside the window, for example at the end of a drag.
    /// The view has the frame of the time line and is flipped, so the places of the view are the places of the time line.
    var pointer: CGPoint? {
        guard let window else { return nil }
        return convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    }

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
                // The drag picture has the size of the photo at the start of the drag. The drop can remove that place.
                let start = photo.flatMap { p in ui?.frames.frame(p) }
                // Hide the photo before the drop. The drop of SwiftUI can draw the page at once,
                // and the page then does not draw again until the drag picture arrives.
                if let ui, let photo, target != nil { ui.land(photo) }
                typealias Drop = @convention(c) (NSView, Selector, NSDraggingInfo) -> Bool
                let done = originalDrop.map { unsafeBitCast($0, to: Drop.self)(view, sel, info) } ?? false
                guard done, ui != nil, photo != nil, let host = TimelineAnchor.shown, host.window === view.window else {
                    if ui?.landing != nil { ui?.landing = nil }
                    return done
                }
                // The app flies the picture itself, so that the photo shows in the same frame as the picture goes away.
                // AppKit removed its picture before the page showed the photo, so the place was empty for a moment.
                if let ui, let photo, let target, let start,
                   let from = ui.picture(at: host.convert(info.draggingLocation, from: nil), size: start.size) {
                    hide(info, at: view.convert(step(from, toward: target), from: host), in: view)
                    ui.flyDrop(photo, from: from, to: target)
                } else if let target {
                    fly(info, to: view.convert(target, from: host), in: view)
                }
                return done
            }
        }
        let imp = imp_implementationWithBlock(new)
        if !class_addMethod(cls, sel, imp, method_getTypeEncoding(m)) { method_setImplementation(m, imp) }
    }

    /// A place on the way from one place to another. AppKit fades out its drag picture in a short time.
    /// The fade moves to this place, so that it goes with the start of the flight of the app.
    /// A fade that stays at the drop point looks like a second picture there.
    static func step(_ from: CGRect, toward to: CGRect) -> CGRect {
        let k = 0.65
        return CGRect(x: from.minX + (to.minX - from.minX) * k, y: from.minY + (to.minY - from.minY) * k,
                      width: from.width + (to.width - from.width) * k, height: from.height + (to.height - from.height) * k)
    }

    /// The drop of SwiftUI before the app added its step.
    private static var originalDrop: IMP?

    /// Removes the drag picture of AppKit. AppKit always fades out the picture of a drop, in about 0.2 s.
    /// The picture gets an image that draws nothing, so the picture fades out while it moves to the place.
    /// The place is in the space of the view. A place on the way of the flight of the app hides the fade in the flight.
    static func hide(_ info: NSDraggingInfo, at place: CGRect, in view: NSView) {
        info.animatesToDestination = true
        let empty = NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true }
        info.enumerateDraggingItems(options: [], for: view, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            item.setDraggingFrame(place, contents: empty)
        }
    }

    /// Moves the drag picture to a place in a view, in the size of the place.
    static func fly(_ info: NSDraggingInfo, to place: CGRect, in view: NSView) {
        info.animatesToDestination = true
        info.enumerateDraggingItems(options: [], for: view, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            item.draggingFrame = place
        }
    }
}

/// Puts the AppKit view of the drag steps behind the time line.
struct TimelineAnchorView: NSViewRepresentable {
    func makeNSView(context: Context) -> TimelineAnchor { TimelineAnchor() }
    func updateNSView(_ view: TimelineAnchor, context: Context) {}
}

extension NSDraggingSession {
    /// Sets the start of the session. A photo drag in the time line gets no return of AppKit.
    /// After the exchange of the methods, this name calls the original method of AppKit.
    @objc func kl_setStartLocation(_ point: NSPoint) {
        kl_setStartLocation(point)
        guard let ui = TimelineState.current, ui.drag.liftedPhoto != nil, !ui.returnsItself else { return }
        animatesToStartingPositionsOnCancelOrFail = false
        ui.returnsItself = true
    }
}
