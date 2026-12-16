import Foundation

/// Joins the nearest groups with average linkage.
/// The grouping of the import and the placement of new photos use it.
nonisolated enum Linkage {
    /// Joins the two nearest groups until the nearest pair is farther apart than the threshold.
    /// Gives the groups of two or more items, largest first, and the items without a group.
    static func groups(distances d: [[Double]], threshold: Double) -> ([[Int]], [Int]) {
        let n = d.count
        var groups: [[Int]] = (0..<n).map { [$0] }
        while true {
            var best = Double.infinity, bi = -1, bj = -1
            for i in 0..<groups.count {
                for j in (i + 1)..<groups.count {
                    var s = 0.0
                    for a in groups[i] { for b in groups[j] { s += d[a][b] } }
                    let avg = s / Double(groups[i].count * groups[j].count)
                    if avg < best { best = avg; bi = i; bj = j }
                }
            }
            if bi < 0 || best > threshold { break }
            groups[bi] += groups[bj]
            groups.remove(at: bj)
        }
        let multi = groups.filter { $0.count > 1 }.sorted { $0.count > $1.count }
        let single = groups.filter { $0.count == 1 }.flatMap { $0 }
        return (multi, single)
    }
}

/// The places of the new photos of an import that keeps the work of the user.
/// The new photos first make groups among themselves.
/// A group then goes into the nearest album when its average distance to the photos of the album is in the threshold.
/// The other groups become new groups, and the other single photos become loose photos.
nonisolated struct ImportMerge: Equatable {
    /// The album key of each new photo that goes into an album.
    var joins: [String: String] = [:]
    /// The new groups, in the order of the photos.
    var groups: [[String]] = []
    /// The new photos without a place.
    var single: [String] = []

    /// Places the new photos. The albums are the albums of the sorting now, as keys and photos.
    /// The distance gives nil when a photo has no features. Such a photo is not compared.
    static func place(fresh: [String], albums: [(key: String, photos: [String])], threshold: Double,
                      distance: (String, String) -> Double?) -> ImportMerge {
        var result = ImportMerge()
        guard !fresh.isEmpty else { return result }
        let d = fresh.map { a in fresh.map { b in a == b ? 0 : distance(a, b) ?? .infinity } }
        let (multi, single) = Linkage.groups(distances: d, threshold: threshold)
        let clusters = multi.map { $0.map { fresh[$0] }.sorted(by: less) } + single.map { [fresh[$0]] }
        for cluster in clusters {
            var best = Double.infinity, key: String?
            for album in albums where !album.photos.isEmpty {
                var s = 0.0, n = 0
                for p in cluster { for q in album.photos { if let x = distance(p, q) { s += x; n += 1 } } }
                guard n > 0 else { continue }
                if s / Double(n) < best { best = s / Double(n); key = album.key }
            }
            if let key, best <= threshold {
                for p in cluster { result.joins[p] = key }
            } else if cluster.count > 1 {
                result.groups.append(cluster)
            } else {
                result.single.append(cluster[0])
            }
        }
        result.groups.sort { less($0[0], $1[0]) }
        result.single.sort(by: less)
        return result
    }

    /// Compares two names by UTF-16 code units, as the sorting of the page does.
    private static func less(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    /// The next free number for a default group name "Ryhmä N".
    static func nextGroupNumber(_ names: [String]) -> Int {
        names.compactMap { n in Project.isDefaultName(n) ? Int(n.dropFirst("Ryhmä ".count)) : nil }.max().map { $0 + 1 } ?? 1
    }
}
