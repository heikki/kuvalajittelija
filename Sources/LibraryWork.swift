import AppKit
import Photos
import Vision

/// The work of the app with the Photos library: the import, the sync at the start and the export.
extension AppModel {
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
    var sourceAlbums: Set<String> { Set(project.data()?.sources ?? []) }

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
    /// The import keeps the albums of the user and adds the new photos as loose photos.
    /// With startOver, it makes a new sorting, and all photos are loose photos.
    /// The user can undo the import with one undo step. A copy of the project also goes to the backup folder.
    func finishImport(_ chosen: [Library.Album], startOver: Bool) {
        importChoice = nil
        guard !chosen.isEmpty else { return }
        let keep = project.exists && !startOver
        run { [self] in
            let r = await runImport(chosen, keep: keep)
            guard r.files.data != nil else { alert("Tuonti epäonnistui", "Kuvien tietoja ei voitu tallentaa."); return }
            project.backUp("ennen-tuontia")
            store.replace(with: r.files, state: keep ? store.state : UserState(), name: "Tuonti")
            readTimes()
            if keep { alert("Tuonti valmis", r.summary) }
        }
    }

    /// The result of an import: the new project files and the text for the user.
    struct ImportResult: Sendable {
        var files: Project.Files
        var summary = ""
    }

    /// Reads the chosen albums and adds their new photos as loose photos. The import makes no albums. Only the user makes them.
    /// With keep, the photos and the albums of the project stay. Without it, the project starts again, and all photos are new.
    @concurrent nonisolated func runImport(_ albums: [Library.Album], keep: Bool) async -> ImportResult {
        var scan = SourceScan()
        for album in albums {
            await status("Luetaan albumia \(album.title)…")
            scan.add(album: album.id)
        }
        if !keep {
            // The view gets the photos from the library, so the copies of an earlier import are not necessary.
            try? FileManager.default.removeItem(at: project.thumbs)
            try? FileManager.default.removeItem(at: project.bigs)
        }
        var data = keep ? project.data() ?? PhotoData() : PhotoData()
        var ids = keep ? project.ids : [:]
        for (i, a) in scan.assets.enumerated() { ids[scan.names[i]] = a.localIdentifier }
        // Only the new photos are read. The sync at the start reads the captions of the known photos.
        let known = data.known
        let fresh = scan.assets.indices.filter { !known.contains(scan.names[$0]) }
        let freshNames = fresh.map { scan.names[$0] }
        let info = await read(fresh.map { scan.assets[$0] })
        info.put(into: &data, names: freshNames)
        data.addLoose(freshNames, seen: scan.photos)
        data.title = albums.map(\.title).joined(separator: ", ")
        data.albums = scan.albums
        // The next sync reads the changed dates of the known photos.
        data.readYears(scan.created.filter { !known.contains($0.key) })
        data.sources = albums.map(\.id)
        data.synced = Date().timeIntervalSince1970
        let summary = fresh.isEmpty ? "Albumeissa ei ollut uusia kuvia." :
            "Irtokuviin tuli \(fresh.count == 1 ? "1 uusi kuva" : "\(fresh.count) uutta kuvaa"). Voit perua tuonnin komennolla Kumoa (⌘Z)."
        return ImportResult(files: Project.Files(data: data.file, ids: ids), summary: summary)
    }

    /// Reads the features, the tags and the caption of each photo.
    /// A few photos at a time are read, one for each processor core.
    @concurrent nonisolated func read(_ assets: [PHAsset]) async -> PhotoInfo {
        var info = PhotoInfo(count: assets.count)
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
        for (i, r) in all.enumerated() { (info.features[i], info.tags[i], info.captions[i]) = r }
        return info
    }

    // MARK: Sync

    /// Reads the albums, the captions and the dates from Photos, and shows the changes.
    func syncStore() async {
        let years = store.data.photosYears
        if await runSync(shown: store.sorting.shownYears) { store.reload(photosYearsBefore: years) }
        readTimes()
    }

    /// Reads the source albums again at the start. Adds the new photos as loose photos, hides the removed photos
    /// and reads the captions and the dates of all photos again, because the user can change them in Photos at any time.
    /// The changes of the user stay. The shown years are the years on the time line now. Gives true when the store must read the files again.
    @concurrent nonisolated func runSync(shown: [String: Int]) async -> Bool {
        let start = Date()
        guard var data = project.data() else { return false }
        var sources = data.sources
        if sources.isEmpty {
            // A project from before this version names its albums only in the title.
            let titles = Set(data.albums.values.flatMap { $0 })
            sources = Library.albums().filter { titles.contains($0.title) }.map(\.id)
        }
        guard !sources.isEmpty else { return false }
        await status("Tarkistetaan albumeja…")
        let scan = SourceScan(albums: sources)
        guard !scan.assets.isEmpty else { return false }
        let known = data.known
        let oldGone = data.gone
        let fresh = scan.assets.indices.filter { !known.contains(scan.names[$0]) }
        let freshNames = fresh.map { scan.names[$0] }
        let info = await read(fresh.map { scan.assets[$0] })
        info.put(into: &data, names: freshNames)
        data.addLoose(freshNames, seen: scan.photos)
        var changed = !fresh.isEmpty
        // Read the captions of the known photos. The fetch got the captions of Photos already, so this is fast.
        // The caption of Photos wins. When Photos has no caption, the caption of the file is used.
        // Thus an empty caption in Photos removes the caption only when the file has no caption too.
        // Photos can give no caption for a photo that it imported without the caption, and then the file has the correct text.
        // The file is read only for a photo that has no caption in Photos but has a caption in the project.
        var cap = data.captions
        let isFresh = Set(fresh)
        var captionChanges = 0
        var fileCheck: [Int] = []
        for i in scan.assets.indices where !isFresh.contains(i) {
            let n = scan.names[i]
            if let c = Library.photosCaption(scan.assets[i]) {
                if cap[n] != c { cap[n] = c; captionChanges += 1 }
            } else if cap[n] != nil {
                fileCheck.append(i)
            }
        }
        let fileCaps = await Parallel.map(fileCheck.map { scan.assets[$0] }, width: ProcessInfo.processInfo.activeProcessorCount) { a in
            await Library.fileCaption(a)
        }
        for (k, i) in fileCheck.enumerated() where cap[scan.names[i]] != fileCaps[k] {
            cap[scan.names[i]] = fileCaps[k]; captionChanges += 1
        }
        if captionChanges > 0 { changed = true }
        // Write the counts and the time to the system log. "log show --predicate 'process == \"Kuvalajittelija\"'" shows them.
        NSLog("sync: %d photos, %d new, %d captions changed, %d files read, %.2f s",
              scan.assets.count, fresh.count, captionChanges, fileCheck.count, Date().timeIntervalSince(start))
        if data.gone != oldGone { changed = true }
        // The user can change the date of a photo in Photos at any time.
        let oldYears = (data.firstYears, data.photosYears)
        data.readYears(scan.created, shown: shown)
        if (data.firstYears, data.photosYears) != oldYears { changed = true }
        var ids = project.ids
        for (i, a) in scan.assets.enumerated() { ids[scan.names[i]] = a.localIdentifier }
        data.captions = cap
        data.albums = scan.albums
        data.sources = sources
        data.synced = Date().timeIntervalSince1970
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
            guard await Library.requestAccess() else {
                alert("Ei lupaa Kuviin", "Salli Kuvalajittelijalle pääsy kohdassa Järjestelmäasetukset › Tietosuoja ja turvallisuus › Kuvat.")
                return
            }
            confirmExport(store.sorting.exportPlan(ids: Library.present(project.ids), written: project.exportedAlbums, inPhotos: Library.exportedAlbums()))
        }
    }

    func confirmExport(_ plan: ExportPlan) {
        guard !plan.albums.isEmpty || !plan.removed.isEmpty else { alert("Ei albumeja", "Projektissa ei ole albumeja, joissa on kuvia."); return }
        let updated = plan.albums.filter { $0.existing != nil }.count, new = plan.albums.count - updated
        let a = NSAlert()
        a.messageText = "Viedäänkö Kuviin \(albumCount(plan.albums.count))?"
        a.informativeText = "Uusia on \(new) ja päivitettäviä \(updated). Albumit tulevat kansioon ”\(Library.exportFolder)” vuosikymmenten alikansioihin. Päivitettävä albumi saa aikajanan nimen, kuvat ja järjestyksen. Kuvat, jotka olet itse lisännyt siihen Kuvissa, poistuvat albumista mutta eivät kirjastosta."
        if !plan.removed.isEmpty {
            // The user must see each album that goes away, so the list is complete.
            a.informativeText += "\n\nKuvista poistetaan \(albumCount(plan.removed.count)), koska niitä ei enää ole lajittelijassa: "
                + plan.removed.map(Self.title).joined(separator: ", ") + ". Kuvat jäävät kirjastoon."
        }
        a.addButton(withTitle: "Vie albumit")
        a.addButton(withTitle: "Kumoa")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        run { [self] in
            status("Viedään albumeja…")
            do {
                try await Library.write(albums: plan.albums) { [project] key, id in project.setExported(album: key, id: id) }
                if !plan.removed.isEmpty {
                    let ids = Set(plan.removed.map(\.id))
                    try await Library.remove(albums: ids)
                    project.forgetExported(ids: ids)
                }
                var text = ["Kansiossa ”\(Library.exportFolder)” on nyt \(new) uutta ja \(updated) päivitettyä albumia."]
                if !plan.removed.isEmpty { text.append("Kuvista poistettiin \(albumCount(plan.removed.count)).") }
                if !plan.missing.isEmpty {
                    text.append("Kuvista puuttui \(photoCount(plan.missing.reduce(0) { $0 + $1.count })): "
                        + Self.list(plan.missing.map { "\($0.name) (\($0.count))" }) + ".")
                }
                if !plan.unknown.isEmpty {
                    text.append("Näitä kansion albumeja ei ole lajittelijassa: "
                        + Self.list(plan.unknown.map(Self.title))
                        + ". Ne jäivät ennalleen, ja voit poistaa ne Kuvissa.")
                }
                alert("Albumit viety", text.joined(separator: "\n\n"))
            } catch {
                alert("Albumien vienti epäonnistui", error.localizedDescription)
            }
        }
    }

    private func albumCount(_ n: Int) -> String { n == 1 ? "1 albumi" : "\(n) albumia" }

    private static func title(_ a: ExportedAlbum) -> String { a.folder.isEmpty ? a.name : "\(a.name) (\(a.folder))" }

    /// The first names of a list, and the number of the others.
    private static func list(_ names: [String]) -> String {
        names.prefix(12).joined(separator: ", ") + (names.count > 12 ? " ja \(names.count - 12) muuta" : "")
    }
}

extension AppModel {
    // MARK: Dates

    func readTimes() { photosTimes = Library.times(project.ids) }

    /// The dates of the time line that Photos does not have, also those that only put the photos in the correct order.
    var unwrittenDates: [String: Date] {
        store.sorting.timesToWrite(now: photosTimes, calendar: Calendar(identifier: .gregorian))
    }

    /// Writes the dates of the time line to all photos that have another date in Photos. Asks the user once before the write.
    func writeDates() {
        guard !busy, project.exists else { return }
        // End an edit first. The year in the edit then goes to the store.
        window?.makeFirstResponder(window?.contentView)
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            guard await Library.requestAccess() else {
                alert("Ei lupaa Kuviin", "Salli Kuvalajittelijalle pääsy kohdassa Järjestelmäasetukset › Tietosuoja ja turvallisuus › Kuvat.")
                return
            }
            readTimes()
            let ids = project.ids
            var times: [String: Date] = [:]
            for (photo, time) in unwrittenDates { if let id = ids[photo] { times[id] = time } }
            guard !times.isEmpty else { alert("Ei kirjoitettavaa", "Kuvissa on jo samat päivämäärät kuin aikajanalla."); return }
            let a = NSAlert()
            a.messageText = "Kirjoitetaanko päivämäärä Kuviin: \(photoCount(times.count))?"
            a.informativeText = "Kuvat saavat Kuvissa saman päivämäärän kuin aikajanalla. Pelkästä vuodesta tulee 1.1. ja pelkästä kuukaudesta sen 1. päivä. Kellonajat seuraavat albumien ja kuvien järjestystä. Kirjoitusta ei voi perua."
            a.addButton(withTitle: "Kirjoita")
            a.addButton(withTitle: "Kumoa")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            write(times)
        }
    }

    /// Writes the dates, by the Photos id of the photo. Then reads them back from Photos, so that the time line uses them.
    private func write(_ times: [String: Date]) {
        run { [self] in
            status("Kirjoitetaan päivämääriä…")
            do {
                let written = try await Library.write(times: times)
                await syncStore()
                let missed = times.count - written
                alert("Päivämäärät kirjoitettu", "Uuden päivämäärän sai \(photoCount(written))."
                    + (missed > 0 ? " Kuvat ei anna muuttaa päivämäärää, tai kuvaa ei löydy: \(photoCount(missed))." : ""))
            } catch {
                alert("Päivämäärien kirjoitus epäonnistui", "Yhdenkään kuvan päivämäärä ei muuttunut. \(error.localizedDescription)")
            }
        }
    }
}

/// The photos of some source albums of Photos, each photo once, in the order of the albums.
nonisolated struct SourceScan {
    private(set) var assets: [PHAsset] = []
    /// The names of the photos, in the order of the assets.
    private(set) var names: [String] = []
    /// The titles of the source albums of each photo.
    private(set) var albums: [String: [String]] = [:]
    /// The year of the creation date of each photo.
    private(set) var created: [String: Int] = [:]
    /// The names of all photos.
    private(set) var photos: Set<String> = []

    init() {}

    init(albums ids: [String]) {
        for id in ids { add(album: id) }
    }

    /// Reads the photos of one album. A photo that an earlier album had is not added again.
    mutating func add(album id: String) {
        let (title, list) = Library.assets(inAlbum: id)
        let calendar = Calendar(identifier: .gregorian)
        for a in list {
            let n = Library.name(of: a)
            albums[n, default: []].append(title)
            if photos.insert(n).inserted {
                assets.append(a); names.append(n)
                if let d = a.creationDate { created[n] = calendar.component(.year, from: d) }
            }
        }
    }
}

/// What the app reads from each photo: the features of the print, the topic tags and the caption.
nonisolated struct PhotoInfo: Sendable {
    var features: [Features?]
    var tags: [[String]]
    var captions: [String?]

    init(count: Int) {
        features = Array(repeating: nil, count: count)
        tags = Array(repeating: [], count: count)
        captions = Array(repeating: nil, count: count)
    }

    /// Puts the print type, the tags and the caption of each photo in the photo data of data.json.
    /// The names are the names of the photos, in the order of the info.
    func put(into data: inout PhotoData, names: [String]) {
        var types: [String: PrintType] = [:]
        var tagMap = data.tags
        var captions = data.captions
        for (i, n) in names.enumerated() {
            if let f = features[i] { types[n] = Self.type(f) }
            if !tags[i].isEmpty { tagMap[n] = tags[i] }
            if let c = self.captions[i] { captions[n] = c }
        }
        data.addTypes(types)
        data.tags = tagMap
        data.captions = captions
    }

    /// The print type of a photo: the sides in whole millimetres, the colour and the corners.
    static func type(_ f: Features) -> PrintType {
        let corner = f.cornerType.map { $0 == 1 ? "pyöreät kulmat" : "suorat kulmat" } ?? ""
        return PrintType(long: f.widthMM.rounded(), short: f.heightMM.rounded(), colour: f.chroma < 0.02 ? "mustavalkoinen" : "värikuva", corners: corner)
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
