import Foundation

/// The files of one sorting project.
/// The project folder holds:
///   data.json   the photos and the groups that the grouping found.
///   state.json  the changes of the user: the albums, the moves and the years.
///   ids.json    the Photos id of each photo, by the name of the photo.
///   varmuuskopiot/  a copy of the three files before each import.
///   thumbs/, big/  copies of the photos from an older version. The view uses them only when the library does not give a photo.
/// The import and the check of the albums use the project outside the main actor.
/// The lock guards the state and the ids, so the class is safe in all threads.
nonisolated final class Project: @unchecked Sendable {
    let folder: URL
    private var state: [String: [String: Any]] = ["groups": [:], "moves": [:], "years": [:]]
    private var photoIds: [String: String] = [:]
    private let lock = NSLock()

    /// The Photos id of each photo, by the name of the photo.
    var ids: [String: String] { lock.withLock { photoIds } }

    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Kuvalajittelija", isDirectory: true)
    }

    /// The one project of this version. A later version can keep many projects.
    /// KL_PROJECT=<folder> uses another folder. Use it for tests with a copy of the project.
    static func current() -> Project {
        if let path = ProcessInfo.processInfo.environment["KL_PROJECT"] { return Project(folder: URL(fileURLWithPath: path, isDirectory: true)) }
        return Project(folder: root.appendingPathComponent("projekti", isDirectory: true))
    }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: stateURL), let s = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] {
            for (k, v) in s { state[k] = v }
        }
        if let d = try? Data(contentsOf: idsURL), let m = try? JSONSerialization.jsonObject(with: d) as? [String: String] { photoIds = m }
    }

    var dataURL: URL { folder.appendingPathComponent("data.json") }
    var stateURL: URL { folder.appendingPathComponent("state.json") }
    var idsURL: URL { folder.appendingPathComponent("ids.json") }
    var thumbs: URL { folder.appendingPathComponent("thumbs", isDirectory: true) }
    var bigs: URL { folder.appendingPathComponent("big", isDirectory: true) }
    var exists: Bool { FileManager.default.fileExists(atPath: dataURL.path) }

    func thumb(_ name: String) -> URL { thumbs.appendingPathComponent(name + ".jpg") }
    func big(_ name: String) -> URL { bigs.appendingPathComponent(name + ".jpg") }

    /// Keeps one document of state.json. The path is "collection/id".
    func put(path: String, value: Any) {
        let parts = path.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        lock.lock()
        state[parts[0], default: [:]][parts[1]] = value
        let snapshot = state
        lock.unlock()
        write(snapshot, to: stateURL)
    }

    /// Removes one document of state.json. The path is "collection/id".
    func remove(path: String) {
        let parts = path.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        lock.lock()
        state[parts[0]]?[parts[1]] = nil
        let snapshot = state
        lock.unlock()
        write(snapshot, to: stateURL)
    }

    func snapshot() -> [String: [String: Any]] { lock.lock(); defer { lock.unlock() }; return state }

    /// The folder of the copies that an import makes.
    var backups: URL { folder.appendingPathComponent("varmuuskopiot", isDirectory: true) }

    /// True when the project has work of the user that an import removes: a change in state.json,
    /// or a group name that is not a default name "Ryhmä N" of the import.
    var hasUserWork: Bool {
        if lock.withLock({ state.values.contains { !$0.isEmpty } }) { return true }
        let names = data()?["names"] as? [String] ?? []
        return names.contains { !Self.isDefaultName($0) }
    }

    /// True for a default group name of the import, for example "Ryhmä 12".
    static func isDefaultName(_ name: String) -> Bool {
        name.hasPrefix("Ryhmä ") && Int(name.dropFirst("Ryhmä ".count)) != nil
    }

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

    /// Starts a new project from the result of an import. The changes of the old project go away.
    /// The old files go to the backup folder first.
    func reset(data: [String: Any], ids: [String: String]) {
        backUp("ennen-tuontia")
        lock.lock()
        state = ["groups": [:], "moves": [:], "years": [:]]
        photoIds = ids
        let s = state
        lock.unlock()
        write(data, to: dataURL)
        write(ids, to: idsURL)
        write(s, to: stateURL)
    }

    /// Keeps new photo data and keeps the changes of the user.
    func save(data: [String: Any], ids: [String: String]) {
        lock.withLock { photoIds = ids }
        write(data, to: dataURL)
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

    func data() -> [String: Any]? {
        guard let d = try? Data(contentsOf: dataURL) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    func write(_ value: Any, to url: URL) {
        guard let d = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return }
        try? d.write(to: url, options: .atomic)
    }
}
