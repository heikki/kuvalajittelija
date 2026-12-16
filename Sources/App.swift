import AppKit
import SwiftUI
import Photos
import Vision

/// The app: one window with the time line, and the menus of the app.
@main
struct Kuvalajittelija: SwiftUI.App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Kuvalajittelija", id: "main") {
            RootView(model: model)
        }
        .defaultSize(width: 1280, height: 860)
        .commands { AppCommands(model: model) }
    }
}

/// The content of the window. The status of a sync or an import shows below the title.
struct RootView: View {
    let model: AppModel

    var body: some View {
        // The geometry reader gives no size of the time line to the window.
        // Without this, each change in the view measures the whole view again for the size of the window.
        GeometryReader { _ in
            TimelineView(store: model.store, images: model.images)
        }
        .frame(minWidth: 700, minHeight: 450)
        .navigationSubtitle(model.statusText)
        .sheet(isPresented: Binding(get: { model.importChoice != nil }, set: { if !$0 { model.importChoice = nil } })) {
            ImportSheet(albums: model.importChoice ?? [], preselected: model.sourceAlbums, replacesWork: model.project.hasUserWork,
                        onImport: model.finishImport)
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
    /// The status of the work, below the title of the window.
    var statusText = ""
    /// The albums of the import sheet. The sheet is open when this is not nil.
    var importChoice: [Library.Album]?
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
    }

    /// The window of the time line.
    var window: NSWindow? { TimelineAnchor.shown?.window }

    /// Starts the work of the window: the undo manager, the access to Photos and the sync.
    func start() {
        guard !started else { return }
        started = true
        Task { @MainActor in
            // Wait for the window, then connect its undo manager to the store.
            while window == nil { try? await Task.sleep(for: .milliseconds(20)) }
            store.undoManager = window?.undoManager
            // The window gives the focus to its first text field. The search field gets it only from the user.
            window?.makeFirstResponder(window?.contentView)
            // The measure and the picture do not ask for the Photos library. The photos come from the library only when the access is already given.
            if PerfProbe.on { runPerf(); return }
            if let path = ProcessInfo.processInfo.environment["KL_SNAP"] {
                // KL_SHEET=import opens the import sheet with sample albums. The picture then shows the sheet.
                if ProcessInfo.processInfo.environment["KL_SHEET"] == "import" { importChoice = Self.sampleAlbums() }
                snap(to: path); return
            }
            if project.exists { _ = await Library.requestAccess(); images.accessChanged() }
            if project.exists { await startSync() }
        }
    }

    func startSync() async {
        guard !busy, await Library.requestAccess() else { return }
        busy = true
        let changed = await runSync()
        busy = false; statusText = ""
        if changed { store.reload() }
        // Load the photos that did not come at the start.
        images.accessChanged()
    }

    /// Writes a picture of the window and quits. KL_SNAP=<file> starts it. KL_WAIT=<seconds> sets the wait (default 6).
    func snap(to path: String) {
        let wait = Double(ProcessInfo.processInfo.environment["KL_WAIT"] ?? "") ?? 6
        Task {
            try? await Task.sleep(for: .seconds(wait))
            if let v = (window?.attachedSheet ?? window)?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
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

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Import

    func importAlbums() {
        guard !busy else { return }
        Task { @MainActor in
            guard await Library.requestAccess() else {
                alert("Ei lupaa Kuviin", "Salli Kuvalajittelijalle pääsy kohdassa Järjestelmäasetukset › Tietosuoja ja turvallisuus › Kuvat.")
                return
            }
            let albums = Library.albums().filter { $0.count > 0 && !Library.isExported($0) }
            guard !albums.isEmpty else { alert("Ei albumeja", "Kuvakirjastossa ei ole albumeja."); return }
            importChoice = albums
        }
    }

    /// The albums of the current project. The import sheet selects them at the start.
    var sourceAlbums: Set<String> { Set(project.data()?["sources"] as? [String] ?? []) }

    /// Sample albums for the picture of the import sheet. The albums in the export folder do not show.
    static func sampleAlbums() -> [Library.Album] {
        let paths = ["Lomat", "Suku / 1950-luku / Häät", "Suku / 1950-luku / Kesä mökillä", "Suku / 1960-luku / Joulu",
                     "Suku / 1960-luku / Koulukuvat", "Suku / 1960-luku / Lapset pihalla", "Skannatut", "Kuvalajittelija / 1960-luku / Heinäseiväs",
                     "kuvalajittelija / Joulu", "Matkat / Lappi 1972", "Matkat / Tukholma 1968"]
        return paths.enumerated().map { i, p in
            Library.Album(id: "a\(i)", title: p.components(separatedBy: " / ").last!, path: p, count: 3 + i * 7)
        }.filter { !Library.isExported($0) }
    }

    /// Imports the albums that the user chose in the sheet.
    func finishImport(_ chosen: [Library.Album]) {
        importChoice = nil
        guard !busy, !chosen.isEmpty else { return }
        busy = true
        Task { @MainActor in
            await runImport(chosen)
            busy = false; statusText = ""; store.reload()
        }
    }

    /// Reads the chosen albums and groups their photos. Starts a new project.
    @concurrent nonisolated func runImport(_ albums: [Library.Album]) async {
        var assets: [PHAsset] = []
        var names: [String] = []
        var source: [String: [String]] = [:]
        var captions: [String: String] = [:]
        var seen = Set<String>()
        for album in albums {
            await status("Luetaan albumia \(album.title)…")
            let (title, list) = Library.assets(inAlbum: album.id)
            for a in list {
                let n = Library.name(of: a)
                source[n, default: []].append(title)
                if seen.insert(n).inserted { assets.append(a); names.append(n) }
            }
        }
        // The view gets the photos from the library, so the copies of an earlier import are not necessary.
        try? FileManager.default.removeItem(at: project.thumbs)
        try? FileManager.default.removeItem(at: project.bigs)
        let (features, tags, caps) = await read(assets)
        for (i, c) in caps.enumerated() { if let c { captions[names[i]] = c } }
        await status("Ryhmitellään…")
        let ok = features.indices.filter { features[$0] != nil }
        let (groups, single) = await Grouping.groups(ok.map { features[$0]! })
        let byName = { (list: [Int]) in list.map { names[ok[$0]] }.sorted() }
        var type: [String: Any] = [:], tagMap: [String: Any] = [:]
        for i in ok {
            type[names[i]] = AppModel.type(features[i]!)
            if !tags[i].isEmpty { tagMap[names[i]] = tags[i] }
        }
        let gs = groups.map(byName)
        let data: [String: Any] = [
            "title": albums.map(\.title).joined(separator: ", "),
            "groups": gs,
            "single": byName(single),
            "names": gs.indices.map { "Ryhmä \($0 + 1)" },
            "albums": source, "type": type, "tags": tagMap, "cap": captions,
            "sources": albums.map(\.id), "synced": Date().timeIntervalSince1970,
        ]
        var ids: [String: String] = [:]
        for (i, a) in assets.enumerated() { ids[names[i]] = a.localIdentifier }
        project.reset(data: data, ids: ids)
    }

    nonisolated static func type(_ f: Features) -> [Any] {
        let corner = f.cornerType.map { $0 == 1 ? "pyöreät kulmat" : "suorat kulmat" } ?? ""
        return [Int(f.widthMM.rounded()), Int(f.heightMM.rounded()), f.chroma < 0.02 ? "mustavalkoinen" : "värikuva", corner]
    }

    /// Reads the features, the tags and the caption of each photo.
    /// A few photos at a time are read, one for each processor core.
    @concurrent nonisolated func read(_ assets: [PHAsset]) async -> ([Features?], [[String]], [String?]) {
        var features = [Features?](repeating: nil, count: assets.count)
        var tags = [[String]](repeating: [], count: assets.count)
        var caps = [String?](repeating: nil, count: assets.count)
        let all = await Parallel.map(assets, width: ProcessInfo.processInfo.activeProcessorCount, progress: { done in
            if done % 10 == 0 { await self.status("Luetaan kuvia: \(done) / \(assets.count)") }
        }) { a in
            var f: Features?
            var t: [String] = []
            if let img = await Library.image(a, size: 512) {
                f = await Grouping.features(img, pixelWidth: a.pixelWidth, pixelHeight: a.pixelHeight)
                t = await Tags.of(img)
            }
            return (f, t, await Library.caption(a))
        }
        for (i, r) in all.enumerated() { (features[i], tags[i], caps[i]) = r }
        return (features, tags, caps)
    }

    // MARK: Sync

    /// Reads the source albums again at the start. Adds the new photos as loose photos, hides the removed photos
    /// and reads the captions of all photos again, because the user can change a caption in Photos at any time.
    /// The changes of the user stay. Gives true when the store must read the files again.
    @concurrent nonisolated func runSync() async -> Bool {
        let start = Date()
        guard var data = project.data() else { return false }
        var sources = data["sources"] as? [String] ?? []
        if sources.isEmpty {
            // A project from before this version names its albums only in the title.
            let titles = Set((data["albums"] as? [String: [String]] ?? [:]).values.flatMap { $0 })
            sources = Library.albums().filter { titles.contains($0.title) }.map(\.id)
        }
        guard !sources.isEmpty else { return false }
        await status("Tarkistetaan albumeja…")
        var assets: [PHAsset] = [], names: [String] = [], source: [String: [String]] = [:], seen = Set<String>()
        for id in sources {
            let (title, list) = Library.assets(inAlbum: id)
            for a in list {
                let n = Library.name(of: a)
                source[n, default: []].append(title)
                if seen.insert(n).inserted { assets.append(a); names.append(n) }
            }
        }
        guard !assets.isEmpty else { return false }
        let groups = data["groups"] as? [[String]] ?? []
        var single = data["single"] as? [String] ?? []
        let known = Set(groups.flatMap { $0 } + single)
        let fresh = assets.indices.filter { !known.contains(names[$0]) }
        let (features, tags, caps) = await read(fresh.map { assets[$0] })
        var type = data["type"] as? [String: Any] ?? [:]
        var tagMap = data["tags"] as? [String: Any] ?? [:]
        var cap = data["cap"] as? [String: String] ?? [:]
        var changed = false
        for (k, i) in fresh.enumerated() {
            let n = names[i]
            single.append(n); changed = true
            if let f = features[k] { type[n] = AppModel.type(f) }
            if !tags[k].isEmpty { tagMap[n] = tags[k] }
            if let c = caps[k] { cap[n] = c }
        }
        // Read the captions of the known photos. The fetch got the captions of Photos already, so this is fast.
        // The caption of Photos wins. When Photos has no caption, the caption of the file is used.
        // Thus an empty caption in Photos removes the caption only when the file has no caption too.
        // Photos can give no caption for a photo that it imported without the caption, and then the file has the correct text.
        // The file is read only for a photo that has no caption in Photos but has a caption in the project.
        let isFresh = Set(fresh)
        var captionChanges = 0
        var fileCheck: [Int] = []
        for i in assets.indices where !isFresh.contains(i) {
            let n = names[i]
            if let c = Library.photosCaption(assets[i]) {
                if cap[n] != c { cap[n] = c; captionChanges += 1 }
            } else if cap[n] != nil {
                fileCheck.append(i)
            }
        }
        let fileCaps = await Parallel.map(fileCheck.map { assets[$0] }, width: ProcessInfo.processInfo.activeProcessorCount) { a in
            await Library.fileCaption(a)
        }
        for (k, i) in fileCheck.enumerated() where cap[names[i]] != fileCaps[k] {
            cap[names[i]] = fileCaps[k]; captionChanges += 1
        }
        if captionChanges > 0 { changed = true }
        // Write the counts and the time to the system log. "log show --predicate 'process == \"Kuvalajittelija\"'" shows them.
        NSLog("sync: %d photos, %d new, %d captions changed, %d files read, %.2f s",
              assets.count, fresh.count, captionChanges, fileCheck.count, Date().timeIntervalSince(start))
        let gone = known.subtracting(seen).sorted()
        if gone != (data["gone"] as? [String] ?? []) { changed = true }
        var ids = project.ids
        for (i, a) in assets.enumerated() { ids[names[i]] = a.localIdentifier }
        data["single"] = single.sorted(); data["gone"] = gone
        data["type"] = type; data["tags"] = tagMap; data["cap"] = cap; data["albums"] = source
        data["sources"] = sources; data["synced"] = Date().timeIntervalSince1970
        project.save(data: data, ids: ids)
        return changed
    }

    // MARK: Export

    func exportAlbums() {
        guard !busy, project.exists else { return }
        // End an edit first. The name or the year in the edit then goes to the store.
        window?.makeFirstResponder(window?.contentView)
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            confirmExport(store.sorting.exportPlan())
        }
    }

    func confirmExport(_ list: [ExportItem]) {
        let folder = Library.exportFolder
        let plans = list.map { e in
            Library.Plan(name: e.name, folder: e.decade, ids: e.files.compactMap { project.ids[$0] })
        }.filter { !$0.ids.isEmpty }
        guard !plans.isEmpty else { alert("Ei albumeja", "Projektissa ei ole albumeja, joissa on kuvia."); return }
        let a = NSAlert()
        a.messageText = "Luodaanko \(plans.count) albumia Kuviin?"
        a.informativeText = "Albumit tulevat kansioon ”\(folder)” vuosikymmenten alikansioihin. Kuvat ovat albumissa samassa järjestyksessä kuin aikajanalla. Kansiossa jo olevan nimisen albumin kuvat ja järjestys päivitetään."
        a.addButton(withTitle: "Luo albumit")
        a.addButton(withTitle: "Kumoa")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        status("Luodaan albumeja…")
        Task {
            do {
                let r = try await Library.make(plans, folder: folder)
                var text = "Kansioon ”\(folder)” tuli \(r.made) albumia."
                if !r.updated.isEmpty { text += " \(r.updated.count) albumia oli jo olemassa, ja niiden kuvat ja järjestys päivitettiin." }
                alert("Albumit luotu", text)
            } catch {
                alert("Albumien luonti epäonnistui", error.localizedDescription)
            }
            busy = false; statusText = ""
        }
    }
}

/// The sheet of the import: the user chooses the albums of Photos for a new project.
/// The albums are in groups by their folder. The check box of a folder selects or clears all its albums.
struct ImportSheet: View {
    let albums: [Library.Album]
    let preselected: Set<String>
    /// True when the project has names and changes of the user. Then the import asks again before it starts.
    let replacesWork: Bool
    let onImport: ([Library.Album]) -> Void
    @State private var chosen = Set<String>()
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    /// The folders in the order of the albums. The albums at the top level come first.
    private var folders: [(name: String, albums: [Library.Album])] {
        var order: [String] = [], byFolder: [String: [Library.Album]] = [:]
        for a in albums {
            if byFolder[a.folder] == nil { order.append(a.folder) }
            byFolder[a.folder, default: []].append(a)
        }
        order.sort { $0.isEmpty != $1.isEmpty ? $0.isEmpty : $0.localizedStandardCompare($1) == .orderedAscending }
        return order.map { ($0, byFolder[$0]!) }
    }

    private func isOn(_ id: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(id) }, set: { if $0 { chosen.insert(id) } else { chosen.remove(id) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tuo albumit Kuvista").font(.headline)
            Text("Valitse albumit, joiden kuvat ryhmitellään. Uusi tuonti korvaa nykyisen lajittelun.")
                .fixedSize(horizontal: false, vertical: true)
            if replacesWork {
                Label("Tuonti poistaa nykyiset albumien nimet, vuodet ja siirrot. Kopio nykyisestä lajittelusta tallentuu projektikansion kansioon varmuuskopiot.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            List {
                ForEach(folders, id: \.name) { folder in
                    Section {
                        ForEach(folder.albums, id: \.id) { album in
                            Toggle(isOn: isOn(album.id)) {
                                Text("\(album.title) (\(album.count))").lineLimit(1).truncationMode(.middle)
                            }
                            .padding(.leading, 12)
                        }
                    } header: {
                        Toggle(sources: folder.albums.map { isOn($0.id) }, isOn: \.self) {
                            Text(folder.name.isEmpty ? "Albumit ilman kansiota" : folder.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }
            .toggleStyle(.checkbox)
            .frame(minHeight: 200, idealHeight: 360)
            HStack {
                Button("Valitse kaikki") { chosen = Set(albums.map(\.id)) }
                Button("Ei mitään") { chosen = [] }
                Spacer()
                Button("Kumoa", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Tuo") {
                    if replacesWork { confirming = true } else { onImport(albums.filter { chosen.contains($0.id) }) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 560)
        .onAppear { chosen = preselected.intersection(albums.map(\.id)) }
        .confirmationDialog("Korvataanko nykyinen lajittelu?", isPresented: $confirming) {
            Button("Tuo ja korvaa lajittelu", role: .destructive) { onImport(albums.filter { chosen.contains($0.id) }) }
            Button("Kumoa", role: .cancel) {}
        } message: {
            Text("Albumien nimet, vuodet ja siirrot poistuvat. Kopio nykyisestä lajittelusta tallentuu kansioon varmuuskopiot.")
        }
    }
}

/// Finds simple subject tags of a photo from the Vision scene labels. The view filters the loose photos by them.
nonisolated enum Tags {
    static let table: [(String, [String], Float)] = [
        ("lapset", ["child", "baby"], 0.5),
        ("talvi", ["snow", "frozen", "winter_sport"], 0.3),
        ("juhla", ["wedding", "bouquet", "celebration", "ceremony", "flower_arrangement", "birthday_cake", "christmas_tree", "groom", "bride"], 0.3),
        ("kesa", ["grass", "blue_sky", "forest", "lake", "water_body", "foliage"], 0.4),
        ("vesi", ["water", "lake", "water_body"], 0.4),
        ("sisalla", ["interior_room", "furniture", "table", "fireplace", "curtain", "bookshelf"], 0.4),
        ("elaimet", ["animal", "dog", "horse", "mammal"], 0.3),
        ("autot", ["car", "automobile", "vehicle", "conveyance"], 0.4),
        ("joukko", ["crowd"], 0.4),
    ]

    static func of(_ img: CGImage) async -> [String] {
        var c: [String: Float] = [:]
        for o in (try? await ClassifyImageRequest().perform(on: img)) ?? [] { c[o.identifier] = o.confidence }
        return table.filter { t in t.1.contains { (c[$0] ?? 0) >= t.2 } }.map(\.0)
    }
}
