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
        let fresh = data.newPhotos(in: scan.library)
        let new = await read(scan.assets(fresh))
        _ = data.merge(scan.library, sources: albums.map(\.id), new: new, known: nil)
        data.title = albums.map(\.title).joined(separator: ", ")
        let ids = (keep ? project.ids : [:]).merging(scan.ids) { $1 }
        let summary = fresh.isEmpty ? "Albumeissa ei ollut uusia kuvia." :
            "Irtokuviin tuli \(fresh.count == 1 ? "1 uusi kuva" : "\(fresh.count) uutta kuvaa"). Voit perua tuonnin komennolla Kumoa (⌘Z)."
        return ImportResult(files: Project.Files(data: data.file, ids: ids), summary: summary)
    }

    /// Reads the print type, the tags and the caption of each photo, by the name of the photo.
    /// A few photos at a time are read, one for each processor core.
    @concurrent nonisolated func read(_ photos: [(name: String, asset: PHAsset)]) async -> [String: PhotoDetails] {
        let all = await Parallel.map(photos.map(\.asset), width: ProcessInfo.processInfo.activeProcessorCount, progress: { done in
            if done % 10 == 0 { await self.status("Luetaan kuvia: \(done) / \(photos.count)") }
        }) { a in
            var details = PhotoDetails()
            if let img = await Library.image(a, size: 512) {
                details.type = await Grouping.features(img, pixelWidth: a.pixelWidth, pixelHeight: a.pixelHeight).map { PrintType($0) }
                details.tags = await Tags.of(img)
            }
            details.caption = await Library.caption(a)
            return details
        }
        return Dictionary(uniqueKeysWithValues: zip(photos.map(\.name), all))
    }

    // MARK: Sync

    /// Reads the albums, the captions and the dates from Photos, and shows the changes.
    func syncStore() async {
        if let r = await readSources(shown: store.sorting.shownYears) { store.take(r.data, ids: r.ids, from: r.base, changed: r.changed) }
        readTimes()
    }

    /// The result of a sync. The base is the photo data that the sync started from.
    nonisolated struct SyncResult: Sendable {
        let base: PhotoData
        let data: PhotoData
        let ids: [String: String]
        let changed: Bool
    }

    /// Reads the source albums again at the start, because the user can change the albums, the captions and the dates in Photos at any time.
    /// The shown years are the years on the time line now. Gives nil when the project has no source albums. Writes nothing.
    @concurrent nonisolated func readSources(shown: [String: Int]) async -> SyncResult? {
        let start = Date()
        guard let base = project.data() else { return nil }
        var sources = base.sources
        if sources.isEmpty {
            // A project from before this version names its albums only in the title.
            let titles = Set(base.albums.values.flatMap { $0 })
            sources = Library.albums().filter { titles.contains($0.title) }.map(\.id)
        }
        guard !sources.isEmpty else { return nil }
        await status("Tarkistetaan albumeja…")
        let scan = SourceScan(albums: sources)
        guard !scan.library.photos.isEmpty else { return nil }
        let fresh = base.newPhotos(in: scan.library), check = base.captionsToCheck(in: scan.library)
        let new = await read(scan.assets(fresh))
        let texts = await Parallel.map(scan.assets(check).map(\.asset), width: ProcessInfo.processInfo.activeProcessorCount) { a in
            await Library.fileCaption(a)
        }
        var known = KnownPhotos(shownYears: shown)
        for (name, text) in zip(check, texts) { known.fileCaptions[name] = text }
        var data = base
        let changed = data.merge(scan.library, sources: sources, new: new, known: known)
        // Write the counts and the time to the system log. "log show --predicate 'process == \"Kuvalajittelija\"'" shows them.
        NSLog("sync: %d photos, %d new, %d files read, %@, %.2f s",
              scan.library.photos.count, fresh.count, check.count, changed ? "changed" : "no change", Date().timeIntervalSince(start))
        return SyncResult(base: base, data: data, ids: project.ids.merging(scan.ids) { $1 }, changed: changed)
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

/// The photos of some source albums of Photos: the plain data for the project, and the assets to read more from.
nonisolated struct SourceScan {
    private(set) var library = LibraryScan()
    /// The assets, by the name of the photo.
    private var assets: [String: PHAsset] = [:]

    init() {}

    init(albums ids: [String]) {
        for id in ids { add(album: id) }
    }

    /// The Photos ids, by the name of the photo.
    var ids: [String: String] { assets.mapValues(\.localIdentifier) }

    func assets(_ names: [String]) -> [(name: String, asset: PHAsset)] { names.compactMap { n in assets[n].map { (n, $0) } } }

    /// Reads the photos of one album. A photo that an earlier album had is not read again.
    mutating func add(album id: String) {
        let (title, list) = Library.assets(inAlbum: id)
        let calendar = Calendar(identifier: .gregorian)
        for a in list {
            let name = Library.name(of: a)
            var photo = LibraryScan.Photo(name: name, id: a.localIdentifier, albums: [title])
            if !library.contains(name) {
                assets[name] = a
                photo.year = a.creationDate.map { calendar.component(.year, from: $0) }
                photo.caption = Library.photosCaption(a)
            }
            library.add(photo)
        }
    }
}

extension PrintType {
    /// The print type from the features of a photo: the sides in whole millimetres, the colour and the corners.
    nonisolated init(_ f: Features) {
        let corner = f.cornerType.map { $0 == 1 ? "pyöreät kulmat" : "suorat kulmat" } ?? ""
        self.init(long: f.widthMM.rounded(), short: f.heightMM.rounded(), colour: f.chroma < 0.02 ? "mustavalkoinen" : "värikuva", corners: corner)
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
