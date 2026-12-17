import Foundation
import Photos
import UIKit

@MainActor
final class PhotoLibraryStore: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var authorizationStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: [PHAsset] = []
    @Published private(set) var userAlbums: [PHAssetCollection] = []
    @Published var selectedAlbumIdentifier: String?
    @Published var selectedFilter: LibraryFilter = .all

    private let imageManager = PHCachingImageManager()
    private var fetchResult: PHFetchResult<PHAsset>?

    override init() {
        super.init()
        PHPhotoLibrary.shared().register(self)
        if authorizationStatus == .authorized || authorizationStatus == .limited {
            reloadAssets()
            reloadAlbums()
        }
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func requestAccessAndLoad() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorizationStatus = status
        if status == .authorized || status == .limited {
            reloadAssets()
            reloadAlbums()
        }
    }

    func reloadAlbums() {
        var albums: [PHAssetCollection] = []
        let userCollections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        userCollections.enumerateObjects { col, _, _ in
            if PHAsset.fetchAssets(in: col, options: nil).count > 0 || col.localizedTitle == PhotoLibrarySaver.liveTakeAlbumTitle {
                albums.append(col)
            }
        }
        // Put LiveTake album first if present
        albums.sort { lhs, rhs in
            if lhs.localizedTitle == PhotoLibrarySaver.liveTakeAlbumTitle { return true }
            if rhs.localizedTitle == PhotoLibrarySaver.liveTakeAlbumTitle { return false }
            return (lhs.localizedTitle ?? "") < (rhs.localizedTitle ?? "")
        }
        userAlbums = albums
    }

    func reloadAssets() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        var predicates: [NSPredicate] = []
        switch selectedFilter {
        case .all:
            break
        case .livePhotos:
            predicates.append(NSPredicate(
                format: "(mediaSubtype & %d) != 0",
                PHAssetMediaSubtype.photoLive.rawValue
            ))
        case .videos:
            predicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue))
        case .importedByApp:
            break
        }

        if !predicates.isEmpty {
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        }

        let result: PHFetchResult<PHAsset>
        if selectedFilter == .importedByApp, let liveTakeCol = PhotoLibrarySaver.findLiveTakeAlbum() {
            result = PHAsset.fetchAssets(in: liveTakeCol, options: options)
        } else if let albumID = selectedAlbumIdentifier,
                  let album = userAlbums.first(where: { $0.localIdentifier == albumID }) {
            result = PHAsset.fetchAssets(in: album, options: options)
        } else {
            result = PHAsset.fetchAssets(with: options)
        }

        fetchResult = result
        var list: [PHAsset] = []
        list.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            list.append(asset)
        }
        assets = list
    }

    func asset(withLocalIdentifier id: String) -> PHAsset? {
        if let hit = assets.first(where: { $0.localIdentifier == id }) {
            return hit
        }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    func requestThumbnail(for asset: PHAsset, targetSize: CGSize, completion: @escaping (UIImage?) -> Void) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        imageManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        ) { image, _ in
            completion(image)
        }
    }

    func loadLivePhoto(for asset: PHAsset, targetSize: CGSize) async -> PHLivePhoto? {
        await withCheckedContinuation { continuation in
            let options = PHLivePhotoRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            var resumed = false
            imageManager.requestLivePhoto(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            ) { livePhoto, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded && !resumed {
                    resumed = true
                    continuation.resume(returning: livePhoto)
                }
            }
        }
    }

    func loadFullImage(for asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            var resumed = false
            imageManager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                guard !resumed else { return }
                resumed = true
                if let data {
                    continuation.resume(returning: UIImage(data: data))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    func inspectFullEXIF(for asset: PHAsset) async -> EXIFSummary {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false

            var resumed = false
            imageManager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                guard !resumed else { return }
                resumed = true
                var summary = data.map { EXIFInspector.inspect(data: $0) } ?? EXIFSummary()
                if summary.pixelWidth == nil { summary.pixelWidth = asset.pixelWidth }
                if summary.pixelHeight == nil { summary.pixelHeight = asset.pixelHeight }
                if summary.dateTaken == nil { summary.dateTaken = asset.creationDate }
                if summary.coordinate == nil, let loc = asset.location {
                    summary.latitude = loc.coordinate.latitude
                    summary.longitude = loc.coordinate.longitude
                    summary.altitude = loc.altitude
                }
                continuation.resume(returning: summary)
            }
        }
    }

    func toggleFavorite(_ asset: PHAsset) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetChangeRequest(for: asset)
            req.isFavorite = !asset.isFavorite
        }
    }

    func deleteAsset(_ asset: PHAsset) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }
    }

    func deleteAssets(_ assets: [PHAsset]) async throws {
        guard !assets.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }

    func setFavorite(_ assets: [PHAsset], isFavorite: Bool) async throws {
        guard !assets.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            for asset in assets {
                let req = PHAssetChangeRequest(for: asset)
                req.isFavorite = isFavorite
            }
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            self.authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            self.reloadAlbums()
            self.reloadAssets()
        }
    }
}
