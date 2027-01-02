import Foundation

/// One change that an assistant asks for. A list of changes is one action of the user, so one undo removes all of them.
enum Change: Equatable {
    case rename(album: String, name: String)
    case setYear(album: String, year: String)
    case merge(source: String, target: String, name: String?)
    case move(photos: [String], album: String)
    case newAlbum(photos: [String], name: String)
    case loose(photos: [String])

    /// Reads a change from its JSON form, for example {"op": "rename", "album": "IMG_0012", "name": "Juhannus 1968"}.
    init(json: JSONValue) throws(ChangeError) {
        func text(_ key: String) throws(ChangeError) -> String {
            guard let v = json[key]?.string, !v.trimmingCharacters(in: .whitespaces).isEmpty else { throw .missing(key) }
            return v
        }
        func list(_ key: String) throws(ChangeError) -> [String] {
            guard let v = json[key]?.strings, !v.isEmpty else { throw .missing(key) }
            return v
        }
        switch json["op"]?.string {
        case "rename": self = .rename(album: try text("album"), name: try text("name"))
        case "set_year": self = .setYear(album: try text("album"), year: try text("year"))
        case "merge": self = .merge(source: try text("source"), target: try text("target"), name: json["name"]?.string)
        case "move": self = .move(photos: try list("photos"), album: try text("album"))
        case "new_album": self = .newAlbum(photos: try list("photos"), name: try text("name"))
        case "loose": self = .loose(photos: try list("photos"))
        default: throw .unknownOperation(json["op"]?.string ?? "")
        }
    }
}

enum ChangeError: Error, Equatable, CustomStringConvertible {
    case missing(String)
    case unknownOperation(String)
    case unknownAlbum(String)
    case unknownPhoto(String)
    case badYear(String)

    var description: String {
        switch self {
        case .missing(let k): "The field \"\(k)\" is missing or empty."
        case .unknownOperation(let o): "Unknown op \"\(o)\". Use rename, set_year, merge, move, new_album or loose."
        case .unknownAlbum(let k): "No album has the key \"\(k)\". Use the keys of list_albums."
        case .unknownPhoto(let p): "No photo has the name \"\(p)\"."
        case .badYear(let y): "\"\(y)\" has no possible year. Write for example 1968, 6.1968, 24.6.1968 or n. 1968."
        }
    }
}

extension Store {
    /// The store first checks all changes. When one change is not correct, no change is made.
    /// A new album of an earlier change can be the album of a later change: use the key "new:<name>".
    /// The store can give the album another key. In the later changes, "new:<name>" still means the new album.
    /// Gives the keys of the new albums.
    @discardableResult
    func apply(_ changes: [Change], name: String) throws(ChangeError) -> [String] {
        var keys = Set(sorting.albums.map(\.key))
        let photos = Set(sorting.photos)
        func album(_ k: String) throws(ChangeError) { if !keys.contains(k) { throw .unknownAlbum(k) } }
        func known(_ list: [String]) throws(ChangeError) { for p in list where !photos.contains(p) { throw .unknownPhoto(p) } }
        func requestedKey(_ name: String) -> String { newAlbumPrefix + name.trimmingCharacters(in: .whitespacesAndNewlines) }
        for c in changes {
            switch c {
            case .rename(let a, _): try album(a)
            case .setYear(let a, let y):
                try album(a)
                var probe = AlbumInfo()
                if !probe.setYear(from: y) { throw .badYear(y) }
            case .merge(let s, let t, _): try album(s); try album(t)
            case .move(let p, let a): try known(p); try album(a)
            case .newAlbum(let p, let n): try known(p); keys.insert(requestedKey(n))
            case .loose(let p): try known(p)
            }
        }
        var made: [String] = []
        /// The keys of the new albums, by the keys that the changes use.
        var real: [String: String] = [:]
        func key(_ k: String) -> String { real[k] ?? k }
        undoManager?.beginUndoGrouping()
        for c in changes {
            switch c {
            case .rename(let a, let n): rename(album: key(a), to: n)
            case .setYear(let a, let y): setYear(album: key(a), from: y)
            case .merge(let s, let t, let n): merge(key(s), into: key(t), name: n)
            case .move(let p, let a): add(p, to: key(a))
            case .newAlbum(let p, let n):
                let new = newAlbum(p, name: n)
                real[requestedKey(n)] = new
                made.append(new)
            case .loose(let p): removeFromAlbum(p)
            }
        }
        undoManager?.setActionName(name)
        undoManager?.endUndoGrouping()
        return made
    }
}
