import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One album: the name and the year on the left, the photos on the right.
/// A closed album shows its photos in one row that scrolls. An open album shows all its photos in rows.
/// The whole row acts the same in both states: a double click opens or closes the album, and a drag moves it.
/// A photo has its own click and drag.
/// The menu of the album puts the name or the year in edit.
struct AlbumRow: View {
    @Environment(\.textScale) private var scale
    let album: Album
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double

    /// The free space at the left and at the right of the row.
    static let padding: CGFloat = 12

    /// The left edge of the strip in the row. A drop left of it puts the photo first.
    @State private var stripX: CGFloat = 200

    var isOpen: Bool { ui.openAlbum == album.key }

    var body: some View {
        let sorting = store.sorting
        HStack(alignment: .top, spacing: NameColumn.gap) {
            VStack(alignment: .leading, spacing: 2) {
                InlineEdit(edit: .name(album.key), ui: ui, placeholder: "Albumin nimi",
                           text: { sorting.name(of: album.key) },
                           save: { store.rename(album: album.key, to: $0) }) {
                    // A long name goes on more lines. Without this, the row can cut it.
                    Text(sorting.name(of: album.key)).fixedSize(horizontal: false, vertical: true)
                }
                .font(.scaled(14, .semibold, scale))
                year.font(.scaled(14, .regular, scale))
            }
            .modifier(NameColumnWidth(column: ui.names))
            .padding(.vertical, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ui.frames.names[album.key] = $0 }
            PhotoStrip(photos: album.photos, place: album.key, store: store, ui: ui, images: images, size: size, isOpen: isOpen,
                       bleed: Self.padding + TimelineView.margin)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(albumRowSpace)).minX } action: { stripX = $0 }
        }
        // The padding is the same in both states, so that the text and the photos stay in place.
        // The strip has the vertical padding inside its drop target, so the bands above and below the photos act as the strip.
        .padding(.horizontal, Self.padding)
        // The background changes quickly, also when the album opens with a slower animation.
        .background {
            Rectangle().fill(isOpen ? Color.primary.opacity(0.05) : .clear)
                .animation(.easeOut(duration: 0.12), value: isOpen)
        }
        .overlay(alignment: .leading) {
            if isOpen { Rectangle().fill(.primary).frame(width: 3) }
        }
        // An album that would join this album shows a faint frame around it.
        .overlay {
            if ui.dragging.isHighlighted("merge:" + album.key) {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
        .opacity(ui.dragging.liftedAlbum == album.key ? 0.4 : 1)
        .contentShape(Rectangle())
        // A double click opens or closes the album. A double click in an edit of the name or the year, or one that ends the edit, does not.
        // The gesture is a single tap that reads the click count. A gesture for two taps makes each click on a photo wait for a second click.
        .onTapGesture { if NSApp.currentEvent?.clickCount == 2, !FieldEdit.blocksTap { ui.toggle(album: album.key) } }
        // A drag from any place that is not a photo moves the album. An album that comes on another album joins it.
        .albumDrag(album.key, photos: album.photos, store: store, ui: ui, images: images)
        // A photo that comes on the edge of the album goes to its start (the side of the name) or to its end.
        .coordinateSpace(.named(albumRowSpace))
        .onDrop(of: [.plainText], delegate: EdgeDrop(ui: ui, store: store, album: album, stripX: stripX))
        .contextMenu { AlbumMenu(key: album.key, store: store, ui: ui) }
    }

    private var year: some View {
        let sorting = store.sorting
        // The year is for example "24.6.1976" or "n. 1977". A text with no possible year gives a beep.
        return InlineEdit(edit: .year(album.key), ui: ui, placeholder: "24.6.1976 tai n. 1977", width: 150,
                          text: { store.state.albums[album.key]?.userYearText ?? "" },
                          save: { if !store.setYear(album: album.key, from: $0) { NSSound.beep() } }) {
            let year = sorting.yearLabel(of: album.key, photos: album.photos)
            Text(year.isEstimate ? "arvio " + year.text : year.text)
                .foregroundStyle(.secondary)
                .opacity(year.isEstimate ? 0.6 : 1)
        }
    }
}

let albumDragPrefix = "album:"

extension View {
    /// Lets a drag of the view move the album.
    func albumDrag(_ key: String, photos: [String], store: Store, ui: TimelineState, images: PhotoImages) -> some View {
        onDrag {
            ui.dragging.startAlbumDrag(key)
            return NSItemProvider.insideApp(albumDragPrefix + key)
        } preview: {
            AlbumDragPreview(name: store.sorting.name(of: key), photos: photos, images: images)
        }
        .onDragSessionUpdated { session in
            if case .ended = session.phase { ui.dragging.dragEnded() }
        }
    }
}

/// The name or the year of an album in edit.
enum AlbumEdit: Equatable {
    case name(String), year(String)
}

/// A label that changes to a text field for an edit. The menu of the album starts the edit.
/// Return, or a click outside the field, saves the text. Escape cancels the edit.
/// The edit has the look of a text field with a focus ring, so that it differs from the label.
struct InlineEdit<Label: View>: View {
    /// The edit that this view shows.
    let edit: AlbumEdit
    let ui: TimelineState
    let placeholder: String
    var width: CGFloat? = nil
    /// The text at the start of the edit.
    let text: () -> String
    /// Saves the text at the end of the edit.
    let save: (String) -> Void
    @ViewBuilder let label: Label
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        if ui.edit == edit {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
                .focused($focused)
                .onAppear { draft = text(); focused = true; FieldEdit.placeCaretAtEnd() }
                .onSubmit(end)
                .onChange(of: focused) { _, now in if !now { end() } }
                .onExitCommand { ui.edit = nil }
                .endEditOnOutsideClick { focused = false }
        } else {
            label
        }
    }

    private func end() {
        guard ui.edit == edit else { return }
        ui.edit = nil
        save(draft)
    }
}

extension View {
    /// Calls `end` when a mouse click lands outside the text field in edit.
    /// AppKit keeps the focus in a text field after a click on a plain area, so the edit does not end by itself.
    func endEditOnOutsideClick(_ end: @escaping () -> Void) -> some View {
        modifier(OutsideClick(end: end))
    }
}

/// The state of the edit of an album name or year.
enum FieldEdit {
    static var active = false
    static var ended = Date.distantPast

    /// True while a double click must not open or close an album: during an edit, and just after a click ends an edit.
    static var blocksTap: Bool { active || Date().timeIntervalSince(ended) < 0.4 }

    /// Puts the caret of the field in edit at the end of the text.
    /// The field editor exists only after the field gets the focus, so the step waits a moment.
    static func placeCaretAtEnd() {
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
    }
}

/// Watches the clicks of the window while a text field is in edit.
private struct OutsideClick: ViewModifier {
    let end: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                    guard let window = event.window, let editor = window.firstResponder as? NSTextView,
                          let field = editor.delegate as? NSView else { return event }
                    // A click in the field moves the caret. Compare the place with the frame of the field, because the hit view of SwiftUI can be the window view.
                    let inside = [field, editor].contains { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) }
                    if !inside { end() }
                    return event
                }
                FieldEdit.active = true
            }
            .onDisappear {
                if let m = monitor { NSEvent.removeMonitor(m) }
                monitor = nil
                FieldEdit.active = false
                FieldEdit.ended = Date()
            }
    }
}
