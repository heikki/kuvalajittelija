import AppKit
import Foundation
import Network
import Photos

/// The MCP server of the app. Claude uses it to see the albums and the photos and to change the sorting.
/// The server listens on a Unix socket in the folder of the app while the app runs.
/// Claude starts the app binary with --mcp. That process connects standard input and output to the socket (AssistantBridge).
/// The messages are JSON-RPC 2.0, one message on each line.
/// All changes of one apply_changes call are one action, so one undo removes all of them.
final class AssistantServer {
    nonisolated static var socketURL: URL { Project.root.appendingPathComponent("mcp.sock") }

    let store: Store
    /// Shows the summary of the changes of Claude in the app.
    var onChanges: ((String) -> Void)?
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    init(store: Store) { self.store = store }

    func start() {
        // A test must not take the socket from the installed app.
        guard Project.testFolder == nil else { return }
        let path = Self.socketURL.path
        try? FileManager.default.createDirectory(at: Project.root, withIntermediateDirectories: true)
        unlink(path)
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .unix(path: path)
        guard let l = try? NWListener(using: params) else { return }
        l.newConnectionHandler = { [weak self] c in
            MainActor.assumeIsolated { self?.accept(c) }
        }
        l.start(queue: .main)
        listener = l
        // Remove the socket at the end, so that Claude does not find a socket without an app.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            unlink(path)
        }
    }

    private func accept(_ c: NWConnection) {
        let id = ObjectIdentifier(c)
        connections[id] = c
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: MainActor.assumeIsolated { _ = self?.connections.removeValue(forKey: id) }
            default: break
            }
        }
        c.start(queue: .main)
        receive(c, buffer: Data())
    }

    /// Reads the lines of a connection. Each line is one message.
    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                while let nl = buf.firstIndex(of: 0x0A) {
                    let line = buf[buf.startIndex..<nl]
                    buf = Data(buf[buf.index(after: nl)...])
                    if !line.isEmpty { self.handle(Data(line), on: c) }
                }
                if done || error != nil { c.cancel(); return }
                self.receive(c, buffer: buf)
            }
        }
    }

    private func send(_ message: some Encodable, on c: NWConnection) {
        guard let d = MCP.line(message) else { return }
        c.send(content: d, completion: .idempotent)
    }

    private func handle(_ line: Data, on c: NWConnection) {
        let decoder = JSONDecoder()
        // A notification has no id and gets no answer.
        guard let head = try? decoder.decode(MCP.Head.self, from: line), let id = head.id else { return }
        switch head.method {
        case "initialize":
            let params = (try? decoder.decode(MCP.Request<MCP.InitializeParams>.self, from: line))?.params
            send(MCP.Response(id: id, result: MCP.InitializeResult(
                protocolVersion: params?.protocolVersion ?? "2025-06-18",
                serverInfo: .init(name: "kuvalajittelija", version: "1.0"),
                instructions: AssistantTools.instructions)), on: c)
        case "ping":
            send(MCP.Response(id: id, result: MCP.Empty()), on: c)
        case "tools/list":
            send(MCP.Response(id: id, result: MCP.ToolList(tools: AssistantTools.list)), on: c)
        case "tools/call":
            let call = (try? decoder.decode(MCP.Request<MCP.CallParams>.self, from: line))?.params
            Task { @MainActor in
                let result = await self.call(call?.name ?? "", call?.arguments ?? [:])
                self.send(MCP.Response(id: id, result: result), on: c)
            }
        default:
            send(MCP.ErrorResponse.unknownMethod(head.method, id: id), on: c)
        }
    }

    /// The arguments of the tools. A tool without arguments reads none.
    nonisolated struct LooseArguments: Decodable { let decade: Int? }
    nonisolated struct AlbumArguments: Decodable { let album: String; let offset: Int? }
    nonisolated struct PhotosArguments: Decodable { let photos: [String] }
    nonisolated struct ChangeArguments: Decodable { let changes: [JSONValue]?; let summary: String? }

    /// Runs one tool. Gives the result of tools/call.
    func call(_ name: String, _ args: JSONValue) async -> MCP.ToolResult {
        let tools = AssistantTools(store: store)
        switch name {
        case "list_albums":
            return .text(tools.albumList())
        case "list_loose":
            return .text(tools.looseList(decade: (try? args.decode(LooseArguments.self))?.decade))
        case "show_album":
            guard let a = try? args.decode(AlbumArguments.self), let album = store.sorting.album(a.album) else {
                return .text("No album has this key. Use the keys of list_albums.", error: true)
            }
            let offset = a.offset ?? 0
            return await tools.sheet(Array(album.photos.dropFirst(offset).prefix(ContactSheet.maxPhotos)),
                                     title: "\(store.sorting.name(of: a.album)): photos \(offset + 1)–\(min(album.photos.count, offset + ContactSheet.maxPhotos)) of \(album.photos.count)",
                                     first: offset + 1)
        case "show_photos":
            let photos = ((try? args.decode(PhotosArguments.self))?.photos ?? []).filter { store.sorting.base[$0] != nil }
            guard !photos.isEmpty else { return .text("Give the names of photos of the project.", error: true) }
            return await tools.sheet(Array(photos.prefix(ContactSheet.maxPhotos)), title: "\(photos.count) photos", first: 1)
        case "apply_changes":
            let a = try? args.decode(ChangeArguments.self)
            let summary = a?.summary ?? ""
            do {
                var changes: [Change] = []
                for (i, j) in (a?.changes ?? []).enumerated() {
                    do { changes.append(try Change(json: j)) } catch { return .text("Change \(i + 1): \(error)", error: true) }
                }
                guard !changes.isEmpty else { return .text("Give at least one change.", error: true) }
                let made = try store.apply(changes, name: "Muutokset")
                if !summary.isEmpty { onChanges?(summary) }
                return .text("Done: \(changes.count) changes as one undo step." + (made.isEmpty ? "" : " New album keys: " + made.joined(separator: ", ")))
            } catch {
                return .text("No change was made. \(error)", error: true)
            }
        default:
            return .text("Unknown tool \(name).", error: true)
        }
    }
}

/// The tools of the MCP server and the texts that they give.
struct AssistantTools {
    let store: Store

    static let instructions = """
    Kuvalajittelija sorts scanned paper photos into albums on a time line. The user is Finnish: write album names in Finnish.
    Each album has a key. Photos have names, for example 2026-12-13-0203. Loose photos are in no album.
    Look at the photos with show_album and show_photos before you change anything.
    Send all changes of one task in one apply_changes call, so that the user can undo the task with one undo step.
    A good album name tells the event and the place, for example "Juhannus mökillä" or "Häät Tampereella". Do not put the year in the name.
    """

    static let list: [MCP.Tool] = [
        MCP.Tool(name: "list_albums", description: "Lists the albums: key, name, year, number of photos, print types and captions. Also counts the loose photos by decade.",
                 inputSchema: ["type": "object", "properties": [:]]),
        MCP.Tool(name: "list_loose", description: "Lists the loose photos with the estimated year, the print type and the caption.",
                 inputSchema: ["type": "object", "properties": ["decade": ["type": "integer", "description": "Only this decade, for example 1970."]]]),
        MCP.Tool(name: "show_album", description: "Shows the photos of an album as one numbered contact sheet image, \(ContactSheet.maxPhotos) photos at a time.",
                 inputSchema: ["type": "object", "properties": ["album": ["type": "string"], "offset": ["type": "integer", "description": "The first photo, from 0."]],
                               "required": ["album"]]),
        MCP.Tool(name: "show_photos", description: "Shows the given photos as one numbered contact sheet image, at most \(ContactSheet.maxPhotos) photos.",
                 inputSchema: ["type": "object", "properties": ["photos": ["type": "array", "items": ["type": "string"]]], "required": ["photos"]]),
        MCP.Tool(name: "apply_changes",
                 description: """
                 Makes a list of changes as one action. One undo in the app removes all of them. When one change is not correct, no change is made.
                 Operations: {"op":"rename","album":KEY,"name":TEXT}, {"op":"set_year","album":KEY,"year":"1968" or "24.6.1968" or "n. 1968"},
                 {"op":"merge","source":KEY,"target":KEY,"name":optional TEXT}, {"op":"move","photos":[NAMES],"album":KEY},
                 {"op":"new_album","photos":[NAMES],"name":TEXT} (the later changes of this call use the key "new:" + the name for it; the result gives its final key), {"op":"loose","photos":[NAMES]}.
                 """,
                 inputSchema: ["type": "object", "properties": [
                    "changes": ["type": "array", "items": ["type": "object"]],
                    "summary": ["type": "string", "description": "A short summary in Finnish for the user."],
                 ], "required": ["changes", "summary"]]),
    ]

    func albumList() -> String {
        let s = store.sorting
        var lines: [String] = []
        for a in s.albumsWithPhotos {
            let year = s.yearLabel(of: a.key, photos: a.photos)
            let types = Dictionary(grouping: a.photos.compactMap { s.data.types[$0]?.name }, by: { $0 }).mapValues(\.count)
                .sorted { $0.value > $1.value }.prefix(2).map { "\($0.key) ×\($0.value)" }.joined(separator: "; ")
            let caps = Set(a.photos.compactMap { s.data.captions[$0] }).prefix(3).joined(separator: " | ")
            lines.append("- key \(a.key) · \"\(s.name(of: a.key))\" · \(year.isEstimate ? year.text + " (arvio)" : year.text) · \(photoCount(a.photos.count))"
                         + (types.isEmpty ? "" : " · \(types)") + (caps.isEmpty ? "" : " · kuvatekstit: \(caps)"))
        }
        let byDecade = Dictionary(grouping: s.loose, by: { Sorting.decade(s.estimate($0)) }).mapValues(\.count).sorted { $0.key < $1.key }
        lines.append("Loose photos: " + byDecade.map { "\(decadeTitle($0.key)) \($0.value)" }.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }

    func looseList(decade: Int?) -> String {
        let s = store.sorting
        return s.loose.filter { decade == nil || Sorting.decade(s.estimate($0)) == decade }.map { p in
            "- \(p) · n. \(s.estimate(p)) · \(s.data.types[p]?.name ?? PrintType.unknownName)" + (s.data.captions[p].map { " · \($0)" } ?? "")
        }.joined(separator: "\n")
    }

    /// A contact sheet of the photos and a list of their numbers and names.
    func sheet(_ photos: [String], title: String, first: Int) async -> MCP.ToolResult {
        let s = store.sorting
        let ids = store.project.ids
        var images: [CGImage?] = []
        for p in photos {
            if let id = ids[p], let a = Library.asset(id) { images.append(await Library.image(a, size: ContactSheet.tile)) } else { images.append(nil) }
        }
        let jpeg = ContactSheet.jpeg(images, first: first)
        let list = photos.enumerated().map { i, p in
            "\(first + i). \(p) · \(s.data.types[p]?.name ?? PrintType.unknownName)" + (s.data.captions[p].map { " · \($0)" } ?? "")
        }.joined(separator: "\n")
        return MCP.ToolResult(content: [.text(title + "\n" + list)] + (jpeg.map { [.jpeg($0)] } ?? []))
    }
}
