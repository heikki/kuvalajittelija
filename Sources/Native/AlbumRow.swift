import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One album: the name and the year above, and all photos in rows below them.
/// A drag from any place that is not a photo moves the album. A photo has its own click and drag.
/// The menu of the album puts the name or the year in edit.
struct AlbumRow: View {
    @Environment(\.textScale) private var scale
    let album: Album
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double

    /// The free band above the name, and the band above and below the photos.
    static let top: CGFloat = 13, band: CGFloat = 9

    var body: some View {
        let sorting = store.sorting
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                InlineEdit(edit: .name(album.key), ui: ui, placeholder: "Albumin nimi", width: 320,
                           text: { sorting.name(of: album.key) },
                           save: { store.rename(album: album.key, to: $0) }) {
                    Text(highlighted(sorting.name(of: album.key))).fixedSize(horizontal: false, vertical: true)
                }
                .font(.scaled(15, .semibold, scale))
                year.font(.scaled(13, .regular, scale))
            }
            .padding(.top, Self.top)
            .frame(maxWidth: .infinity, alignment: .leading)
            PhotoStrip(photos: album.photos, place: album.key, store: store, ui: ui, images: images, size: size, inset: Self.band)
        }
        // An album that would join this album shows a faint frame around it.
        .overlay {
            if ui.dragging.isHighlighted("merge:" + album.key) {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                    .padding(.horizontal, -10)
            }
        }
        .opacity(ui.dragging.liftedAlbum == album.key ? 0.4 : 1)
        .contentShape(Rectangle())
        // An album that comes on another album joins it.
        .albumDrag(album.key, photos: album.photos, store: store, ui: ui, images: images)
        .onDrop(of: [.plainText], delegate: EdgeDrop(ui: ui, store: store, album: album))
        .contextMenu { AlbumMenu(key: album.key, store: store, ui: ui) }
    }

    /// The text with a mark on the part that the search found.
    private func highlighted(_ text: String) -> AttributedString {
        var s = AttributedString(text)
        let q = ui.filter.query
        if !q.isEmpty, let r = s.range(of: q, options: .caseInsensitive) {
            s[r].backgroundColor = .active
            s[r].foregroundColor = .activeText
        }
        return s
    }

    private var year: some View {
        let sorting = store.sorting
        // The year is for example "24.6.1976" or "n. 1977". A text with no possible year gives a beep.
        return InlineEdit(edit: .year(album.key), ui: ui, placeholder: "24.6.1976 tai n. 1977", width: 150,
                          text: { store.state.albums[album.key]?.userYearText ?? "" },
                          save: {
            guard store.setYear(album: album.key, from: $0) else { NSSound.beep(); return }
            // The new year can move the album to another place of the page, or to another decade.
            ui.reveal(album.key)
        }) {
            let year = sorting.yearLabel(of: album.key, photos: album.photos)
            Text(highlighted(year.isEstimate ? "arvio " + year.text : year.text))
                .italic(year.isEstimate)
                .foregroundStyle(.secondary)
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

/// The caret of an edit of an album name or year.
enum FieldEdit {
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
            }
            .onDisappear {
                if let m = monitor { NSEvent.removeMonitor(m) }
                monitor = nil
            }
    }
}
