import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One album: the name, the year and the count on the left, the photos on the right.
/// A closed album shows its photos in one row that scrolls. An open album shows all its photos in rows,
/// and its name and year can be changed.
struct AlbumRow: View {
    @Environment(\.textScale) private var scale
    let album: Album
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    let size: Double

    /// The left edge of the strip in the row. A drop left of it puts the photo first.
    @State private var stripX: CGFloat = 200

    var isOpen: Bool { ui.openAlbum == album.key }

    var body: some View {
        let sorting = store.sorting
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if isOpen {
                    NameField(album: album, store: store, ui: ui, images: images)
                    HStack(spacing: 8) {
                        YearField(album: album, store: store, ui: ui, images: images)
                        Text(photoCount(album.photos.count)).foregroundStyle(.secondary)
                            .albumDrag(album, store: store, ui: ui, images: images)
                    }
                    .font(.scaled(14, .regular, scale))
                } else {
                    // The name and the year can be dragged. An album that comes on another album joins it.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sorting.name(of: album.key)).font(.scaled(16, .semibold, scale))
                        HStack(spacing: 8) {
                            let year = sorting.yearLabel(of: album.key, photos: album.photos)
                            Text(YearField.label(album, sorting))
                                .opacity(year.isEstimate ? 0.6 : 1)
                            Text(photoCount(album.photos.count))
                        }
                        .font(.scaled(14, .regular, scale))
                        .foregroundStyle(.secondary)
                    }
                    .albumDrag(album, store: store, ui: ui, images: images)
                }
            }
            .frame(minWidth: 180, idealWidth: 260, maxWidth: 300, alignment: .leading)
            .padding(.vertical, 12)
            PhotoStrip(photos: album.photos, place: album.key, store: store, ui: ui, images: images, size: size, isOpen: isOpen)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(albumRowSpace)).minX } action: { stripX = $0 }
        }
        // The padding is the same in both states, so that the text and the photos stay in place.
        // The strip has the vertical padding inside its drop target, so the bands above and below the photos act as the strip.
        .padding(.horizontal, 12)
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
        // A click that starts, ends or moves in an edit of the name or the year does not close the album.
        .onTapGesture { if !FieldEdit.blocksTap { ui.toggle(album: album.key) } }
        // A photo that comes on the edge of the album goes to its start (the side of the name) or to its end.
        .coordinateSpace(.named(albumRowSpace))
        .onDrop(of: [.plainText], delegate: EdgeDrop(ui: ui, store: store, album: album, stripX: stripX))
        .contextMenu { AlbumMenu(key: album.key, store: store, ui: ui) }
    }
}

let albumDragPrefix = "album:"

extension View {
    /// Makes the view a handle that drags the album.
    /// An open album has the handle on each label, not on the whole header, so that a drag in a text field selects text.
    func albumDrag(_ album: Album, store: Store, ui: TimelineState, images: PhotoImages) -> some View {
        onDrag {
            ui.dragging.startAlbumDrag(album.key)
            return NSItemProvider.insideApp(albumDragPrefix + album.key)
        } preview: {
            AlbumDragPreview(name: store.sorting.name(of: album.key), photos: album.photos, images: images)
        }
        .onDragSessionUpdated { session in
            if case .ended = session.phase { ui.dragging.dragEnded() }
        }
    }
}

/// The name of an open album. The name is a text, so that a right-click shows the menu of the album.
/// A click on the name or the menu item "Nimeä uudelleen" puts the name in edit.
struct NameField: View {
    @Environment(\.textScale) private var scale
    let album: Album
    let store: Store
    let ui: TimelineState
    let images: PhotoImages

    var body: some View {
        let key = album.key
        InlineEdit(placeholder: "Albumin nimi", text: { store.sorting.name(of: key) },
                   save: { store.rename(album: key, to: $0) }) { begin in
            Text(store.sorting.name(of: key))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { begin(true) }
                .albumDrag(album, store: store, ui: ui, images: images)
                .onAppear { if ui.renaming == key { ui.renaming = nil; begin(false) } }
                .onChange(of: ui.renaming) { _, k in if k == key { ui.renaming = nil; begin(false) } }
        }
        .font(.scaled(16, .semibold, scale))
    }
}

/// A view that changes to a text field for an edit. The label starts the edit.
/// Return, or a click outside the field, saves the text. Escape cancels the edit.
/// The edit has the look of a text field with a focus ring, so that it differs from the label.
struct InlineEdit<Label: View>: View {
    let placeholder: String
    var width: CGFloat? = nil
    /// The text at the start of the edit.
    let text: () -> String
    /// Saves the text at the end of the edit.
    let save: (String) -> Void
    /// The view outside the edit. It gets the function that starts the edit.
    /// With true, the caret goes to the place of the click. With false, it goes to the end of the text.
    @ViewBuilder let label: (_ begin: @escaping (_ atClick: Bool) -> Void) -> Label
    @State private var editing = false
    @State private var draft = ""
    /// The place of the click that started the edit, on the screen.
    @State private var click: NSPoint?
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
                .focused($focused)
                .onAppear { focused = true; FieldEdit.placeCaret(at: click) }
                .onSubmit(end)
                .onChange(of: focused) { _, now in if !now { end() } }
                .onExitCommand { editing = false }
                .endEditOnOutsideClick { focused = false }
        } else {
            label { atClick in
                click = atClick ? NSEvent.mouseLocation : nil
                draft = text()
                editing = true
            }
        }
    }

    private func end() {
        guard editing else { return }
        editing = false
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

    /// True while a click must not open or close an album: during an edit, and just after a click ends an edit.
    static var blocksTap: Bool { active || Date().timeIntervalSince(ended) < 0.4 }

    /// Puts the caret of the field in edit at a place on the screen. Without a place, the caret goes to the end of the text.
    /// The field editor exists only after the field gets the focus, so the step waits a moment.
    static func placeCaret(at screen: NSPoint?) {
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard let window = NSApp.keyWindow, let editor = window.firstResponder as? NSTextView else { return }
            let length = (editor.string as NSString).length
            var index = length
            if let screen {
                index = min(length, max(0, editor.characterIndexForInsertion(at: editor.convert(window.convertPoint(fromScreen: screen), from: nil))))
            }
            editor.setSelectedRange(NSRange(location: index, length: 0))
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

/// The year of an open album. A click puts the year in edit, for example "24.6.1976" or "n. 1977".
/// A text with no possible year gives a beep.
struct YearField: View {
    let album: Album
    let store: Store
    let ui: TimelineState
    let images: PhotoImages

    /// The year text of an album, or the estimate when the user gave no year.
    static func label(_ album: Album, _ sorting: Sorting) -> String {
        let year = sorting.yearLabel(of: album.key, photos: album.photos)
        return year.isEstimate ? "arvio " + year.text : year.text
    }

    var body: some View {
        InlineEdit(placeholder: "24.6.1976 tai n. 1977", width: 150,
                   text: { store.state.albums[album.key]?.userYearText ?? "" },
                   save: { if !store.setYear(album: album.key, from: $0) { NSSound.beep() } }) { begin in
            // A Button takes the mouse and stops the drag, so the label is a text with a tap.
            Text(Self.label(album, store.sorting))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
                .onTapGesture { begin(true) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { begin(false) }
                .help("Muuta vuotta")
                .albumDrag(album, store: store, ui: ui, images: images)
        }
    }
}
