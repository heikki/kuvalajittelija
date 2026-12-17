import AppKit
import SwiftUI

/// The picture of a cancelled photo drag on its flight back to the photo. It has the look of the small photo.
struct ReturnFlight: View {
    let ui: TimelineState
    let images: PhotoImages

    var body: some View {
        if let r = ui.dragging.returning {
            Group {
                if let image = images.anyCached(r.photo) {
                    Image(nsImage: image).resizable().interpolation(.high).scaleEffect(r.whole ? 1 : 1.25)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: r.rect.width, height: r.rect.height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .position(x: r.rect.midX, y: r.rect.midY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// The last photos of a list as a stack of squares.
struct PhotoStack: View {
    let photos: [String]
    let images: PhotoImages

    var body: some View {
        let step: CGFloat = photos.count > 1 ? min(26, 52 / CGFloat(photos.count - 1)) : 0
        ZStack(alignment: .leading) {
            ForEach(Array(photos.enumerated()), id: \.element) { j, photo in
                StackPhoto(photo: photo, images: images).offset(x: CGFloat(j) * step)
            }
        }
        .frame(width: 48 + CGFloat(max(0, photos.count - 1)) * step, height: 48, alignment: .leading)
    }
}

/// The picture of an album during its drag: a stack of its first photos, its name and its photo count.
struct AlbumDragPreview: View {
    let name: String
    let photos: [String]
    let images: PhotoImages

    var body: some View {
        HStack(spacing: 10) {
            PhotoStack(photos: Array(photos.prefix(3)), images: images)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .bold))
                Text(photoCount(photos.count)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// The picture of a drag of some selected photos: a stack of the first photos and the count of the photos.
struct GroupDragPreview: View {
    let photos: [String]
    let images: PhotoImages

    var body: some View {
        PhotoStack(photos: Array(photos.prefix(3)), images: images)
            .padding(6)
            .overlay(alignment: .topTrailing) {
                Text(verbatim: "\(photos.count)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Capsule().fill(Color.accentColor))
            }
    }
}

/// One photo of a stack: a square with the middle of the photo.
struct StackPhoto: View {
    let photo: String
    let images: PhotoImages
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.page, lineWidth: 2))
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        .task(id: "\(images.generation)/\(photo)") {
            if let c = images.cached(photo, points: 48) { image = c } else { image = await images.image(photo, points: 48) }
        }
    }
}

extension NSItemProvider {
    /// The data of a drag on the page: the name of a photo or an album as text.
    /// Only this app sees the text. A drop on the desktop or in another app thus finds no data and does nothing.
    /// Without this, Finder makes a text clipping from the name.
    static func insideApp(_ text: String) -> NSItemProvider {
        let p = NSItemProvider()
        p.registerDataRepresentation(for: .plainText, visibility: .ownProcess) { done in
            done(Data(text.utf8), nil)
            return nil
        }
        return p
    }
}
