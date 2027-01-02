import AppKit
import Foundation
import ImageIO
import Photos

/// Reads albums and photos from the system Photos library, and makes new albums in it.
/// The functions do not use the main actor, so the import and the sync can call them from other tasks.
nonisolated enum Library {
    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    /// An album of Photos. The folder is the path of its folders, for example "Suku / 1960-luku". An album at the top level has no folder.
    struct Album {
        let id: String; let title: String; let path: String; let count: Int
        var folder: String { path.count > title.count ? String(path.dropLast(title.count + 3)) : "" }
    }

    /// The top folder in Photos for the albums of the export.
    static let exportFolder = "Kuvalajittelija"

    /// True when the album is in the export folder. The import does not show these albums, because they are results of the app.
    static func isExported(_ a: Album) -> Bool {
        a.folder.components(separatedBy: " / ").first?.lowercased() == exportFolder.lowercased()
    }

    static func albums() -> [Album] {
        var out: [Album] = []
        func walk(_ list: PHFetchResult<PHCollection>, _ prefix: String) {
            list.enumerateObjects { c, _, _ in
                if let a = c as? PHAssetCollection {
                    let n = PHAsset.fetchAssets(in: a, options: nil).count
                    let t = a.localizedTitle ?? "Nimetön"
                    out.append(Album(id: a.localIdentifier, title: t, path: prefix + t, count: n))
                } else if let f = c as? PHCollectionList {
                    walk(PHCollection.fetchCollections(in: f, options: nil), prefix + (f.localizedTitle ?? "") + " / ")
                }
            }
        }
        walk(PHCollectionList.fetchTopLevelUserCollections(with: nil), "")
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func assets(inAlbum id: String) -> (String, [PHAsset]) {
        guard let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else { return ("", []) }
        // Fetch the caption of Photos with the photos. This is one fetch, not one fetch for each photo.
        let o = PHFetchOptions()
        o.prefetchAssetExtendedMetadata = true
        let r = PHAsset.fetchAssets(in: a, options: o)
        var out: [PHAsset] = []
        r.enumerateObjects { x, _, _ in if x.mediaType == .image { out.append(x) } }
        return (a.localizedTitle ?? "", out)
    }

    static func asset(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }

    /// The file name of the photo without its extension, for example 2026-12-13-0203. The name is the key of the photo in the project.
    /// The fetch of the album gets the name with the caption, so this reads no resources.
    static func name(of asset: PHAsset) -> String {
        let f = asset.extendedMetadata.originalFilename ?? asset.localIdentifier
        return (f as NSString).deletingPathExtension
    }

    /// Gets an image of the photo with the given longest side.
    /// Photos calls the handler on the main thread. The task waits without a blocked thread.
    static func image(_ asset: PHAsset, size: Int) async -> CGImage? {
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .exact
        o.isNetworkAccessAllowed = true
        let s = CGFloat(size)
        let w = CGFloat(asset.pixelWidth), h = CGFloat(asset.pixelHeight)
        let k = s / max(w, h, 1)
        return await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: w * k, height: h * k), contentMode: .aspectFit, options: o) { img, _ in
                // The high quality mode calls the handler one time only.
                done.resume(returning: img?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            }
        }
    }

    /// The caption of the photo: the caption in Photos, or the caption in the file when Photos has no caption.
    static func caption(_ asset: PHAsset) async -> String? {
        if let c = photosCaption(asset) { return c }
        return await fileCaption(asset)
    }

    /// The caption that Photos shows. It includes the changes that the user made in Photos.
    /// Photos copies the caption of the file at the import, so a photo from Skanneri has the same text here.
    static func photosCaption(_ asset: PHAsset) -> String? {
        let c = (asset.extendedMetadata.caption ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }

    /// Reads the caption from the original file of the photo.
    /// Skanneri writes the caption to the IPTC caption and to the TIFF image description of the file.
    /// The file does not change when the user changes the caption in Photos.
    static func fileCaption(_ asset: PHAsset) async -> String? {
        let o = PHImageRequestOptions()
        o.version = .original
        o.isNetworkAccessAllowed = true
        let data: Data? = await withCheckedContinuation { done in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { d, _, _, _ in done.resume(returning: d) }
        }
        guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let iptc = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let c = (iptc?[kCGImagePropertyIPTCCaptionAbstract] as? String ?? tiff?[kCGImagePropertyTIFFImageDescription] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }

    /// The creation dates in Photos, by the name of the photo. The ids are the Photos ids of the names.
    static func times(_ ids: [String: String]) -> [String: Date] {
        var byId: [String: Date] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: Array(ids.values), options: nil).enumerateObjects { a, _, _ in
            byId[a.localIdentifier] = a.creationDate
        }
        return ids.compactMapValues { byId[$0] }
    }

    /// Writes the creation dates to Photos, by the Photos id of the photo. Gives the number of the changed photos.
    /// All dates go in one change: Photos writes all of them or none. The original files do not change.
    @concurrent static func write(times: [String: Date]) async throws -> Int {
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(withLocalIdentifiers: Array(times.keys), options: nil).enumerateObjects { a, _, _ in
            // Photos stops the app when a change is not permitted for the photo.
            if a.canPerform(.properties) { assets.append(a) }
        }
        let list = assets
        try await PHPhotoLibrary.shared().performChanges {
            for a in list { PHAssetChangeRequest(for: a).creationDate = times[a.localIdentifier] }
        }
        return list.count
    }

    /// The ids of the photos that Photos has now, by the name of the photo.
    static func present(_ ids: [String: String]) -> [String: String] {
        var found = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: Array(ids.values), options: nil).enumerateObjects { a, _, _ in found.insert(a.localIdentifier) }
        return ids.filter { found.contains($0.value) }
    }

    /// The albums in the export folder and in its subfolders. Makes nothing in Photos.
    static func exportedAlbums() -> [ExportedAlbum] {
        guard let root = existingFolder(exportFolder, in: nil) else { return [] }
        return collections(in: root).map { ExportedAlbum(id: $0.album.localIdentifier, name: $0.album.localizedTitle ?? "", folder: $0.folder) }
    }

    /// The albums of a folder and of its subfolders, each with the folder that holds it. An album directly in the folder has an empty folder name.
    private static func collections(in root: PHCollectionList) -> [(album: PHAssetCollection, parent: PHCollectionList, folder: String)] {
        var out: [(album: PHAssetCollection, parent: PHCollectionList, folder: String)] = []
        func walk(_ list: PHCollectionList, _ name: String) {
            PHCollection.fetchCollections(in: list, options: nil).enumerateObjects { c, _, _ in
                if let a = c as? PHAssetCollection { out.append((a, list, name)) }
                if let f = c as? PHCollectionList { walk(f, f.localizedTitle ?? "") }
            }
        }
        walk(root, "")
        return out
    }

    /// Writes the albums of an export plan to subfolders of the export folder. The order of the photos becomes the custom order of the album.
    /// An existing album gets the name, the photos and the subfolder of the plan.
    /// Calls done after each album with its key and its Photos id, so that an error does not lose the ids of the albums before it.
    @concurrent static func write(albums: [ExportPlan.Album], done: @Sendable (_ key: String, _ id: String) -> Void) async throws {
        let root = try await folder(exportFolder, in: nil)
        var existing: [String: (album: PHAssetCollection, parent: PHCollectionList)] = [:]
        for c in collections(in: root) { existing[c.album.localIdentifier] = (c.album, c.parent) }
        var subfolders: [String: PHCollectionList] = [:]
        for plan in albums {
            let target: PHCollectionList
            if let f = subfolders[plan.folder] { target = f } else { target = try await folder(plan.folder, in: root); subfolders[plan.folder] = target }
            var byId: [String: PHAsset] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: plan.photos, options: nil).enumerateObjects { a, _, _ in byId[a.localIdentifier] = a }
            let ordered = plan.photos.compactMap { byId[$0] }
            let old = plan.existing.flatMap { existing[$0] }
            var id = old?.album.localIdentifier
            try await PHPhotoLibrary.shared().performChanges {
                if let (album, parent) = old {
                    let now = PHAsset.fetchAssets(in: album, options: nil)
                    let req = PHAssetCollectionChangeRequest(for: album, assets: now)
                    if album.localizedTitle != plan.name { req?.title = plan.name }
                    req?.removeAssets(now)
                    req?.insertAssets(ordered as NSArray, at: IndexSet(integersIn: 0..<ordered.count))
                    if parent.localIdentifier != target.localIdentifier {
                        PHCollectionListChangeRequest(for: parent)?.removeChildCollections([album] as NSArray)
                        PHCollectionListChangeRequest(for: target)?.addChildCollections([album] as NSArray)
                    }
                } else {
                    let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: plan.name)
                    req.insertAssets(ordered as NSArray, at: IndexSet(integersIn: 0..<ordered.count))
                    id = req.placeholderForCreatedAssetCollection.localIdentifier
                    PHCollectionListChangeRequest(for: target)?.addChildCollections([req.placeholderForCreatedAssetCollection] as NSArray)
                }
            }
            if let id { done(plan.key, id) }
        }
    }

    /// Removes albums of the export folder from Photos. The photos stay in the library.
    /// An album that is not in the export folder now stays.
    @concurrent static func remove(albums ids: Set<String>) async throws {
        guard let root = existingFolder(exportFolder, in: nil) else { return }
        let albums = collections(in: root).map(\.album).filter { ids.contains($0.localIdentifier) }
        guard !albums.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest.deleteAssetCollections(albums as NSArray)
        }
    }

    /// Finds a folder by its name at the top level or in a parent folder.
    private static func existingFolder(_ title: String, in parent: PHCollectionList?) -> PHCollectionList? {
        let list: PHFetchResult<PHCollection> = parent.map { PHCollection.fetchCollections(in: $0, options: nil) }
            ?? PHCollectionList.fetchTopLevelUserCollections(with: nil)
        var found: PHCollectionList?
        list.enumerateObjects { c, _, stop in
            if let f = c as? PHCollectionList, f.localizedTitle == title { found = f; stop.pointee = true }
        }
        return found
    }

    /// Finds a folder by its name at the top level or in a parent folder. Makes the folder when it is not there.
    static func folder(_ title: String, in parent: PHCollectionList?) async throws -> PHCollectionList {
        if let found = existingFolder(title, in: parent) { return found }
        var placeholder: PHObjectPlaceholder?
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: title)
            placeholder = req.placeholderForCreatedCollectionList
            if let parent { PHCollectionListChangeRequest(for: parent)?.addChildCollections([req.placeholderForCreatedCollectionList] as NSArray) }
        }
        if let p = placeholder, let f = PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [p.localIdentifier], options: nil).firstObject { return f }
        throw NSError(domain: "Kuvalajittelija", code: 1, userInfo: [NSLocalizedDescriptionKey: "Kansiota ”\(title)” ei voitu luoda."])
    }

}
