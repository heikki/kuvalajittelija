import SwiftUI

/// The height of the headers at the top of the window. It is the height of the title bar with a toolbar,
/// so the buttons of the window are in the middle of the header.
let headerHeight: CGFloat = 52
/// The free space between a header and its scroll view. A scroll view that touches the area of the title bar goes below the title bar,
/// and its content then shows on the header.
let headerGap: CGFloat = 1

/// The header of the time line: the topic menu and the search field of the albums.
/// The menu is also the title: it tells what the page shows and the count of the albums.
/// The menu and the search change only the albums. The side bar of the loose photos has its own header at the same height.
struct TimelineHeader: View {
    let model: AppModel
    @Bindable var ui: TimelineState
    @FocusState private var searching: Bool

    var body: some View {
        let topics = topics()
        let now = topics.first { $0.topic.pattern == ui.filter.topic } ?? topics[0]
        HStack(spacing: 12) {
            PillMenu(title: "\(now.title) (\(now.count))", active: !ui.filter.topic.isEmpty) {
                Picker("Näytä albumit", selection: $ui.filter.topic) {
                    ForEach(topics, id: \.topic.id) { t in
                        Text(verbatim: "\(t.title) (\(t.count))").tag(t.topic.pattern)
                    }
                }
            }
            .help("Näytä albumit")
            Spacer(minLength: 0)
            search
        }
        .padding(.leading, TimelineView.leading)
        .padding(.trailing, 16)
        .frame(height: headerHeight)
        .windowHandle()
    }

    /// The topics with the counts of their albums. A topic looks in all years, so its count is of all years.
    /// When the user chose a decade of the result, the counts are of the decade. The first choice always follows the decade.
    private func topics() -> [(topic: AlbumFilter.Topic, title: String, count: Int)] {
        let sorting = model.store.sorting
        func names(_ decades: [Decade]) -> [String] { decades.flatMap { $0.years.flatMap { $0.albums.map { sorting.name(of: $0.key) } } } }
        let all = model.store.timeline, shown = names(ui.choice.apply(to: all))
        return ui.filter.topicCounts(ui.filter.isOn ? shown : names(all)).map { t in
            guard t.topic.pattern.isEmpty else { return (t.topic, t.topic.title, t.count) }
            return (t.topic, ui.choice.decade.map { "\($0)-luvun albumit" } ?? t.topic.title, shown.count)
        }
    }

    /// The search field. ⌘F goes to it, and Esc clears it.
    private var search: some View {
        let found = !ui.filter.query.isEmpty
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(found ? Color.activeText : .secondary)
            TextField("Hae albumia", text: $ui.filter.text)
                .textFieldStyle(.plain)
                .foregroundStyle(found ? Color.activeText : .primary)
                .focused($searching)
                // The field does not take the focus when the move picker of the lightbox goes away.
                .disabled(ui.lightbox != nil)
                .onExitCommand { clear() }
                // The time line removes the focus through its state, for example before each change of the user.
                .onChange(of: searching) { _, now in ui.searching = now }
                .onChange(of: ui.searching) { _, now in if !now { searching = false } }
            if !ui.filter.text.isEmpty {
                Button { clear() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.activeText)
                    .help("Tyhjennä haku")
            }
        }
        .padding(.horizontal, 12)
        .frame(minWidth: 90, maxWidth: 180)
        .frame(height: 30)
        .background(Capsule().fill(found ? Color.active : .control))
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
}

/// A menu of a header in the form of a pill. It is also the title of its part of the window.
struct PillMenu<Choices: View>: View {
    let title: String
    /// True when the menu filters the albums.
    var active = false
    @ViewBuilder let choices: Choices

    var body: some View {
        Menu { choices.pickerStyle(.inline).labelsHidden() } label: {
            HStack(spacing: 12) {
                Text(verbatim: title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.7)
            }
            .foregroundStyle(active ? Color.activeText : .primary)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(active ? Color.active : .control))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

extension View {
    /// Lets the free space of a header move the window, as a title bar does.
    func windowHandle() -> some View {
        contentShape(Rectangle()).gesture(WindowDragGesture())
    }
}
