import SwiftUI

/// The height of the headers at the top of the window. It is the height of the title bar with a toolbar,
/// so the buttons of the window are in the middle of the header.
let headerHeight: CGFloat = 52

/// The header of the time line: the title of the window, the counts, the topic menu and the search field of the albums.
/// It is in the column of the time line, because the menu and the search change only the albums.
/// The side bar has its own header at the same height.
struct TimelineHeader: View {
    let model: AppModel
    @Bindable var ui: TimelineState
    @FocusState private var searching: Bool

    var body: some View {
        let sorting = model.store.sorting
        let albums = sorting.albumsWithPhotos
        let names = albums.map { sorting.name(of: $0.key) }
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(TestMark.title).font(.headline)
                Text(verbatim: model.statusText.isEmpty ? counts(albums, albums.reduce(0) { $0 + $1.photos.count }) : model.statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Picker("Näytä albumit", selection: $ui.filter.topic) {
                ForEach(ui.filter.topicCounts(names), id: \.topic.id) { t in
                    Text(verbatim: "\(t.topic.title) (\(t.count))").tag(t.topic.pattern)
                }
            }
            .labelsHidden()
            .controlSize(.large)
            .fixedSize()
            .help("Näytä albumit")
            search
        }
        // The free space at the left is for the buttons of the window.
        .padding(.leading, 100)
        .padding(.trailing, 14)
        .frame(height: headerHeight)
        .windowHandle()
    }

    /// The search field. ⌘F goes to it, and Esc clears it.
    private var search: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Hae albumia", text: $ui.filter.text)
                .textFieldStyle(.plain)
                .focused($searching)
                // The field does not take the focus when the move picker of the lightbox goes away.
                .disabled(ui.lightbox != nil)
                .onExitCommand { clear() }
                // The time line removes the focus through its state, for example before each change of the user.
                .onChange(of: searching) { _, now in ui.searching = now }
                .onChange(of: ui.searching) { _, now in if !now { searching = false } }
            if !ui.filter.text.isEmpty {
                Button { clear() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Tyhjennä haku")
            }
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 90, maxWidth: 200)
        .frame(height: 28)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
        .overlay(Capsule().strokeBorder(searching ? Color.accentColor : .clear, lineWidth: 2))
        // A button with no size gives the shortcut ⌘F.
        .background {
            Button("Hae") { searching = true }
                .keyboardShortcut("f")
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
                .disabled(ui.lightbox != nil)
        }
    }

    private func clear() {
        ui.filter.text = ""
        searching = false
    }

    /// The counts of the albums and their photos. With a filter, the count of the albums that show.
    /// The side bar shows the count of the loose photos.
    private func counts(_ albums: [Album], _ photos: Int) -> String {
        if ui.filter.isOn { return "Näkyy \(albums.filter { ui.filter.shows($0.key, name: model.store.sorting.name(of: $0.key)) }.count) / \(albums.count) albumia" }
        return "\(albums.count) \(albums.count == 1 ? "albumi" : "albumia") · \(photoCount(photos))"
    }
}

extension View {
    /// Lets the free space of a header move the window, as a title bar does.
    func windowHandle() -> some View {
        contentShape(Rectangle()).gesture(WindowDragGesture())
    }
}
