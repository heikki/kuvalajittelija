import Foundation
import Observation

/// The image of the photo that the lightbox shows: first a big image, and the full size image when the zoom needs it.
/// Each image belongs to one photo. An image that comes after the user went to another photo goes away.
/// The module does not know where the images come from. The caller gives the function that loads an image by the name of the photo.
@Observable
final class LargePhoto<Image> {
    private var photo: String?
    private var big: Image?
    private var sharp: Image?
    /// True when the full size image was asked for. It is asked for only once in each visit of the photo.
    @ObservationIgnored private var sharpAsked = false
    /// The number of the visit. Each call of show starts a new visit, also for the same photo.
    @ObservationIgnored private var visit = 0

    /// The best image of the photo until now, or nil when it has none.
    func image(of photo: String) -> Image? { photo == self.photo ? sharp ?? big : nil }

    /// Starts a visit of a photo and loads its big image.
    func show(_ photo: String, load: @MainActor (String) async -> Image?) async {
        clear()
        self.photo = photo
        let now = visit
        let image = await load(photo)
        if visit == now { big = image }
    }

    /// Loads the full size image of the photo, if it was not asked for in this visit. The shown image stays until it comes.
    func sharpen(_ photo: String, load: @MainActor (String) async -> Image?) async {
        guard photo == self.photo, !sharpAsked else { return }
        sharpAsked = true
        let now = visit
        let image = await load(photo)
        if visit == now { sharp = image }
    }

    /// Ends the visit. The images use much memory, so they go away.
    func clear() {
        visit += 1
        photo = nil
        big = nil
        sharp = nil
        sharpAsked = false
    }
}
