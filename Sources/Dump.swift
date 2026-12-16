import AppKit
import Foundation
import Photos

/// Writes the data for a measure of the grouping, then quits. KL_DUMP=<file> starts it.
/// The file has the features of each photo, the distances of the feature prints and the albums of the user.
/// tools/grouping-eval.py reads the file and compares groupings with the albums of the user.
/// The app must have access to Photos, so start it with open and not from the shell.
extension AppModel {
    func dump(to path: String) {
        let sorting = store.sorting
        let albums: [[String: Any]] = sorting.albums.filter { !$0.photos.isEmpty }.map {
            ["key": $0.key, "name": sorting.name(of: $0.key), "photos": $0.photos]
        }
        let photos = sorting.photos
        let order = sourceOrder()
        guard let truth = try? JSONSerialization.data(withJSONObject: ["albums": albums, "loose": sorting.loose]) else { NSApp.terminate(nil); return }
        Task {
            await writeDump(photos: photos, order: order, truth: truth, to: URL(fileURLWithPath: path))
            NSApp.terminate(nil)
        }
    }

    /// The place of each photo in the source albums of the project, in the order of Photos.
    private func sourceOrder() -> [String: Int] {
        var order: [String: Int] = [:]
        for id in project.data()?["sources"] as? [String] ?? [] {
            for a in Library.assets(inAlbum: id).1 {
                let n = Library.name(of: a)
                if order[n] == nil { order[n] = order.count }
            }
        }
        return order
    }

    @concurrent nonisolated private func writeDump(photos: [String], order: [String: Int], truth: Data, to url: URL) async {
        let ids = project.ids
        let list = photos.compactMap { p in ids[p].flatMap(Library.asset).map { (p, $0) } }
        await status("Luetaan kuvia mittausta varten…")
        let features = await Parallel.map(list.map(\.1), width: ProcessInfo.processInfo.activeProcessorCount) { a -> Features? in
            guard let img = await Library.image(a, size: 512) else { return nil }
            return await Grouping.features(img, pixelWidth: a.pixelWidth, pixelHeight: a.pixelHeight)
        }
        let ok = list.indices.filter { features[$0] != nil }
        let f = ok.map { features[$0]! }
        let n = f.count
        var prints = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        for i in 0..<n {
            for j in (i + 1)..<n {
                let d = ((try? f[i].print.distance(to: f[j].print)) ?? 0).squareRoot()
                prints[i][j] = d; prints[j][i] = d
            }
        }
        let items: [[String: Any]] = ok.enumerated().map { k, i in
            let (name, asset) = list[i], x = f[k]
            var d: [String: Any] = ["name": name, "w": x.widthMM, "h": x.heightMM, "chroma": x.chroma,
                                    "tone": [x.tone.0, x.tone.1, x.tone.2], "corner": x.cornerMM]
            if let o = order[name] { d["order"] = o }
            if let c = asset.creationDate { d["created"] = c.timeIntervalSince1970 }
            return d
        }
        let t = (try? JSONSerialization.jsonObject(with: truth)) ?? [:]
        let all: [String: Any] = ["photos": items, "prints": prints, "truth": t]
        if let d = try? JSONSerialization.data(withJSONObject: all) { try? d.write(to: url) }
    }
}
