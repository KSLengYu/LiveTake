import Foundation
import AVFoundation
import ImageIO
import Photos

struct AssetDeviceDescriptor: Sendable {
    let localIdentifier: String
    let make: String?
    let model: String?
    let software: String?
    let lensModel: String?

    init(
        localIdentifier: String,
        make: String? = nil,
        model: String? = nil,
        software: String? = nil,
        lensModel: String? = nil
    ) {
        self.localIdentifier = localIdentifier
        self.make = make
        self.model = model
        self.software = software
        self.lensModel = lensModel
    }
}

struct DeviceCategoryBucket: Identifiable, Hashable, Sendable {
    let id: String
    let device: NormalizedCameraDevice
    let assetIDs: [String]
    let coverAssetID: String?

    var count: Int { assetIDs.count }
}

actor DeviceCategoryIndexer {
    struct CachedRecord: Codable, Sendable {
        let modificationTime: TimeInterval
        let make: String?
        let model: String?
        let software: String?
        let lensModel: String?
    }

    private var cache: [String: CachedRecord] = [:]
    private var hasLoadedCache = false

    private var cacheFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LiveTake", isDirectory: true)
            .appendingPathComponent("device_index_v2.json")
    }

    func loadCacheIfNeeded() {
        guard !hasLoadedCache else { return }
        hasLoadedCache = true
        let legacyURL = cacheFileURL.deletingLastPathComponent().appendingPathComponent("device_index_v1.json")
        try? FileManager.default.removeItem(at: legacyURL)
        guard let data = try? Data(contentsOf: cacheFileURL),
              let decoded = try? JSONDecoder().decode([String: CachedRecord].self, from: data) else {
            return
        }
        cache = decoded
    }

    private func saveCache() {
        let dir = cacheFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: cacheFileURL, options: .atomic)
        }
    }

    static func buildBuckets(from descriptors: [AssetDeviceDescriptor]) -> [DeviceCategoryBucket] {
        var deviceByKey: [String: NormalizedCameraDevice] = [:]
        var idsByKey: [String: [String]] = [:]

        for desc in descriptors {
            let normalized = CameraDeviceCatalog.normalize(
                make: desc.make,
                model: desc.model,
                software: desc.software,
                lensModel: desc.lensModel
            )
            let key = normalized.displayName
            if deviceByKey[key] == nil {
                deviceByKey[key] = normalized
            }
            idsByKey[key, default: []].append(desc.localIdentifier)
        }

        var buckets: [DeviceCategoryBucket] = []
        buckets.reserveCapacity(deviceByKey.count)
        for (key, device) in deviceByKey {
            let ids = idsByKey[key] ?? []
            buckets.append(DeviceCategoryBucket(
                id: key,
                device: device,
                assetIDs: ids,
                coverAssetID: ids.first
            ))
        }

        buckets.sort { lhs, rhs in
            if lhs.device.isUnknown != rhs.device.isUnknown {
                return !lhs.device.isUnknown
            }
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs.device.displayName.localizedStandardCompare(rhs.device.displayName) == .orderedAscending
        }
        return buckets
    }

    static func buildBuckets(assets: [PHAsset], records: [String: CachedRecord]) -> [DeviceCategoryBucket] {
        let descriptors: [AssetDeviceDescriptor] = assets.map { asset in
            let rec = records[asset.localIdentifier]
            return AssetDeviceDescriptor(
                localIdentifier: asset.localIdentifier,
                make: rec?.make,
                model: rec?.model,
                software: rec?.software,
                lensModel: rec?.lensModel
            )
        }
        return buildBuckets(from: descriptors)
    }

    func indexAssets(
        _ assets: [PHAsset],
        progressHandler: @escaping @Sendable ([DeviceCategoryBucket], Int, Int) -> Void
    ) async {
        loadCacheIfNeeded()

        let total = assets.count
        var cachedCount = 0
        var toScan: [PHAsset] = []
        toScan.reserveCapacity(assets.count)

        for asset in assets {
            let modTime = asset.modificationDate?.timeIntervalSince1970 ?? 0
            if let existing = cache[asset.localIdentifier], abs(existing.modificationTime - modTime) < 1.0 {
                cachedCount += 1
            } else {
                toScan.append(asset)
            }
        }

        let initialBuckets = Self.buildBuckets(assets: assets, records: cache)
        progressHandler(initialBuckets, cachedCount, total)

        guard !toScan.isEmpty else {
            return
        }

        var completed = cachedCount
        var index = 0
        let maxConcurrency = 4

        await withTaskGroup(of: (String, CachedRecord).self) { group in
            func enqueueNext() {
                guard index < toScan.count, !Task.isCancelled else { return }
                let asset = toScan[index]
                index += 1
                group.addTask {
                    let modTime = asset.modificationDate?.timeIntervalSince1970 ?? 0
                    let identity = await Self.readCameraIdentity(for: asset)
                    return (
                        asset.localIdentifier,
                        CachedRecord(
                            modificationTime: modTime,
                            make: identity.make,
                            model: identity.model,
                            software: identity.software,
                            lensModel: identity.lensModel
                        )
                    )
                }
            }

            for _ in 0..<min(maxConcurrency, toScan.count) {
                enqueueNext()
            }

            while let (id, record) = await group.next() {
                if Task.isCancelled { break }
                cache[id] = record
                completed += 1

                if completed % 20 == 0 || completed == total {
                    let updated = Self.buildBuckets(assets: assets, records: cache)
                    progressHandler(updated, completed, total)
                }
                enqueueNext()
            }
        }

        if !Task.isCancelled {
            saveCache()
            let finalBuckets = Self.buildBuckets(assets: assets, records: cache)
            progressHandler(finalBuckets, total, total)
        }
    }

    private static func readCameraIdentity(for asset: PHAsset) async -> (make: String?, model: String?, software: String?, lensModel: String?) {
        if asset.mediaType == .video {
            let filename = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .video || $0.type == .fullSizeVideo })?.originalFilename
                ?? PHAssetResource.assetResources(for: asset).first?.originalFilename
            let avAsset = await requestLocalAVAsset(for: asset)
            if let avAsset {
                return await EXIFInspector.extractVideoCameraIdentity(from: avAsset, filename: filename)
            }
            if let filename, filename.uppercased().hasPrefix("DJI_") {
                return ("DJI", nil, nil, nil)
            }
            return (nil, nil, nil, nil)
        } else {
            return await readImageCameraIdentity(for: asset)
        }
    }

    private static func readImageCameraIdentity(for asset: PHAsset) async -> (make: String?, model: String?, software: String?, lensModel: String?) {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = false
            options.isSynchronous = false

            var resumed = false
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                guard !resumed else { return }
                resumed = true
                guard let data,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
                    continuation.resume(returning: (nil, nil, nil, nil))
                    return
                }
                let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
                let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
                let make = tiff[kCGImagePropertyTIFFMake as String] as? String
                let model = tiff[kCGImagePropertyTIFFModel as String] as? String
                let software = tiff[kCGImagePropertyTIFFSoftware as String] as? String
                let lensModel = exif[kCGImagePropertyExifLensModel as String] as? String
                continuation.resume(returning: (make, model, software, lensModel))
            }
        }
    }

    private static func requestLocalAVAsset(for asset: PHAsset) async -> AVAsset? {
        await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.version = .current
            options.deliveryMode = .fastFormat
            options.isNetworkAccessAllowed = false
            var resumed = false
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: avAsset)
            }
        }
    }
}
