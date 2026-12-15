import AppKit
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// Reads albums and photos from the system Photos library, and makes new albums in it.
enum Library {
    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    /// An album that the user made, with its folder path, for example "Skannaukset / Albumi 4".
    struct Album { let id: String; let title: String; let path: String; let count: Int }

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
        let r = PHAsset.fetchAssets(in: a, options: nil)
        var out: [PHAsset] = []
        r.enumerateObjects { x, _, _ in if x.mediaType == .image { out.append(x) } }
        return (a.localizedTitle ?? "", out)
    }

    static func asset(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }

    /// The file name of the photo without its extension, for example 2026-12-13-0203.
    static func name(of asset: PHAsset) -> String {
        let f = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? asset.localIdentifier
        return (f as NSString).deletingPathExtension
    }

    /// Gets an image of the photo with the given longest side. Waits for the result.
    static func image(_ asset: PHAsset, size: Int) -> CGImage? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .exact
        o.isNetworkAccessAllowed = true
        var out: CGImage?
        let s = CGFloat(size)
        let w = CGFloat(asset.pixelWidth), h = CGFloat(asset.pixelHeight)
        let k = s / max(w, h, 1)
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: w * k, height: h * k), contentMode: .aspectFit, options: o) { img, _ in
            out = img?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return out
    }

    static func jpegData(_ img: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }

    /// Reads the caption from the original file of the photo.
    /// Skanneri writes the caption to the IPTC caption and to the TIFF image description of the file.
    /// PhotoKit does not give a caption that the user typed later in Photos.
    static func caption(_ asset: PHAsset) -> String? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.version = .original
        o.isNetworkAccessAllowed = true
        var data: Data?
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { d, _, _, _ in data = d }
        guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let iptc = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let c = (iptc?[kCGImagePropertyIPTCCaptionAbstract] as? String ?? tiff?[kCGImagePropertyTIFFImageDescription] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }

    /// One album to make: its name and its photos in order.
    struct Plan { let name: String; let ids: [String] }

    /// Makes the albums in a folder of the library. Puts the photos in the given order as the custom order of the album.
    /// An album with the same name in the folder gets the new photos and the new order. The app made it at an earlier export.
    static func make(_ plans: [Plan], folder title: String) async throws -> (made: Int, updated: [String]) {
        var folder = findFolder(title)
        if folder == nil {
            var placeholder: PHObjectPlaceholder?
            try await PHPhotoLibrary.shared().performChanges {
                placeholder = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: title).placeholderForCreatedCollectionList
            }
            if let p = placeholder { folder = PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [p.localIdentifier], options: nil).firstObject }
        }
        guard let folder else { throw NSError(domain: "Kuvalajittelija", code: 1, userInfo: [NSLocalizedDescriptionKey: "Kansiota ”\(title)” ei voitu luoda."]) }
        var existing: [String: PHAssetCollection] = [:]
        PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, _ in
            if let a = c as? PHAssetCollection, let t = a.localizedTitle, existing[t] == nil { existing[t] = a }
        }
        var made = 0, updated: [String] = [], done = Set<String>()
        for plan in plans {
            // Two albums with one name go into one album.
            if !done.insert(plan.name).inserted { continue }
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: plan.ids, options: nil)
            var byId: [String: PHAsset] = [:]
            assets.enumerateObjects { a, _, _ in byId[a.localIdentifier] = a }
            let ordered = plan.ids.compactMap { byId[$0] }
            try await PHPhotoLibrary.shared().performChanges {
                if let album = existing[plan.name] {
                    let now = PHAsset.fetchAssets(in: album, options: nil)
                    let req = PHAssetCollectionChangeRequest(for: album, assets: now)
                    req?.removeAssets(now)
                    req?.insertAssets(ordered as NSArray, at: IndexSet(integersIn: 0..<ordered.count))
                } else {
                    let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: plan.name)
                    req.insertAssets(ordered as NSArray, at: IndexSet(integersIn: 0..<ordered.count))
                    PHCollectionListChangeRequest(for: folder)?.addChildCollections([req.placeholderForCreatedAssetCollection] as NSArray)
                }
            }
            if existing[plan.name] != nil { updated.append(plan.name) } else { made += 1 }
        }
        return (made, updated)
    }

    static func findFolder(_ title: String) -> PHCollectionList? {
        var found: PHCollectionList?
        PHCollectionList.fetchTopLevelUserCollections(with: nil).enumerateObjects { c, _, stop in
            if let f = c as? PHCollectionList, f.localizedTitle == title { found = f; stop.pointee = true }
        }
        return found
    }
}
