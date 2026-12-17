import AppKit
import SwiftUI
import UniformTypeIdentifiers

nonisolated let albumRowSpace = "albumRow"

/// The drop target of an album row outside its strip. Left of the strip, the photo goes first. Right of it, the photo goes last.
/// A dragged album that comes on the row joins the album of the row.
struct EdgeDrop: DropDelegate {
    let ui: TimelineState
    let store: Store
    let album: Album
    let stripX: CGFloat

    /// The dragged album, when this row takes it.
    var albumDrag: String? {
        guard let a = ui.drag.album, a != album.key else { return nil }
        return a
    }

    func validateDrop(info: DropInfo) -> Bool { ui.drag.photo != nil || albumDrag != nil }

    func dropEntered(info: DropInfo) {
        if albumDrag != nil { ui.dragging.enter("merge:" + album.key) } else { update(info) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if albumDrag != nil { ui.dragging.leave("merge:" + album.key) }
        if ui.drag.edge?.album == album.key { withAnimation(ReorderDrop.curve) { ui.drag.leaveEdge(of: album.key) } }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = albumDrag {
            ui.dragging.endDrag()
            ui.join(source, into: album.key, store)
            return true
        }
        guard ui.drag.photo != nil else { return false }
        let group = ui.drag.group
        let atStart = info.location.x < stripX
        ui.dragging.endDrag()
        withoutAnimation {
            store.put(group, in: .album(album.key), order: GroupMove.order(album.photos, group: group, atStart: atStart))
        }
        return true
    }

    func update(_ info: DropInfo) {
        guard ui.drag.photo != nil else { return }
        ui.dragging.set(edge: DropEdge(album: album.key, atStart: info.location.x < stripX))
    }
}

/// A drop target for a dragged photo. It moves the photo, so the pointer shows no plus sign.
/// While the pointer is on the target, the old place of the photo looks empty.
struct PhotoDrop: DropDelegate {
    let ui: TimelineState
    let key: String
    /// Takes the dragged photos: the selection or one photo.
    let action: ([String]) -> Void
    /// True when the target takes one of the dragged photos.
    var accepts: (String) -> Bool = { _ in true }

    func validateDrop(info: DropInfo) -> Bool { ui.drag.photo != nil && ui.drag.group.contains(where: accepts) }

    /// A target that refuses the photo shows no highlight.
    /// The dragged photo does not change during a drag, so the exit call makes the same choice.
    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        ui.dragging.enter(key)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func dropExited(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        ui.dragging.leave(key)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard ui.drag.photo != nil else { return false }
        let group = ui.drag.group
        ui.dragging.endDrag()
        action(group)
        return true
    }
}

/// The frame of the place where a drop puts the dragged photo.
struct DropSlot: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.primary.opacity(0.3), lineWidth: 1)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.03)))
    }
}

/// Moves the photos of an album strip aside while a photo is dragged over it.
struct ReorderDrop: DropDelegate {
    let strip: PhotoStrip
    @Binding var preview: [String]?

    static let curve = Animation.timingCurve(0.3, 0, 0.2, 1, duration: 0.26)

    /// The dragged album, when this strip takes it. The strip of another album takes it and joins the two albums.
    var albumDrag: String? {
        guard strip.place != loosePlace, let a = strip.ui.drag.album, a != strip.place else { return nil }
        return a
    }

    func validateDrop(info: DropInfo) -> Bool {
        (strip.ui.drag.photo != nil || albumDrag != nil) && info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        if albumDrag != nil { strip.ui.dragging.enter("merge:" + strip.place); return }
        strip.ui.dragging.enter()
        update(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if albumDrag != nil { strip.ui.dragging.leave("merge:" + strip.place); return }
        strip.ui.dragging.cancelPreview(of: strip.key)
        strip.ui.dragging.leave()
        withAnimation(Self.curve) { preview = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let source = albumDrag {
            strip.ui.dragging.endDrag()
            strip.ui.join(source, into: strip.place, strip.store)
            return true
        }
        guard let photo = strip.ui.drag.photo else { return false }
        // A change that still waits is the place of the drop.
        let waiting = strip.ui.dragging.previewOwner == strip.key
        strip.ui.dragging.cancelPreview()
        let order = waiting ? strip.order(at: info.location, with: photo) : preview ?? strip.order(at: info.location, with: photo)
        let group = strip.ui.drag.group
        strip.ui.dragging.endDrag()
        // The new order of the album is the order of the preview, so the photos do not move again.
        withoutAnimation {
            strip.drop(group, order: GroupMove.order(order, lead: photo, group: group))
            preview = nil
        }
        return true
    }

    func update(_ info: DropInfo) {
        guard let photo = strip.ui.drag.photo else { return }
        let order = strip.order(at: info.location, with: photo)
        let ui = strip.ui
        ui.dragging.cancelPreview()
        guard order != preview else { return }
        // The first change comes at once. A quick next change waits until the interval is over.
        // Only the last order of the wait is shown, so a fast pass over many photos gives one smooth move.
        let wait = ui.drag.previewWait(at: ProcessInfo.processInfo.systemUptime)
        let binding = $preview
        let apply = {
            ui.dragging.previewPending = nil
            ui.dragging.previewOwner = nil
            // A drag that ended in the wait does not change the preview.
            guard ui.drag.photo == photo else { return }
            ui.drag.previewChanged(at: ProcessInfo.processInfo.systemUptime)
            withAnimation(Self.curve) { binding.wrappedValue = order }
        }
        if wait <= 0 {
            apply()
        } else {
            ui.dragging.previewPending = Task {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                apply()
            }
            ui.dragging.previewOwner = strip.key
        }
    }
}
