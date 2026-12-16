import AppKit
import SwiftUI
import Photos
import Vision

@main
final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    var window: NSWindow!
    let project = Project.current()
    var busy = false
    lazy var store = Store(project: project)
    lazy var images = PhotoImages(project: project)
    /// The time line in the window. It gives no size to the window: without the size, a change in the view does not measure the whole view again.
    lazy var nativeView: TimelineHost = {
        let v = TimelineHost(rootView: TimelineView(store: store, images: images))
        v.sizingOptions = []
        return v
    }()
    let looseItem = NSMenuItem(title: "Irtokuvat", action: #selector(toggleLoose), keyEquivalent: "s")
    /// The running measure of KL_PERF.
    var perf: NSObject?

    func applicationDidFinishLaunching(_ note: Notification) {
        // Remove the settings of old versions: the basket and the choice between the web page and the native view.
        UserDefaults.standard.removeObject(forKey: "basket")
        UserDefaults.standard.removeObject(forKey: "view")
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Kuvalajittelija"
        window.contentView = nativeView
        store.undoManager = window.undoManager
        window.setFrameAutosaveName("main")
        if !window.setFrameUsingName("main") { window.center() }
        window.makeKeyAndOrderFront(nil)
        // The window gives the focus to its first text field. The search field gets it only from the user.
        Task { window.makeFirstResponder(nativeView) }
        NSApp.activate()
        // The measure and the picture do not ask for the Photos library. The photos come from the library only when the access is already given.
        if PerfProbe.on { runPerf(); return }
        if let path = ProcessInfo.processInfo.environment["KL_SNAP"] { snap(to: path); return }
        Task { @MainActor in
            if project.exists { _ = await Library.requestAccess(); images.accessChanged() }
            if project.exists { await self.startSync() }
        }
    }

    @MainActor func startSync() async {
        guard !busy, await Library.requestAccess() else { return }
        busy = true
        let changed = await runSync()
        busy = false; window.subtitle = ""
        if changed { store.reload() }
        // Load the photos that did not come at the start.
        images.accessChanged()
    }

    /// Writes a picture of the window and quits. KL_SNAP=<file> starts it. KL_WAIT=<seconds> sets the wait (default 6).
    func snap(to path: String) {
        let wait = Double(ProcessInfo.processInfo.environment["KL_WAIT"] ?? "") ?? 6
        Task {
            try? await Task.sleep(for: .seconds(wait))
            let v = nativeView
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    // MARK: Menus

    func buildMenu() {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            top.submenu = m
            main.addItem(top)
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            return i
        }
        menu("Kuvalajittelija", [item("Kätke Kuvalajittelija", #selector(NSApplication.hide(_:)), "h"), .separator(),
                                 item("Lopeta Kuvalajittelija", #selector(NSApplication.terminate(_:)), "q")])
        menu("Arkisto", [item("Tuo albumit Kuvista…", #selector(importAlbums), "i"),
                         item("Luo albumit Kuviin…", #selector(exportAlbums), "e"), .separator(),
                         item("Näytä projektikansio", #selector(showFolder)),
                         item("Lue projekti uudelleen", #selector(reload), "r")])
        menu("Muokkaa", [item("Kumoa", Selector(("undo:")), "z"), item("Tee uudelleen", Selector(("redo:")), "z", [.command, .shift]), .separator(),
                         item("Leikkaa", #selector(NSText.cut(_:)), "x"), item("Kopioi", #selector(NSText.copy(_:)), "c"),
                         item("Sijoita", #selector(NSText.paste(_:)), "v"), item("Valitse kaikki", #selector(NSText.selectAll(_:)), "a")])
        let bigger = NSMenuItem(title: "Suurenna tekstiä", action: #selector(textBigger), keyEquivalent: "+")
        let smaller = NSMenuItem(title: "Pienennä tekstiä", action: #selector(textSmaller), keyEquivalent: "-")
        let normal = NSMenuItem(title: "Todellinen koko", action: #selector(textNormal), keyEquivalent: "0")
        for i in [bigger, smaller, normal] { i.target = self }
        looseItem.target = self
        looseItem.keyEquivalentModifierMask = [.command, .control]
        menu("Näytä", [looseItem, .separator(), bigger, smaller, normal])
        menu("Ikkuna", [item("Pienennä", #selector(NSWindow.miniaturize(_:)), "m"), item("Sulje", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = main
    }

    @objc func showFolder() { NSWorkspace.shared.open(project.folder) }
    @objc func reload() { store.reload() }

    /// Changes the text size of the view in steps of 10 %. The view reads the size from the user defaults.
    func scaleText(_ change: Double?) {
        let now = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1
        let next = change.map { min(2, max(0.8, ((now + $0) * 10).rounded() / 10)) } ?? 1
        UserDefaults.standard.set(next, forKey: "textScale")
    }
    @objc func textBigger() { scaleText(0.1) }
    @objc func textSmaller() { scaleText(-0.1) }
    @objc func textNormal() { scaleText(nil) }

    /// Opens or minimizes the side bar of the loose photos. The view reads the state from the user defaults.
    @objc func toggleLoose() {
        let key = LooseSidebar.openKey
        let open = UserDefaults.standard.object(forKey: key) as? Bool ?? true
        UserDefaults.standard.set(!open, forKey: key)
    }

    /// Shows the state of the side bar item.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item === looseItem {
            item.state = UserDefaults.standard.object(forKey: LooseSidebar.openKey) as? Bool ?? true ? .on : .off
        }
        return true
    }

    func status(_ text: String) {
        window.subtitle = text
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Import

    @objc func importAlbums() {
        guard !busy else { return }
        Task { @MainActor in
            guard await Library.requestAccess() else {
                alert("Ei lupaa Kuviin", "Salli Kuvalajittelijalle pääsy kohdassa Järjestelmäasetukset › Tietosuoja ja turvallisuus › Kuvat.")
                return
            }
            let albums = Library.albums().filter { $0.count > 0 }
            guard !albums.isEmpty else { alert("Ei albumeja", "Kuvakirjastossa ei ole albumeja."); return }
            let a = NSAlert()
            a.messageText = "Tuo albumit Kuvista"
            a.informativeText = "Valitse albumit, joiden kuvat ryhmitellään. Uusi tuonti korvaa nykyisen lajittelun."
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            let boxes = albums.map { NSButton(checkboxWithTitle: "\($0.path) (\($0.count))", target: nil, action: nil) }
            boxes.forEach(stack.addArrangedSubview)
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: min(360, CGFloat(albums.count) * 22 + 8)))
            scroll.hasVerticalScroller = true
            stack.frame = NSRect(x: 0, y: 0, width: 400, height: CGFloat(albums.count) * 22)
            let doc = FlippedView(frame: stack.frame)
            doc.addSubview(stack)
            scroll.documentView = doc
            a.accessoryView = scroll
            a.addButton(withTitle: "Tuo")
            a.addButton(withTitle: "Kumoa")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            let chosen = zip(albums, boxes).filter { $0.1.state == .on }.map { $0.0 }
            guard !chosen.isEmpty else { return }
            busy = true
            await runImport(chosen)
            busy = false; window.subtitle = ""; store.reload()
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
            type[names[i]] = App.type(features[i]!)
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
            if let f = features[k] { type[n] = App.type(f) }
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

    @objc func exportAlbums() {
        guard !busy, project.exists else { return }
        // End an edit first. The name or the year in the edit then goes to the store.
        window.makeFirstResponder(nativeView)
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            confirmExport(store.sorting.exportPlan())
        }
    }

    func confirmExport(_ list: [ExportItem]) {
        let folder = "Kuvalajittelija"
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
            busy = false; window.subtitle = ""
        }
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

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
