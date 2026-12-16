import AppKit
import Observation
import Photos

/// Gets the images of the photos from the Photos library for the native view.
/// Photos keeps its own small copies, so the small images come fast. A cache keeps the images that the view used.
@MainActor
@Observable
final class PhotoImages {
    @ObservationIgnored let project: Project
    /// The image manager. The app makes it only after it has access to the Photos library.
    /// A manager that the app made before the access can stay without images until the app quits.
    /// Thus the view uses its own manager, not the shared one, and makes it again when the access changes.
    /// The view asks for each image when the image comes into view, so the caching manager without preheating gives nothing more.
    @ObservationIgnored private var manager: PHImageManager?
    @ObservationIgnored private let cache = NSCache<NSString, NSImage>()
    /// A number that changes when the access to the Photos library changes.
    /// The small photos load again when it changes, so that photos that were empty at the start show.
    private(set) var generation = 0
    /// True when the app can read the Photos library, and the time of the last check.
    /// The check asks the system and is slow, so the answer is kept.
    @ObservationIgnored private var allowed = false
    @ObservationIgnored private var checked = Date.distantPast

    /// Tells if the app can read the Photos library. Without access, the app asks again at most once a second,
    /// because the user can give access later.
    private var canReadLibrary: Bool {
        if !allowed, Date().timeIntervalSince(checked) > 1 {
            allowed = [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite))
            checked = Date()
        }
        return allowed
    }

    /// Checks the access again and loads the missing photos again.
    /// The app calls this after the answer about the Photos library and after the check of the albums.
    /// The generation changes each time, because the library can give no photos just after the start, also with access.
    /// A small photo that already shows does not load again.
    func accessChanged() {
        checked = .distantPast
        allowed = false
        manager = nil
        generation += 1
    }

    init(project: Project) {
        self.project = project
        cache.countLimit = 3000
    }

    /// The pixel size of a request. A few sizes keep the cache small: two for the strips, one for a big view.
    /// The page makes all its small photos at once, so the small size saves memory.
    static func pixels(for points: CGFloat) -> CGFloat { points * 2 <= 160 ? 160 : points * 2 <= 400 ? 400 : 2000 }

    /// Gives the largest image of a photo in the cache, of any size.
    func anyCached(_ photo: String) -> NSImage? {
        for px in [2000, 400, 160] { if let i = cache.object(forKey: "\(px)/\(photo)" as NSString) { return i } }
        return nil
    }

    /// Gives the image of a photo from the cache, or nil when it is not in the cache.
    func cached(_ photo: String, points: CGFloat) -> NSImage? {
        cache.object(forKey: "\(Int(Self.pixels(for: points)))/\(photo)" as NSString)
    }

    /// Gives the image of a photo for the given size in points.
    /// A file in the project folder is used only when the library does not give the photo.
    /// The library can be slow just after the start, so a photo that does not come gets two more tries.
    func image(_ photo: String, points: CGFloat) async -> NSImage? {
        for attempt in 0..<3 {
            if let image = await load(photo, points: points) { return image }
            if Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(800 * (attempt + 1)))
        }
        return nil
    }

    private func load(_ photo: String, points: CGFloat) async -> NSImage? {
        let px = Self.pixels(for: points)
        let key = "\(Int(px))/\(photo)" as NSString
        if let image = cache.object(forKey: key) { return image }
        var image: NSImage?
        if canReadLibrary, let id = project.ids[photo], let asset = Library.asset(id) {
            image = await request(asset, pixels: px)
        }
        if image == nil { image = NSImage(contentsOf: px <= 400 ? project.thumb(photo) : project.big(photo)) }
        // The measure of KL_PERF can run without access to the library. It then draws a test image of the same size.
        if image == nil, PerfProbe.on { image = Self.testImage(photo, pixels: px) }
        if let image { cache.setObject(image, forKey: key) }
        return image
    }

    /// A test image with a colour and a shape from the name of the photo.
    static func testImage(_ photo: String, pixels: CGFloat) -> NSImage {
        let h = abs(photo.hashValue)
        let w = pixels, ht = (h % 2 == 0 ? 0.75 : 1.33) * pixels
        let size = NSSize(width: w / 2, height: ht / 2)
        // A bitmap, as the images of the library.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w), pixelsHigh: Int(ht), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let r = NSRect(x: 0, y: 0, width: w, height: ht)
        NSColor(hue: CGFloat(h % 360) / 360, saturation: 0.5, brightness: 0.7, alpha: 1).setFill()
        r.fill()
        NSColor.white.withAlphaComponent(0.5).setFill()
        NSBezierPath(ovalIn: r.insetBy(dx: r.width * 0.2, dy: r.height * 0.2)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    /// The full size image of one photo. Only the last one stays, because the full size images are large.
    @ObservationIgnored private var lastFull: (photo: String, image: NSImage)?

    /// Gives the full size image of a photo, for the zoom of the lightbox.
    /// The size has a limit, so that a very large photo does not use too much memory.
    func full(_ photo: String) async -> NSImage? {
        if let f = lastFull, f.photo == photo { return f.image }
        var image: NSImage?
        if canReadLibrary, let id = project.ids[photo], let asset = Library.asset(id) {
            image = await request(asset, pixels: 8000)
        }
        if image == nil { image = NSImage(contentsOf: project.big(photo)) }
        if image == nil, PerfProbe.on { image = Self.testImage(photo, pixels: 8000) }
        if let image { lastFull = (photo, image) }
        return image
    }

    private func request(_ asset: PHAsset, pixels: CGFloat) async -> NSImage? {
        let options = PHImageRequestOptions()
        // The high quality mode calls the handler one time only.
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let size = CGSize(width: pixels, height: pixels)
        let manager = self.manager ?? PHImageManager()
        self.manager = manager
        return await withCheckedContinuation { done in
            manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { image, _ in
                done.resume(returning: image)
            }
        }
    }
}
