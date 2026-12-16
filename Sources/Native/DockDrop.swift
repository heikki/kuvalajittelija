import AppKit
import SwiftUI

extension View {
    /// Adds the drop target of a box at the bottom of the page.
    /// Over the box, the dragged photo becomes as small as the photos in the box. Away from the box, it gets its size back.
    /// AppKit takes the drop, because only AppKit can change the picture of a drag.
    /// The SwiftUI target below stays as a second way: it takes the drop when AppKit does not give the drag to the AppKit view.
    func dockDrop(ui: TimelineState, images: PhotoImages, key: String, action: @escaping (String) -> Void, accepts: @escaping (String) -> Bool) -> some View {
        self
            .onDrop(of: [.plainText], delegate: PhotoDrop(ui: ui, key: key, action: action, accepts: accepts))
            .overlay(DockDrop(ui: ui, images: images, key: key, action: action, accepts: accepts))
    }
}

/// The AppKit drop target of a box at the bottom of the page.
struct DockDrop: NSViewRepresentable {
    let ui: TimelineState
    let images: PhotoImages
    let key: String
    let action: (String) -> Void
    let accepts: (String) -> Bool

    func makeNSView(context: Context) -> DockDropView {
        let view = DockDropView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: DockDropView, context: Context) {
        view.ui = ui
        view.images = images
        view.key = key
        view.action = action
        view.accepts = accepts
    }
}

/// Takes a dragged photo and changes the size of its picture.
/// The view lets the clicks and the pointer go through to the box below it.
final class DockDropView: NSView {
    var ui: TimelineState?
    var images: PhotoImages?
    var key = ""
    var action: (String) -> Void = { _ in }
    var accepts: (String) -> Bool = { _ in true }

    /// The side of a photo in the box, in points.
    static let side: CGFloat = 48

    /// The picture of the drag before it became small: its place relative to the pointer, its size and its parts.
    private var saved: (offset: CGPoint, size: CGSize, parts: [NSDraggingImageComponent])?
    private var taken = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.string, NSPasteboard.PasteboardType("public.plain-text")])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Only a drag finds the view. A click, a scroll and the pointer go to the box below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        NSApp.currentEvent?.type == .leftMouseDragged ? super.hitTest(point) : nil
    }

    /// The photo of the drag, when this box takes it.
    private var photo: String? {
        guard let p = ui?.drag.photo, accepts(p) else { return nil }
        return p
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let photo else { return [] }
        taken = true
        ui?.enter(key)
        shrink(sender, photo: photo)
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        taken ? .move : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard taken else { return }
        taken = false
        ui?.leave(key)
        if let sender { grow(sender) }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { taken }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard taken, let photo, let ui else { return false }
        taken = false
        saved = nil
        ui.endDrag()
        action(photo)
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        taken = false
        saved = nil
    }

    /// Makes the picture of the drag a small square with the middle of the photo, centred on the pointer.
    private func shrink(_ sender: NSDraggingInfo, photo: String) {
        let p = convert(sender.draggingLocation, from: nil)
        let s = Self.side
        sender.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            let frame = item.draggingFrame
            let parts = item.imageComponents ?? []
            if self.saved == nil {
                self.saved = (CGPoint(x: frame.minX - p.x, y: frame.minY - p.y), frame.size, parts)
            }
            let source: Any? = self.images?.anyCached(photo) ?? parts.first?.contents
            item.setDraggingFrame(NSRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s), contents: Self.square(source, side: s))
        }
    }

    /// Gives the picture of the drag its size and its place relative to the pointer again.
    private func grow(_ sender: NSDraggingInfo) {
        guard let saved else { return }
        self.saved = nil
        let p = convert(sender.draggingLocation, from: nil)
        sender.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            item.draggingFrame = NSRect(origin: CGPoint(x: p.x + saved.offset.x, y: p.y + saved.offset.y), size: saved.size)
            let parts = saved.parts
            item.imageComponentsProvider = { parts }
        }
    }

    /// Draws the middle of an image in a square with round corners and a frame in the colour of the page, as in the box.
    static func square(_ source: Any?, side: CGFloat) -> NSImage {
        let image: NSImage? = switch source {
        case let i as NSImage: i
        case let c as CGImage: NSImage(cgImage: c, size: .zero)
        default: nil
        }
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let shape = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            if let image, image.size.width > 0, image.size.height > 0 {
                let k = side / min(image.size.width, image.size.height)
                let w = image.size.width * k, h = image.size.height * k
                image.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
            } else {
                NSColor.quaternaryLabelColor.setFill()
                r.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            NSColor(Color.page).setStroke()
            shape.lineWidth = 2
            shape.stroke()
            return true
        }
    }
}
