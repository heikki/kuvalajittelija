import Foundation

/// The files of one sorting project.
/// The project folder holds:
///   data.json   the photos, and the groups of an older version.
///   state.json  the changes of the user: the albums, the moves and the years.
///   ids.json    the Photos id of each photo, by the name of the photo.
///   albums.json the Photos id of each album that the app exported, by the key of the album.
///   varmuuskopiot/  a copy of the three files before each import.
///   thumbs/, big/  copies of the photos from an older version. The view uses them only when the library does not give a photo.
/// The import and the check of the albums use the project outside the main actor.
/// The lock guards the state and the ids, so the class is safe in all threads.
nonisolated final class Project: @unchecked Sendable {
    let folder: URL
    private var state: [String: [String: JSONValue]] = ["groups": [:], "moves": [:], "years": [:]]
    private var photoIds: [String: String] = [:]
    private var albumIds: [String: String] = [:]
    private let lock = NSLock()

    var ids: [String: String] { lock.withLock { photoIds } }

    /// The Photos ids of the exported albums, by the key of the album.
    /// They tell what Photos has, so undo and the import do not change them.
    var exportedAlbums: [String: String] { lock.withLock { albumIds } }

    /// Removes the Photos ids of albums that Photos does not have any more.
    func forgetExported(ids: Set<String>) {
        let all = lock.withLock { albumIds = albumIds.filter { !ids.contains($0.value) }; return albumIds }
        write(all, to: albumsURL)
    }

    /// Keeps the Photos id of an album after its export.
    func setExported(album key: String, id: String) {
        let all = lock.withLock { albumIds[key] = id; return albumIds }
        write(all, to: albumsURL)
    }

    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Kuvalajittelija", isDirectory: true)
    }

    /// The folder of a test, or nil for the real project.
    static var testFolder: String? {
        ProcessInfo.processInfo.environment["KL_PROJECT"] ?? Bundle.main.object(forInfoDictionaryKey: "KLProject") as? String
    }

    /// The one project of this version. A later version can keep many projects.
    /// KL_PROJECT=<folder> uses another folder. Use it for tests with a copy of the project.
    /// The test app that build.sh installs names its own folder in its Info.plist.
    static func current() -> Project {
        if let path = testFolder { return Project(folder: URL(fileURLWithPath: path, isDirectory: true)) }
        return Project(folder: root.appendingPathComponent("projekti", isDirectory: true))
    }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: stateURL), let s = try? JSONDecoder().decode([String: [String: JSONValue]].self, from: d) {
            for (k, v) in s { state[k] = v }
        }
        if let d = try? Data(contentsOf: idsURL), let m = try? JSONDecoder().decode([String: String].self, from: d) { photoIds = m }
        if let d = try? Data(contentsOf: albumsURL), let m = try? JSONDecoder().decode([String: String].self, from: d) { albumIds = m }
    }

    var dataURL: URL { folder.appendingPathComponent("data.json") }
    var stateURL: URL { folder.appendingPathComponent("state.json") }
    var idsURL: URL { folder.appendingPathComponent("ids.json") }
    var albumsURL: URL { folder.appendingPathComponent("albums.json") }
    var thumbs: URL { folder.appendingPathComponent("thumbs", isDirectory: true) }
    var bigs: URL { folder.appendingPathComponent("big", isDirectory: true) }
    var exists: Bool { FileManager.default.fileExists(atPath: dataURL.path) }

    func thumb(_ name: String) -> URL { thumbs.appendingPathComponent(name + ".jpg") }
    func big(_ name: String) -> URL { bigs.appendingPathComponent(name + ".jpg") }

    /// One document of state.json: its collection, for example "moves", its id, and its value. A nil value removes the document.
    struct Document {
        let collection: String
        let id: String
        let value: JSONValue?
    }

    /// Keeps or removes some documents of state.json, and writes the file once.
    func set(_ documents: [Document]) {
        guard !documents.isEmpty else { return }
        let snapshot = lock.withLock {
            for d in documents { state[d.collection, default: [:]][d.id] = d.value }
            return state
        }
        write(snapshot, to: stateURL)
    }

    func snapshot() -> [String: [String: JSONValue]] { lock.withLock { state } }

    var backups: URL { folder.appendingPathComponent("varmuuskopiot", isDirectory: true) }

    /// Copies data.json, state.json and ids.json to a new folder in the backup folder.
    /// The name of the folder tells the reason and the time, for example "ennen-tuontia-2026-12-17-0023".
    /// Gives the new folder, or nil when the project has no files.
    @discardableResult
    func backUp(_ reason: String, at date: Date = Date()) -> URL? {
        let files = [dataURL, stateURL, idsURL].filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let to = backups.appendingPathComponent("\(reason)-\(f.string(from: date))", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            for u in files { try FileManager.default.copyItem(at: u, to: to.appendingPathComponent(u.lastPathComponent)) }
        } catch {
            return nil
        }
        return to
    }

    /// Keeps new photo data and keeps the changes of the user.
    func save(data: PhotoData, ids: [String: String]) {
        lock.withLock { photoIds = ids }
        try? data.file?.write(to: dataURL, options: .atomic)
        write(ids, to: idsURL)
    }

    /// The bytes of data.json and the ids. An import that the user undoes writes them back.
    struct Files: Sendable, Equatable {
        var data: Data?
        var ids: [String: String]
    }

    func files() -> Files { Files(data: try? Data(contentsOf: dataURL), ids: ids) }

    /// Writes data.json and ids.json back as they were. Removes data.json when the files had none.
    func restore(_ files: Files) {
        lock.withLock { photoIds = files.ids }
        if let d = files.data { try? d.write(to: dataURL, options: .atomic) } else { try? FileManager.default.removeItem(at: dataURL) }
        write(files.ids, to: idsURL)
    }

    /// The photo data of data.json, or nil when the project has no data.
    func data() -> PhotoData? {
        guard let d = try? Data(contentsOf: dataURL) else { return nil }
        return PhotoData(file: d)
    }

    func write(_ value: some Encodable, to url: URL) {
        try? JSONValue.file(value)?.write(to: url, options: .atomic)
    }
}
