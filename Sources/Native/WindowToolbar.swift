import SwiftUI

/// The toolbar of the window: the counts below the title, the topic menu and the search field of the albums.
/// The modifier reads the filter and the status itself, so a change of them in the toolbar does not draw the page again.
struct WindowToolbar: ViewModifier {
    let model: AppModel
    @Bindable var ui: TimelineState
    @FocusState private var searching: Bool

    func body(content: Content) -> some View {
        let sorting = model.store.sorting
        let albums = sorting.albumsWithPhotos
        let names = albums.map { sorting.name(of: $0.key) }
        content
            .navigationSubtitle(model.statusText.isEmpty ? counts(names, albums.reduce(0) { $0 + $1.photos.count }) : model.statusText)
            // The time line removes the focus through its state, for example before each change of the user.
            .onChange(of: searching) { _, now in ui.searching = now }
            .onChange(of: ui.searching) { _, now in if !now { searching = false } }
            // A button with no size gives the shortcut ⌘F.
            .background {
                Button("Hae") { searching = true }
                    .keyboardShortcut("f")
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
                    .disabled(ui.lightbox != nil)
            }
            .toolbar {
                ToolbarItem {
                    Picker("Näytä albumit", selection: $ui.filter.topic) {
                        ForEach(ui.filter.topicCounts(names), id: \.topic.id) { t in
                            Text(verbatim: "\(t.topic.title) (\(t.count))").tag(t.topic.pattern)
                        }
                    }
                    .pickerStyle(.menu)
                    .help("Näytä albumit")
                    .disabled(ui.lightbox != nil)
                }
            }
            .searchable(text: $ui.filter.text, placement: .toolbar, prompt: "Hae albumia")
            .searchFocused($searching)
            // The toolbar has the colour of the page.
            .containerBackground(Color.page, for: .window)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }

    /// The counts of the albums and their photos. With a filter, the count of the albums that show.
    /// The side bar shows the count of the loose photos.
    private func counts(_ names: [String], _ photos: Int) -> String {
        if ui.filter.isOn { return "Näkyy \(names.filter(ui.filter.matches).count) / \(names.count) albumia" }
        return "\(names.count) \(names.count == 1 ? "albumi" : "albumia") · \(photoCount(photos))"
    }
}
