import AppKit
import Combine
import SwiftUI

/// The picture of a small photo: the photo in its own shape with the given height, with round corners.
/// At rest the picture shows the middle part of the photo a little larger. With whole, it shows the whole photo.
/// The small photo, its drag picture and the free place of a drop use it.
struct PhotoPicture: View {
    let photo: String
    let images: PhotoImages
    let size: Double
    var whole = false
    @State private var image: NSImage?
    /// The pixel size of the image that the picture shows now.
    @State private var loaded: CGFloat = 0

    init(photo: String, images: PhotoImages, size: Double, whole: Bool = false) {
        self.photo = photo
        self.images = images
        self.size = size
        self.whole = whole
        // A photo in the cache shows at once, without an empty frame.
        let cached = images.cached(photo, points: Self.points(size))
        _image = State(initialValue: cached)
        _loaded = State(initialValue: cached == nil ? 0 : PhotoImages.pixels(for: Self.points(size)))
    }

    var body: some View {
        let fit = image.map { Self.fit($0.size, in: size) } ?? CGSize(width: size, height: size)
        PhotoImage(image: image)
            .modifier(RestZoom(whole: whole))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        // The ideal size has the stored height. The layout of the strip can give another size
        // with the same shape. A pinch does this, so that the view of the photo does not change.
        .frame(minWidth: 0, idealWidth: fit.width, maxWidth: .infinity, minHeight: 0, idealHeight: fit.height, maxHeight: .infinity)
        // The photo loads again when the access to the Photos library changes, for example at the first start.
        // A larger size loads a sharper image. The old image shows until the new one comes. During a pinch, nothing loads.
        .task(id: "\(images.generation)/\(photo)/\(Int(PhotoImages.pixels(for: Self.points(size))))") {
            let need = PhotoImages.pixels(for: Self.points(size))
            guard image == nil || loaded < need else { return }
            if let i = await images.image(photo, points: Self.points(size)) { image = i; loaded = need }
        }
    }

    /// The long side of a common photo of a height. The request of an image needs the long side.
    static func points(_ height: Double) -> Double { height * 1.5 }

    /// The size of a photo of a height. The photo keeps its shape, so the photos of a row have the same height.
    /// A very wide photo is lower.
    static func fit(_ s: CGSize, in height: Double) -> CGSize {
        guard s.width > 0, s.height > 0 else { return CGSize(width: height, height: height) }
        let k = min(height / s.height, height * 2.5 / s.width)
        return CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
    }
}

/// The image of a photo in the size of its frame, or a grey place while the image loads.
/// A zoom over 1 shows the middle of the photo larger. The views clip it to their frame.
struct PhotoImage: View {
    let image: NSImage?
    var zoom: CGFloat = 1

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).scaleEffect(zoom)
        } else {
            Rectangle().fill(.quaternary)
        }
    }
}

/// The zoom of a small photo: its middle part a little larger at rest, or the whole photo.
/// The effect gets the size of the photo from the layout. Thus the zoom follows a pinch without a new body.
nonisolated struct RestZoom: GeometryEffect {
    /// 1 at rest and 0 when the photo shows whole. The animation of the zoom changes it.
    var animatableData: CGFloat

    init(whole: Bool) {
        animatableData = whole ? 0 : 1
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let k = 1 + (PhotoFrames.restZoom(size) - 1) * animatableData
        // The middle of the photo stays in place.
        return ProjectionTransform(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: size.width * (1 - k) / 2, ty: size.height * (1 - k) / 2))
    }
}

/// The mark of a photo with a caption: a diagonal stripe across the top right corner.
nonisolated struct CaptionStripe: Shape {
    func path(in r: CGRect) -> Path {
        // The stripe grows with the photo, but it stays easy to see on a small photo and small on a large photo.
        let outer = min(max(min(r.width, r.height) * 0.24, 14), 30), inner = outer * 0.55
        return Path { p in
            p.move(to: CGPoint(x: r.maxX - outer, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - inner, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + inner))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + outer))
            p.closeSubpath()
        }
    }
}

/// The tooltip of a photo with a caption. A photo without a caption has no tooltip view, because that view makes each layout slower.
struct CaptionHelp: ViewModifier {
    let caption: String?

    func body(content: Content) -> some View {
        if let caption { content.help(caption) } else { content }
    }
}

/// One small photo of the page or of the side bar. The photo can be clicked, selected and dragged.
/// The pointer on the photo shows the whole photo. The album strips read the dragged photo from the state of the time line.
struct Thumbnail: View {
    let photo: String
    let images: PhotoImages
    let size: Double
    let ui: TimelineState
    /// The caption of the photo, or nil. A stripe in the corner marks it, and the tooltip of the photo shows the text.
    let caption: String?
    /// True when a drop puts the dragged photo here. Then the photo shows only its free place.
    let isSlot: Bool
    /// True when the photo shows whole. At rest, the photo shows its middle part a little larger.
    @State private var whole = false
    @State private var hovering = false
    @State private var selected: Bool

    /// The scroll id of a small photo. An album key is also a photo name, so the photo id has a prefix.
    static func id(_ photo: String) -> String { "photo:" + photo }

    init(photo: String, images: PhotoImages, size: Double, ui: TimelineState, caption: String?, isSlot: Bool) {
        self.photo = photo
        self.images = images
        self.size = size
        self.ui = ui
        self.caption = caption
        self.isSlot = isSlot
        _selected = State(initialValue: ui.selection.contains(photo))
    }

    var body: some View {
        PhotoPicture(photo: photo, images: images, size: size, whole: whole)
            // An album has many small photos, and each view in them makes a pinch slower. So one overlay has all marks.
            .opacity(hidden ? 0 : 1)
            .overlay {
                if isSlot {
                    DropSlot()
                } else if caption != nil || selected {
                    marks.opacity(hidden ? 0 : 1)
                }
            }
            .contentShape(Rectangle())
            .modifier(CaptionHelp(caption: caption))
            .onTapGesture { ui.click(photo) }
            .onReceive(ui.selectionEvents) { changed in
                if changed.contains(photo) { selected = ui.selection.contains(photo) }
            }
            // Keep the zoom of the photo for the flight of the lightbox. The layout of the strip keeps the place of the photo.
            .onChange(of: whole, initial: true) { _, w in
                if w { ui.frames.whole.insert(photo) } else { ui.frames.whole.remove(photo) }
            }
            .onDisappear { ui.frames.whole.remove(photo) }
            // The close of the lightbox sets the zoom at once, while the photo is still hidden.
            .onChange(of: ui.settle) { _, s in
                guard let s, s.photo == photo else { return }
                withoutAnimation { whole = s.whole }
            }
            // During a drag, the photos keep their zoom. The dragged photo keeps its zoom too.
            .onReceive(ui.hoverEvents) { p, inside in
                guard p == photo else { return }
                hovering = inside
                guard !ui.dragging.isActive else { return }
                zoom(inside)
            }
            // After the drag, the zoom follows the pointer again.
            .onChange(of: ui.dragging.isActive) { _, now in
                if !now, whole != hovering { zoom(hovering) }
            }
            .perfHover(photo) { zoom($0) }
            // The strips read the dragged photo while the drag goes on, because the dragged data comes only at the drop.
            .onDrag {
                ui.dragging.startDrag(photo, group: ui.group(of: photo))
                return NSItemProvider.insideApp(photo)
            } preview: {
                // A selected photo drags the whole selection: a stack with the count.
                if selected, ui.selection.count > 1 {
                    GroupDragPreview(photos: ui.group(of: photo), images: images)
                } else {
                    // The preview gets no size from a layout, so it keeps its ideal size.
                    PhotoPicture(photo: photo, images: images, size: size, whole: whole).fixedSize()
                }
            }
            // The end of the drag shows the photo again when no drop came.
            // The start gives the place of the pointer in the photo. SwiftUI changes the place of the session only over a drop target,
            // so the end reads the real place of the pointer on the screen.
            .onDragSessionUpdated { session in
                switch session.phase {
                case .initial: ui.dragging.grab = session.location
                case .ended: ui.dragging.dragEnded(at: TimelineAnchor.shown?.pointer)
                default: break
                }
            }
    }

    /// True when the photo is in another place now: in the lightbox, or in a drag. The large copy flies from this place and back, over the empty place.
    /// The dragged photo also leaves an empty place where the drop puts it.
    private var hidden: Bool {
        isSlot || ui.lightbox == photo || ui.dragging.isLifted(photo) || ui.dragging.landing == photo
    }

    /// The stripe of a caption, and the ring of a selected photo in the accent colour, as in Photos.
    private var marks: some View {
        ZStack {
            if caption != nil {
                CaptionStripe().fill(Color.accentOrange)
                    .shadow(color: .black.opacity(0.35), radius: 1)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            if selected {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                    .overlay(RoundedRectangle(cornerRadius: 3).inset(by: 3).strokeBorder(Color.page.opacity(0.8), lineWidth: 1))
            }
        }
        .allowsHitTesting(false)
    }

    /// Shows the whole photo, or its middle part at rest.
    /// The spring starts at once and does not go past its end. It keeps its speed when it turns back in the middle.
    func zoom(_ inside: Bool) {
        withAnimation(.smooth(duration: 0.3)) { whole = inside }
    }
}
