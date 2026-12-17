import Foundation
import AVFoundation
import Photos
import UIKit

@MainActor
final class PhotoLibraryStore: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var authorizationStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: [PHAsset] = []
    @Published private(set) var userAlbums: [PHAssetCollection] = []
    @Published var selectedAlbumIdentifier: String?
    @Published var selectedFilter: LibraryFilter = .all

    @Published private(set) var deviceBuckets: [DeviceCategoryBucket] = []
    @Published private(set) var isIndexingDevices: Bool = false
    @Published private(set) var deviceIndexProgress: (completed: Int, total: Int) = (0, 0)
    @Published var selectedDeviceName: String?

    private let imageManager = PHCachingImageManager()
    private let thumbnailCache = NSCache<NSString, UIImage>()
    private let deviceIndexer = DeviceCategoryIndexer()
    private var deviceIndexTask: Task<Void, Never>?
    private var fetchResult: PHFetchResult<PHAsset>?

    override init() {
        super.init()
        thumbnailCache.countLimit = 450
        thumbnailCache.totalCostLimit = 64 * 1024 * 1024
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
        case .all, .byDevice:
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
        if selectedFilter == .byDevice {
            if let selectedDeviceName,
               let bucket = deviceBuckets.first(where: { $0.device.displayName == selectedDeviceName }),
               !bucket.assetIDs.isEmpty {
                result = PHAsset.fetchAssets(withLocalIdentifiers: bucket.assetIDs, options: options)
            } else {
                assets = []
                return
            }
        } else if selectedFilter == .importedByApp, let liveTakeCol = PhotoLibrarySaver.findLiveTakeAlbum() {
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

    func startDeviceIndexingIfNeeded(force: Bool = false) {
        if isIndexingDevices && !force { return }
        deviceIndexTask?.cancel()

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetch = PHAsset.fetchAssets(with: options)
        var allAssets: [PHAsset] = []
        allAssets.reserveCapacity(fetch.count)
        fetch.enumerateObjects { asset, _, _ in
            allAssets.append(asset)
        }

        isIndexingDevices = true
        deviceIndexProgress = (0, allAssets.count)

        deviceIndexTask = Task { [weak self] in
            guard let self else { return }
            await self.deviceIndexer.indexAssets(allAssets) { [weak self] buckets, completed, total in
                Task { @MainActor in
                    guard let self else { return }
                    self.deviceBuckets = buckets
                    self.deviceIndexProgress = (completed, total)
                    if completed >= total {
                        self.isIndexingDevices = false
                    }
                    if self.selectedFilter == .byDevice && self.selectedDeviceName != nil {
                        self.reloadAssets()
                    }
                }
            }
            await MainActor.run {
                self.isIndexingDevices = false
            }
        }
    }

    func cachedThumbnail(for assetID: String) -> UIImage? {
        thumbnailCache.object(forKey: assetID as NSString)
    }

    @discardableResult
    func requestThumbnail(for asset: PHAsset, targetSize: CGSize, completion: @escaping (UIImage?) -> Void) -> PHImageRequestID {
        let cacheKey = asset.localIdentifier as NSString
        if let cached = thumbnailCache.object(forKey: cacheKey) {
            completion(cached)
            return PHInvalidImageRequestID
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return imageManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        ) { [weak self] image, info in
            if let image {
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded {
                    let cost = Int(image.size.width * image.size.height * image.scale * 4)
                    self?.thumbnailCache.setObject(image, forKey: cacheKey, cost: max(1, cost))
                }
            }
            completion(image)
        }
    }

    func cancelThumbnailRequest(_ requestID: PHImageRequestID) {
        guard requestID != PHInvalidImageRequestID else { return }
        imageManager.cancelImageRequest(requestID)
    }

    func preheatThumbnails(for assets: [PHAsset], targetSize: CGSize) {
        guard !assets.isEmpty else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        imageManager.startCachingImages(for: assets, targetSize: targetSize, contentMode: .aspectFill, options: options)
    }

    func stopPreheatingThumbnails(for assets: [PHAsset], targetSize: CGSize) {
        guard !assets.isEmpty else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        imageManager.stopCachingImages(for: assets, targetSize: targetSize, contentMode: .aspectFill, options: options)
    }

    func asset(withLocalIdentifier id: String) -> PHAsset? {
        if let hit = assets.first(where: { $0.localIdentifier == id }) {
            return hit
        }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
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
        if asset.mediaType == .video {
            let resources = PHAssetResource.assetResources(for: asset)
            let vidRes = resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .video })
                ?? resources.first
            let filename = vidRes?.originalFilename
            let fileSize = (vidRes?.value(forKey: "fileSize") as? NSNumber)?.int64Value

            let avAsset: AVAsset? = await withCheckedContinuation { continuation in
                let options = PHVideoRequestOptions()
                options.version = .current
                options.deliveryMode = .highQualityFormat
                options.isNetworkAccessAllowed = true
                var resumed = false
                imageManager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: avAsset)
                }
            }

            if let avAsset {
                return await EXIFInspector.inspectVideo(
                    asset: avAsset,
                    resourceFilename: filename,
                    resourceFileSize: fileSize,
                    fallbackDate: asset.creationDate,
                    fallbackLocation: asset.location
                )
            }

            var fallback = EXIFSummary(
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                dateTaken: asset.creationDate,
                latitude: asset.location?.coordinate.latitude,
                longitude: asset.location?.coordinate.longitude,
                altitude: asset.location?.altitude,
                fileSizeBytes: fileSize,
                formatDescription: (filename as NSString?)?.pathExtension.uppercased().isEmpty == false
                    ? (filename as NSString?)?.pathExtension.uppercased()
                    : "VIDEO",
                durationSeconds: asset.duration,
                isVideo: true
            )
            if let filename, filename.uppercased().hasPrefix("DJI_") {
                fallback.make = "DJI"
            }
            return fallback
        }

        return await withCheckedContinuation { continuation in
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

    func loadOriginalDataAndLiveVideo(
        for asset: PHAsset,
        tempDir: URL
    ) async throws -> (imageData: Data, filename: String, pairedVideoURL: URL?) {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let resources = PHAssetResource.assetResources(for: asset)

        let photoResource = resources.first(where: { $0.type == .fullSizePhoto })
            ?? resources.first(where: { $0.type == .photo })

        var imageData: Data?
        var filename = photoResource?.originalFilename ?? "IMG_EDIT.HEIC"

        if let photoResource {
            imageData = try? await requestResourceData(photoResource)
        }

        if imageData == nil {
            imageData = await withCheckedContinuation { continuation in
                let options = PHImageRequestOptions()
                options.version = .current
                options.deliveryMode = .highQualityFormat
                options.isNetworkAccessAllowed = true
                var resumed = false
                PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, dataUTI, _, _ in
                    guard !resumed else { return }
                    resumed = true
                    if let dataUTI, filename.isEmpty {
                        filename = "IMG_EDIT.\(dataUTI)"
                    }
                    continuation.resume(returning: data)
                }
            }
        }

        guard let finalImageData = imageData, !finalImageData.isEmpty else {
            throw HEIFMetadataEditError.invalidImageSource
        }

        var pairedVideoURL: URL?
        if asset.mediaSubtypes.contains(.photoLive) {
            let videoResource = resources.first(where: { $0.type == .fullSizePairedVideo })
                ?? resources.first(where: { $0.type == .pairedVideo })
            if let videoResource {
                let targetMov = tempDir.appendingPathComponent("paired_\(UUID().uuidString).mov")
                try? FileManager.default.removeItem(at: targetMov)
                try await writeResourceData(videoResource, to: targetMov)
                if FileManager.default.fileExists(atPath: targetMov.path) {
                    pairedVideoURL = targetMov
                }
            }
        }

        return (finalImageData, filename, pairedVideoURL)
    }

    private func requestResourceData(_ resource: PHAssetResource) async throws -> Data {
        final class DataAccumulator: @unchecked Sendable {
            private let lock = NSLock()
            var buffer = Data()
            func append(_ chunk: Data) {
                lock.lock()
                buffer.append(chunk)
                lock.unlock()
            }
            func result() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return buffer
            }
        }

        let acc = DataAccumulator()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        return try await withCheckedThrowingContinuation { continuation in
            PHAssetResourceManager.default().requestData(for: resource, options: options) { chunk in
                acc.append(chunk)
            } completionHandler: { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: acc.result())
                }
            }
        }
    }

    private func writeResourceData(_ resource: PHAssetResource, to url: URL) async throws {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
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
