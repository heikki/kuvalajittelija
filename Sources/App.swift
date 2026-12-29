import AppKit
import SwiftUI
import Photos
import Vision

/// Starts the app, or the MCP process with --mcp. Claude starts the MCP process.
@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--mcp") { AssistantBridge.run() }
        Kuvalajittelija.main()
    }
}

/// The app: one window with the time line, and the menus of the app.
struct Kuvalajittelija: SwiftUI.App {
    @State private var model = AppModel()

    var body: some Scene {
        Window(TestMark.title, id: "main") {
            RootView(model: model)
        }
        .defaultSize(width: 1280, height: 860)
        .commands { AppCommands(model: model) }
        Settings { SettingsView() }
    }
}

/// The content of the window, and its sheets.
struct RootView: View {
    let model: AppModel

    var body: some View {
        // The geometry reader gives no size of the time line to the window.
        // Without this, each change in the view measures the whole view again for the size of the window.
        GeometryReader { _ in
            TimelineView(model: model)
        }
        // The headers of the time line and of the side bar are in the place of the title bar.
        // The empty toolbar gives the title bar its height.
        .ignoresSafeArea(edges: .top)
        .toolbar { ToolbarItem { Color.clear.frame(width: 1, height: 1) }.sharedBackgroundVisibility(.hidden) }
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .frame(minWidth: 960, minHeight: 450)
        .sheet(isPresented: Binding(get: { model.importChoice != nil }, set: { if !$0 { model.importChoice = nil } })) {
            ImportSheet(albums: model.importChoice ?? [], preselected: model.sourceAlbums, hasProject: model.project.exists,
                        onImport: model.finishImport)
        }
        .sheet(isPresented: Binding(get: { model.dateChanges != nil }, set: { if !$0 { model.dateChanges = nil } })) {
            DatesSheet(changes: model.dateChanges ?? [], images: model.images, onWrite: model.writeDates)
        }
        .task { model.start() }
    }
}

/// The menu items of the app. SwiftUI makes the standard menus, for example the edit menu with undo and redo.
struct AppCommands: Commands {
    let model: AppModel
    @AppStorage(LooseSidebar.openKey) private var looseOpen = true

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Tuo albumit Kuvista…") { model.importAlbums() }.keyboardShortcut("i")
            Button("Luo albumit Kuviin…") { model.exportAlbums() }.keyboardShortcut("e")
            Button("Kirjoita päivämäärät Kuviin…") { model.chooseDates() }
            Divider()
            Button("Näytä projektikansio") { NSWorkspace.shared.open(model.project.folder) }
            Button("Lue projekti uudelleen") { model.store.reload() }.keyboardShortcut("r")
        }
        // The side bar item of SwiftUI has the same shortcut ⌃⌘S, so the item of the loose photos replaces it.
        CommandGroup(replacing: .sidebar) {
            Toggle("Irtokuvat", isOn: $looseOpen).keyboardShortcut("s", modifiers: [.command, .control])
        }
        CommandGroup(after: .sidebar) {
            Divider()
            Button("Suurenna tekstiä") { AppModel.scaleText(0.1) }.keyboardShortcut("+")
            Button("Pienennä tekstiä") { AppModel.scaleText(-0.1) }.keyboardShortcut("-")
            Button("Todellinen koko") { AppModel.scaleText(nil) }.keyboardShortcut("0")
        }
        // The app has no help book.
        CommandGroup(replacing: .help) {}
    }
}

/// The project, the photos and the work with the Photos library: import, sync and export.
@Observable
final class AppModel {
    let project = Project.current()
    let store: Store
    let images: PhotoImages
    @ObservationIgnored let assistant: AssistantServer
    var statusText = ""
    /// The albums of the import sheet. The sheet is open when this is not nil.
    var importChoice: [Library.Album]?
    /// The changes of the dates sheet. The sheet is open when this is not nil.
    var dateChanges: [DateChange]?
    @ObservationIgnored var busy = false
    @ObservationIgnored private var started = false
    /// The running measure of KL_PERF.
    @ObservationIgnored var perf: NSObject?

    init() {
        // Remove the settings of old versions: the basket and the choice between the web page and the native view.
        UserDefaults.standard.removeObject(forKey: "basket")
        UserDefaults.standard.removeObject(forKey: "view")
        store = Store(project: project)
        images = PhotoImages(project: project)
        assistant = AssistantServer(store: store)
    }

    var window: NSWindow? { TimelineAnchor.shown?.window }

    /// Starts the work of the window: the undo manager, the access to Photos and the sync.
    func start() {
        guard !started else { return }
        started = true
        Look.stored.apply()
        TestMark.markIcon()
        // The task holds the model until the start ends. The handler of the assistant holds it weakly, because the assistant belongs to the model.
        Task { @MainActor [self] in
            // Wait for the window, then connect its undo manager to the store.
            while window == nil { try? await Task.sleep(for: .milliseconds(20)) }
            store.undoManager = window?.undoManager
            // The window gives the focus to its first text field. The search field gets it only from the user.
            window?.makeFirstResponder(window?.contentView)
            // The measure and the picture do not ask for the Photos library. The photos come from the library only when the access is already given.
            if PerfProbe.on { runPerf(); return }
            if let path = ProcessInfo.processInfo.environment["KL_DUMP"] {
                _ = await Library.requestAccess()
                dump(to: path); return
            }
            if let path = ProcessInfo.processInfo.environment["KL_SNAP"] {
                // KL_SHEET=import opens the import sheet with sample albums. The picture then shows the sheet.
                if ProcessInfo.processInfo.environment["KL_SHEET"] == "import" { importChoice = Self.sampleAlbums() }
                // KL_SHEET=dates opens the dates sheet. Without access to Photos, all photos have the date of today.
                if ProcessInfo.processInfo.environment["KL_SHEET"] == "dates" {
                    let real = Library.times(project.ids)
                    dateChanges = store.sorting.dateChanges(
                        times: real.isEmpty ? project.ids.mapValues { _ in Date() } : real, calendar: Calendar(identifier: .gregorian))
                }
                TimelineState.current?.showForTest(ProcessInfo.processInfo.environment)
                snap(to: path); return
            }
            assistant.onChanges = { [weak self] summary in
                guard let self else { return }
                showNote(summary)
            }
            assistant.start()
            if project.exists { _ = await Library.requestAccess(); images.accessChanged() }
            if project.exists { startSync() }
        }
    }

    func startSync() {
        run {
            guard await Library.requestAccess() else { return }
            if await self.runSync() { self.store.reload() }
            // Load the photos that did not come at the start.
            self.images.accessChanged()
        }
    }

    /// Runs a long work of the app: an import, a sync or an export. No other work starts while it runs.
    /// The status text goes away at the end.
    func run(_ work: @escaping @MainActor () async -> Void) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            await work()
            busy = false
            statusText = ""
        }
    }

    /// Writes a picture of the window and quits. KL_SNAP=<file> starts it. KL_WAIT=<seconds> sets the wait (default 6).
    func snap(to path: String) {
        let wait = Double(ProcessInfo.processInfo.environment["KL_WAIT"] ?? "") ?? 6
        Task {
            try? await Task.sleep(for: .seconds(wait))
            // The frame view of the window also has the toolbar.
            if let v = window?.attachedSheet?.contentView ?? window?.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            // The app does not quit while a sheet is open.
            importChoice = nil
            dateChanges = nil
            while window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(50)) }
            NSApp.terminate(nil)
        }
    }

    /// Changes the text size of the view in steps of 10 %. The view reads the size from the user defaults.
    static func scaleText(_ change: Double?) {
        let now = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1
        let next = change.map { min(2, max(0.8, ((now + $0) * 10).rounded() / 10)) } ?? 1
        UserDefaults.standard.set(next, forKey: "textScale")
    }

    func status(_ text: String) {
        statusText = text
    }

    /// Shows a note below the decades for a while, when no work runs.
    func showNote(_ text: String) {
        guard !busy else { return }
        statusText = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(15))
            if statusText == text { statusText = "" }
        }
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
