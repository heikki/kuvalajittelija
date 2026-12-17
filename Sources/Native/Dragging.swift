import AppKit
import SwiftUI

/// The steps of a drag on the page: the start, the highlights of the drop targets, the wait of the drop preview and the end.
/// After a drop, the drag picture flies to the free place of the photo. After a cancel, it flies back to the photo.
/// The drop targets and the drag steps of AppKit (TimelineAnchor) call it. The views read the drag only from it.
@Observable
final class Dragging {
    @ObservationIgnored private let drag = DragSession()
    @ObservationIgnored private let frames: PhotoFrames
    /// Takes the focus from the search field. The time line sets it.
    @ObservationIgnored var endSearch: () -> Void = {}
    /// The photo that the drag picture flies to after a drop. The photo shows when the drag picture arrives.
    var landing: String?

    init(frames: PhotoFrames) {
        self.frames = frames
    }

    // MARK: The dragged item
    // Each value comes from the observed session, so a view draws again only when its value changes.

    /// The dragged photo. It stays after a release without a drop, until the next drag, because the drop call can come after the release.
    var photo: String? { drag.photo }
    /// The dragged album.
    var album: String? { drag.album }
    /// The photos that a photo drag moves, in the order of the page.
    var group: [String] { drag.group }
    /// The edge of an album row under the pointer.
    var edge: DropEdge? { drag.edge }
    /// True while the drag goes on.
    var isActive: Bool { drag.isActive }
    var liftedPhoto: String? { drag.liftedPhoto }
    var liftedAlbum: String? { drag.liftedAlbum }
    func isLifted(_ photo: String) -> Bool { drag.isLifted(photo) }
    func isHighlighted(_ key: String) -> Bool { drag.isHighlighted(key) }

    func leaveEdge(of album: String) {
        drag.leaveEdge(of: album)
    }

    /// Looks for the release of the mouse button during the drag.
    @ObservationIgnored private var watch: Timer?

    /// The change of a drag preview that waits for its turn, and the album strip of the change.
    @ObservationIgnored private var previewPending: Task<Void, Never>?
    @ObservationIgnored private var previewOwner: String?

    /// True when a change of the preview of the strip waits for its turn.
    func previewWaits(in strip: String) -> Bool { previewOwner == strip }

    /// Changes the preview of a strip. The first change comes at once. A quick next change waits until the interval is over.
    /// Only the last change of the wait is done, so a fast pass over many photos gives one smooth move.
    /// A drag that ends in the wait does not change the preview.
    func schedulePreview(in strip: String, apply: @escaping () -> Void) {
        cancelPreview()
        guard let photo = drag.photo else { return }
        let change = { [weak self] in
            guard let self else { return }
            self.previewPending = nil
            self.previewOwner = nil
            guard self.drag.photo == photo else { return }
            self.drag.previewChanged(at: ProcessInfo.processInfo.systemUptime)
            apply()
        }
        let wait = drag.previewWait(at: ProcessInfo.processInfo.systemUptime)
        if wait <= 0 {
            change()
        } else {
            previewPending = Task {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                change()
            }
            previewOwner = strip
        }
    }

    /// Cancels the change of the preview that waits.
    /// With a place, only a change of the strip at that place is cancelled. The pointer can enter the next strip before it leaves the last one.
    func cancelPreview(of place: String? = nil) {
        if let place, previewOwner != place { return }
        previewPending?.cancel()
        previewPending = nil
        previewOwner = nil
    }

    func startAlbumDrag(_ key: String) {
        endSearch()
        drag.begin(.album(key))
        TimelineAnchor.shown?.watchDrops()
        watchRelease()
    }

    /// Starts the drag of a photo. The group is the photos that the drag moves: the selection, or only the photo.
    func startDrag(_ photo: String, group: [String]) {
        endSearch()
        returning = nil
        returnsItself = false
        grab = nil
        drag.begin(.photo(photo), group: group)
        TimelineAnchor.shown?.watchDrops()
        // A photo drag that ends without a drop flies back to the photo (flyBack).
        // The watch of the mouse button stays for a drag that AppKit returns itself.
        TimelineAnchor.takeReturns()
        watchRelease()
    }

    // MARK: Return of a cancelled drag

    /// True when AppKit does not return the picture of the photo drag. The app then flies it back itself.
    @ObservationIgnored var returnsItself = false
    /// The place of the pointer in the dragged photo at the start of the drag.
    @ObservationIgnored var grab: CGPoint?

    /// The picture of a cancelled photo drag on its flight back to the photo.
    struct Return: Equatable {
        let photo: String
        var rect: CGRect
        let whole: Bool
    }
    var returning: Return?

    /// Flies the drag picture from the pointer back to the photo. The photo shows, without animation, exactly when the picture arrives.
    /// Without the place of the picture or of the photo, the photo shows at once.
    /// The pointer is in the space of the time line.
    private func flyBack(pointer: CGPoint) {
        guard let photo = drag.liftedPhoto, let to = frames.frame(photo), let from = picture(at: pointer, size: to.size) else { release(); return }
        stopWatch()
        cancelPreview()
        fly(photo, from: from, to: to) { self.release() }
    }

    /// The place of the drag picture when the pointer is at a point of the time line.
    /// The picture keeps the place of the pointer in the photo (grab), so its top left corner is at the pointer minus the grab.
    func picture(at pointer: CGPoint, size: CGSize) -> CGRect? {
        guard let grab else { return nil }
        return CGRect(origin: CGPoint(x: pointer.x - grab.x, y: pointer.y - grab.y), size: size)
    }

    /// Flies the drag picture of a dropped photo from the pointer to its free place.
    /// The drop hid the photo (land). The photo shows, without animation, exactly when the picture arrives.
    /// AppKit removes its drag picture at the drop, so no frame shows the empty place without a picture.
    func flyDrop(_ photo: String, from: CGRect, to: CGRect) {
        fly(photo, from: from, to: to) {
            if self.landing == photo { self.landing = nil }
        }
    }

    /// Flies a picture of a photo from one place to another. The picture shows at the start place in the first frame.
    /// The last step shows the photo in the same frame as the picture goes away.
    private func fly(_ photo: String, from: CGRect, to: CGRect, then show: @escaping () -> Void) {
        returning = Return(photo: photo, rect: from, whole: frames.whole.contains(photo))
        let distance = hypot(to.midX - from.midX, to.midY - from.midY)
        let duration = min(0.45, max(0.25, Double(distance) / 1500))
        Task {
            // The picture first shows at the pointer. The flight starts in the next frame.
            try? await Task.sleep(for: .milliseconds(20))
            guard returning?.photo == photo else { return }
            withAnimation(Lightbox.curve(duration)) {
                returning?.rect = to
            } completion: {
                guard self.returning?.photo == photo else { return }
                // The photo shows in the same frame as the picture goes away, without a fade.
                withoutAnimation {
                    self.returning = nil
                    show()
                }
            }
        }
    }

    func enter(_ key: String? = nil) {
        if let key { withAnimation(ReorderDrop.curve) { drag.enter(key) } }
    }

    func leave(_ key: String? = nil) {
        if let key { withAnimation(ReorderDrop.curve) { drag.leave(key) } }
    }

    func set(edge: DropEdge?) {
        guard drag.edge != edge else { return }
        withAnimation(ReorderDrop.curve) { drag.set(edge: edge) }
    }

    func endDrag() {
        endSearch()
        cancelPreview()
        drag.drop()
        stopWatch()
    }

    /// Shows the dragged photo again when the drag ended and no drop came, for example after Esc or a release outside a target.
    /// The source of the drag calls this at the end of each drag. After a drop, the drag is already over.
    /// A photo drag gives the place of the pointer in the time line. The picture of the drag then flies back to the photo.
    /// The call waits for one turn of the main actor, because the drop call can come after the end of the session.
    /// For an album drag, the end comes only after the system moved the drag picture back. The watch of the mouse button is quicker after a release.
    func dragEnded(at pointer: CGPoint? = nil) {
        // The photo of a drop shows at the end of the flight to its place.
        if returning?.photo != landing { landing = nil }
        Task {
            guard drag.isActive else { return }
            if returnsItself, let pointer { flyBack(pointer: pointer) } else { release() }
        }
    }

    /// Hides a dropped photo while the drag picture flies to it.
    /// The end of the drag session shows it. A second wait shows it also when no end comes.
    func land(_ photo: String) {
        landing = photo
        Task {
            try? await Task.sleep(for: .seconds(1))
            if landing == photo, returning?.photo != photo { landing = nil }
        }
    }

    private func release() {
        stopWatch()
        cancelPreview()
        drag.release()
    }

    /// Shows the dragged photo again when the mouse button is up and no drop came.
    /// The photo then shows while the system moves the drag picture back to it.
    /// The timer runs in the common modes, because the drag runs the event loop in the tracking mode.
    private func watchRelease() {
        guard watch == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard NSEvent.pressedMouseButtons == 0 else { return }
            MainActor.assumeIsolated {
                guard let self, self.drag.isActive else { self?.stopWatch(); return }
                // The photo of a drag that the app returns shows at the end of the flight back.
                guard !self.returnsItself else { return }
                self.release()
            }
        }
        watch = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopWatch() {
        watch?.invalidate()
        watch = nil
    }
}
