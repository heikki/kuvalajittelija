import AppKit
import SwiftUI
import Photos
import UniformTypeIdentifiers
import Vision
import WebKit

@main
final class App: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKURLSchemeHandler {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    var window: NSWindow!
    var web: WKWebView!
    let project = Project.current()
    var busy = false
    lazy var store = Store(project: project)
    lazy var images = PhotoImages(project: project)
    /// The native view. It gives no size to the window: without the size, a change in the page does not measure the whole page again.
    lazy var nativeView: NSHostingView<TimelineView> = {
        let v = NSHostingView(rootView: TimelineView(store: store, images: images))
        v.sizingOptions = []
        return v
    }()
    let nativeItem = NSMenuItem(title: "Natiivinäkymä", action: #selector(toggleNative), keyEquivalent: "1")
    /// True when the window shows the native view. KL_NATIVE=1 starts with it.
    var showsNative = ProcessInfo.processInfo.environment["KL_NATIVE"] != nil || UserDefaults.standard.bool(forKey: "native")
    /// The running measure of KL_PERF.
    var perf: NSObject?

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        let conf = WKWebViewConfiguration()
        conf.setURLSchemeHandler(self, forURLScheme: "kl")
        conf.userContentController.add(self, name: "kl")
        // Write the errors of the page to the standard error, for a check from the command line.
        conf.userContentController.add(self, name: "log")
        conf.userContentController.addUserScript(WKUserScript(source: """
            addEventListener('error', e => webkit.messageHandlers.log.postMessage(e.message + ' ' + e.filename + ':' + e.lineno));
            addEventListener('unhandledrejection', e => webkit.messageHandlers.log.postMessage('rejection ' + e.reason));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: .zero, configuration: conf)
        web.setValue(false, forKey: "drawsBackground")
        web.isInspectable = true
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Kuvalajittelija"
        window.contentView = web
        if showsNative { showNative(true) }
        window.setFrameAutosaveName("main")
        if !window.setFrameUsingName("main") { window.center() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // The measure does not ask for the Photos library. The photos come from the library only when the access is already given.
        if PerfProbe.on {
            web.load(URLRequest(url: URL(string: "kl://app/index.html")!))
            runPerf()
            return
        }
        if let path = ProcessInfo.processInfo.environment["KL_SNAP"] {
            web.load(URLRequest(url: URL(string: "kl://app/index.html")!))
            snap(to: path)
            return
        }
        // Load the page only after the answer about the Photos library, because the page gets the photos from it.
        Task { @MainActor in
            if project.exists { _ = await Library.requestAccess(); images.accessChanged() }
            web.load(URLRequest(url: URL(string: "kl://app/index.html")!))
            if project.exists { await self.startSync() }
        }
    }

    @MainActor func startSync() async {
        guard !busy, await Library.requestAccess() else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let changed = self.runSync()
            DispatchQueue.main.async {
                self.busy = false; self.window.subtitle = ""
                if changed { self.web.reload(); self.store.reload() }
                // Load the photos that did not come at the start.
                self.images.accessChanged()
            }
        }
    }

    /// Writes a picture of the page after some seconds. KL_SNAP=<file> starts it, and KL_JS=<code> runs code first.
    func snap(to path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (Double(ProcessInfo.processInfo.environment["KL_WAIT"] ?? "") ?? 4)) {
            if self.showsNative { self.snapNative(to: path); return }
            let check = ProcessInfo.processInfo.environment["KL_CHECK"] != nil
            let js = check ? "exportPlan()" : ProcessInfo.processInfo.environment["KL_JS"] ?? "document.title"
            self.web.evaluateJavaScript(js) { r, e in
                if check { self.comparePlan(page: r as? String); NSApp.terminate(nil); return }
                FileHandle.standardError.write("js: \(String(describing: r)) \(String(describing: e))\n".data(using: .utf8)!)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                  // KL_JS2=<code> runs after the first code and its animations.
                  self.web.evaluateJavaScript(ProcessInfo.processInfo.environment["KL_JS2"] ?? "0") { r2, _ in
                    if ProcessInfo.processInfo.environment["KL_JS2"] != nil {
                        FileHandle.standardError.write("js2: \(String(describing: r2))\n".data(using: .utf8)!)
                    }
                    self.web.takeSnapshot(with: nil) { img, _ in
                        if let img, let t = img.tiffRepresentation, let b = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
                            try? b.write(to: URL(fileURLWithPath: path))
                        }
                        NSApp.terminate(nil)
                    }
                  }
                }
            }
        }
    }

    /// Writes a picture of the native view. The view gets 2 more seconds for the photos.
    func snapNative(to path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            let v = self.nativeView
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }

    /// Compares the export plan of the page with the plan of the Swift model and writes the differences.
    /// KL_SNAP=<file> KL_CHECK=1 starts it.
    func comparePlan(page: String?) {
        var out = ""
        let mine = sorting().exportPlan()
        if let page, let d = page.data(using: .utf8), let theirs = try? JSONDecoder().decode([ExportItem].self, from: d) {
            if theirs == mine {
                out = "check: same plan, \(mine.count) albums\n"
            } else {
                out = "check: different plans, page \(theirs.count) albums, model \(mine.count) albums\n"
                for i in 0..<max(theirs.count, mine.count) {
                    let a = i < theirs.count ? theirs[i] : nil, b = i < mine.count ? mine[i] : nil
                    if a != b { out += "  \(i) page:  \(String(describing: a))\n  \(i) model: \(String(describing: b))\n" }
                }
            }
        } else {
            out = "check: no plan from the page\n"
        }
        FileHandle.standardError.write(out.data(using: .utf8)!)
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
                         item("Lataa sivu uudelleen", #selector(reload), "r")])
        menu("Muokkaa", [item("Kumoa", Selector(("undo:")), "z"), item("Tee uudelleen", Selector(("redo:")), "z", [.command, .shift]), .separator(),
                         item("Leikkaa", #selector(NSText.cut(_:)), "x"), item("Kopioi", #selector(NSText.copy(_:)), "c"),
                         item("Sijoita", #selector(NSText.paste(_:)), "v"), item("Valitse kaikki", #selector(NSText.selectAll(_:)), "a")])
        nativeItem.target = self
        let bigger = NSMenuItem(title: "Suurenna tekstiä", action: #selector(textBigger), keyEquivalent: "+")
        let smaller = NSMenuItem(title: "Pienennä tekstiä", action: #selector(textSmaller), keyEquivalent: "-")
        let normal = NSMenuItem(title: "Todellinen koko", action: #selector(textNormal), keyEquivalent: "0")
        for i in [bigger, smaller, normal] { i.target = self }
        menu("Näytä", [nativeItem, .separator(), bigger, smaller, normal])
        menu("Ikkuna", [item("Pienennä", #selector(NSWindow.miniaturize(_:)), "m"), item("Sulje", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = main
    }

    @objc func showFolder() { NSWorkspace.shared.open(project.folder) }
    @objc func reload() { web.reload(); store.reload() }

    /// Changes the text size of the native view in steps of 10 %. The view reads the size from the user defaults.
    func scaleText(_ change: Double?) {
        let now = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1
        let next = change.map { min(2, max(0.8, ((now + $0) * 10).rounded() / 10)) } ?? 1
        UserDefaults.standard.set(next, forKey: "textScale")
    }
    @objc func textBigger() { scaleText(0.1) }
    @objc func textSmaller() { scaleText(-0.1) }
    @objc func textNormal() { scaleText(nil) }

    /// Changes the view from the menu. The app keeps the choice for the next start.
    @objc func toggleNative() {
        showNative(!showsNative)
        UserDefaults.standard.set(showsNative, forKey: "native")
    }

    /// Shows the native view or the review page in the window.
    /// The native view reads the project files again, because the page can have changed them.
    func showNative(_ on: Bool) {
        showsNative = on
        nativeItem.state = on ? .on : .off
        if on {
            store.undoManager = window.undoManager
            store.reload()
            window.contentView = nativeView
            // The window gives the focus to its first text field. The search field gets it only from the user.
            DispatchQueue.main.async { self.window.makeFirstResponder(self.nativeView) }
        } else {
            web.reload()
            window.contentView = web
        }
    }

    func status(_ text: String) {
        DispatchQueue.main.async { self.window.subtitle = text }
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
            DispatchQueue.global(qos: .userInitiated).async {
                self.runImport(chosen)
                DispatchQueue.main.async { self.busy = false; self.window.subtitle = ""; self.web.reload(); self.store.reload() }
            }
        }
    }

    func runImport(_ albums: [Library.Album]) {
        var assets: [PHAsset] = []
        var names: [String] = []
        var source: [String: [String]] = [:]
        var captions: [String: String] = [:]
        var seen = Set<String>()
        for album in albums {
            status("Luetaan albumia \(album.title)…")
            let (title, list) = Library.assets(inAlbum: album.id)
            for a in list {
                let n = Library.name(of: a)
                source[n, default: []].append(title)
                if seen.insert(n).inserted { assets.append(a); names.append(n) }
            }
        }
        // The page gets the photos from the library, so the copies of an earlier import are not necessary.
        try? FileManager.default.removeItem(at: project.thumbs)
        try? FileManager.default.removeItem(at: project.bigs)
        let (features, tags, caps) = read(assets, names: names, all: true)
        for (i, c) in caps.enumerated() { if let c { captions[names[i]] = c } }
        status("Ryhmitellään…")
        let ok = features.indices.filter { features[$0] != nil }
        let (groups, single) = Grouping.groups(ok.map { features[$0]! })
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

    static func type(_ f: Features) -> [Any] {
        let corner = f.cornerType.map { $0 == 1 ? "pyöreät kulmat" : "suorat kulmat" } ?? ""
        return [Int(f.widthMM.rounded()), Int(f.heightMM.rounded()), f.chroma < 0.02 ? "mustavalkoinen" : "värikuva", corner]
    }

    /// Reads the features, the tags and the caption of each photo. With images, it also writes the thumbnails.
    func read(_ assets: [PHAsset], names: [String], images: [Bool]? = nil, all: Bool = false) -> ([Features?], [[String]], [String?]) {
        var features = [Features?](repeating: nil, count: assets.count)
        var tags = [[String]](repeating: [], count: assets.count)
        var caps = [String?](repeating: nil, count: assets.count)
        let lock = NSLock()
        var done = 0
        DispatchQueue.concurrentPerform(iterations: assets.count) { i in
            let a = assets[i]
            var f: Features?
            var t: [String] = []
            if all || images?[i] == true, let img = Library.image(a, size: 512) {
                f = Grouping.features(img, pixelWidth: a.pixelWidth, pixelHeight: a.pixelHeight)
                t = Tags.of(img)
            }
            let c = Library.caption(a)
            lock.lock()
            features[i] = f; tags[i] = t; caps[i] = c; done += 1
            let d = done
            lock.unlock()
            if d % 10 == 0 { status("Luetaan kuvia: \(d) / \(assets.count)") }
        }
        return (features, tags, caps)
    }

    // MARK: Sync

    /// Reads the source albums again at the start. Adds the new photos as loose photos, hides the removed photos
    /// and reads the captions of all photos again, because the user can change a caption in Photos at any time.
    /// The changes of the user stay. Gives true when the page must load again.
    func runSync() -> Bool {
        let start = Date()
        guard var data = project.data() else { return false }
        var sources = data["sources"] as? [String] ?? []
        if sources.isEmpty {
            // A project from before this version names its albums only in the title.
            let titles = Set((data["albums"] as? [String: [String]] ?? [:]).values.flatMap { $0 })
            sources = Library.albums().filter { titles.contains($0.title) }.map(\.id)
        }
        guard !sources.isEmpty else { return false }
        status("Tarkistetaan albumeja…")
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
        let (features, tags, caps) = read(fresh.map { assets[$0] }, names: fresh.map { names[$0] }, all: true)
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
        var fileCaps = [String?](repeating: nil, count: fileCheck.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: fileCheck.count) { k in
            let c = Library.fileCaption(assets[fileCheck[k]])
            lock.lock(); fileCaps[k] = c; lock.unlock()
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

    /// The albums and the loose photos from the project files now. The page keeps each change in the files at once.
    func sorting() -> Sorting {
        Sorting(data: PhotoData(json: project.data() ?? [:]), state: UserState(json: project.snapshot()))
    }

    @objc func exportAlbums() {
        guard !busy, project.exists else { return }
        // End an edit on the page first, so that the name or the year in the edit is in the files.
        web.evaluateJavaScript("document.activeElement && document.activeElement.blur()") { _, _ in
            DispatchQueue.main.async { self.confirmExport(self.sorting().exportPlan()) }
        }
    }

    func confirmExport(_ list: [ExportItem]) {
        let folder = "Kuvalajittelija"
        let plans = list.map { e in
            Library.Plan(name: e.name, folder: e.decade, ids: e.files.compactMap { project.ids[$0] })
        }.filter { !$0.ids.isEmpty }
        guard !plans.isEmpty else { alert("Ei albumeja", "Sivulla ei ole albumeja, joissa on kuvia."); return }
        let a = NSAlert()
        a.messageText = "Luodaanko \(plans.count) albumia Kuviin?"
        a.informativeText = "Albumit tulevat kansioon ”\(folder)” vuosikymmenten alikansioihin. Kuvat ovat albumissa sivun järjestyksessä. Kansiossa jo olevan nimisen albumin kuvat ja järjestys päivitetään."
        a.addButton(withTitle: "Luo albumit")
        a.addButton(withTitle: "Kumoa")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        status("Luodaan albumeja…")
        Task {
            do {
                let r = try await Library.make(plans, folder: folder)
                await MainActor.run {
                    var text = "Kansioon ”\(folder)” tuli \(r.made) albumia."
                    if !r.updated.isEmpty { text += " \(r.updated.count) albumia oli jo olemassa, ja niiden kuvat ja järjestys päivitettiin." }
                    self.alert("Albumit luotu", text)
                }
            } catch {
                await MainActor.run { self.alert("Albumien luonti epäonnistui", error.localizedDescription) }
            }
            await MainActor.run { self.busy = false; self.window.subtitle = "" }
        }
    }

    // MARK: Bridge

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "log" { FileHandle.standardError.write("page: \(message.body)\n".data(using: .utf8)!); return }
        guard let m = message.body as? [String: Any], let path = m["put"] as? String, let val = m["val"] else { return }
        project.put(path: path, value: val)
    }

    private var stopped = Set<ObjectIdentifier>()
    /// Gets at most 6 photos at a time. Many requests at once block many threads and some requests fail.
    private let loader = DispatchQueue(label: "loader", qos: .userInitiated, attributes: .concurrent)
    private let slots = DispatchSemaphore(value: 6)
    private let cache: NSCache<NSString, NSData> = { let c = NSCache<NSString, NSData>(); c.totalCostLimit = 300_000_000; return c }()
    private let stopLock = NSLock()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path.removingPercentEncoding ?? url.path
        let id = ObjectIdentifier(task)
        loader.async {
            let data = self.file(path)
            DispatchQueue.main.async {
                self.stopLock.lock()
                let gone = self.stopped.remove(id) != nil
                self.stopLock.unlock()
                if gone { return }
                guard let data else {
                    task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
                    task.didFinish()
                    return
                }
                let type = UTType(filenameExtension: (path as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                headerFields: ["Content-Type": type, "Cache-Control": "no-store"])!)
                task.didReceive(data)
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopLock.lock(); stopped.insert(ObjectIdentifier(task)); stopLock.unlock()
    }

    /// Gives the file of a page path. Makes the large image of a photo at the first request.
    func file(_ path: String) -> Data? {
        let p = path.hasPrefix("/") ? String(path.dropFirst()) : path
        switch p {
        case "data.json": return try? Data(contentsOf: project.dataURL)
        case "state.json":
            return try? JSONSerialization.data(withJSONObject: project.snapshot())
        default: break
        }
        // The page gets the photos from the Photos library. Photos keeps its own small copies, so this is fast.
        // A file in the project folder is used only when the library does not give the photo.
        if p.hasPrefix("thumb/") || p.hasPrefix("big/") {
            let small = p.hasPrefix("thumb/")
            let n = String(p.dropFirst(small ? 6 : 4).dropLast(4))
            let key = p as NSString
            if let d = cache.object(forKey: key) { return d as Data }
            slots.wait()
            defer { slots.signal() }
            if [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)), let id = project.ids[n], let a = Library.asset(id),
               let img = Library.image(a, size: small ? 480 : 2000), let d = Library.jpegData(img, quality: small ? 0.8 : 0.88) {
                cache.setObject(d as NSData, forKey: key, cost: d.count)
                return d
            }
            return try? Data(contentsOf: small ? project.thumb(n) : project.big(n))
        }
        guard let web = Bundle.main.resourceURL?.appendingPathComponent("Web") else { return nil }
        let u = web.appendingPathComponent(p)
        guard u.standardizedFileURL.path.hasPrefix(web.standardizedFileURL.path) else { return nil }
        return try? Data(contentsOf: u)
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Finds simple subject tags of a photo from the Vision scene labels. The page filters the loose photos by them.
enum Tags {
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

    static func of(_ img: CGImage) -> [String] {
        let req = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: img).perform([req])
        var c: [String: Float] = [:]
        for o in req.results ?? [] { c[o.identifier] = o.confidence }
        return table.filter { t in t.1.contains { (c[$0] ?? 0) >= t.2 } }.map(\.0)
    }
}
