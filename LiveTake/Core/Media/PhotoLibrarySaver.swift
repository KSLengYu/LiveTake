import Foundation
import Photos
import CoreLocation

enum PhotoLibrarySaveError: LocalizedError {
    case permissionDenied
    case creationFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得系统相册写入权限，请在系统设置中允许 LiveTake 访问照片"
        case .creationFailed(let msg):
            return "写入系统相册失败：\(msg)"
        }
    }
}

enum PhotoLibrarySaver {
    static let liveTakeAlbumTitle = "LiveTake"

    static func ensureAddAuthorization() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .authorized || status == .limited {
            return true
        }
        let addOnly = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if addOnly == .authorized {
            return true
        }
        let requested = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if requested == .authorized || requested == .limited {
            return true
        }
        let addRequested = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return addRequested == .authorized
    }

    static func saveLivePhoto(
        photoURL: URL,
        videoURL: URL,
        originalFilename: String,
        creationDate: Date?,
        location: CLLocationCoordinate2D?,
        archiveIntoLiveTakeAlbum: Bool
    ) async throws -> String {
        guard await ensureAddAuthorization() else {
            throw PhotoLibrarySaveError.permissionDenied
        }

        let targetAlbum = archiveIntoLiveTakeAlbum ? try await findOrCreateLiveTakeAlbum() : nil
        var createdLocalID: String?

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let creationDate {
                request.creationDate = creationDate
            }
            if let location {
                request.location = CLLocation(latitude: location.latitude, longitude: location.longitude)
            }

            let photoOptions = PHAssetResourceCreationOptions()
            photoOptions.originalFilename = originalFilename
            request.addResource(with: .photo, fileURL: photoURL, options: photoOptions)

            let videoOptions = PHAssetResourceCreationOptions()
            let stem = (originalFilename as NSString).deletingPathExtension
            videoOptions.originalFilename = "\(stem).MOV"
            request.addResource(with: .pairedVideo, fileURL: videoURL, options: videoOptions)

            if let placeholder = request.placeholderForCreatedAsset {
                createdLocalID = placeholder.localIdentifier
                if let targetAlbum,
                   let albumChange = PHAssetCollectionChangeRequest(for: targetAlbum) {
                    albumChange.addAssets([placeholder] as NSArray)
                }
            }
        }

        guard let createdLocalID else {
            throw PhotoLibrarySaveError.creationFailed("未返回相册资产标识")
        }
        return createdLocalID
    }

    static func saveStillPhoto(
        photoURL: URL,
        originalFilename: String,
        creationDate: Date?,
        location: CLLocationCoordinate2D?,
        archiveIntoLiveTakeAlbum: Bool
    ) async throws -> String {
        guard await ensureAddAuthorization() else {
            throw PhotoLibrarySaveError.permissionDenied
        }

        let targetAlbum = archiveIntoLiveTakeAlbum ? try await findOrCreateLiveTakeAlbum() : nil
        var createdLocalID: String?

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let creationDate {
                request.creationDate = creationDate
            }
            if let location {
                request.location = CLLocation(latitude: location.latitude, longitude: location.longitude)
            }

            let options = PHAssetResourceCreationOptions()
            options.originalFilename = originalFilename
            request.addResource(with: .photo, fileURL: photoURL, options: options)

            if let placeholder = request.placeholderForCreatedAsset {
                createdLocalID = placeholder.localIdentifier
                if let targetAlbum,
                   let albumChange = PHAssetCollectionChangeRequest(for: targetAlbum) {
                    albumChange.addAssets([placeholder] as NSArray)
                }
            }
        }

        guard let createdLocalID else {
            throw PhotoLibrarySaveError.creationFailed("未返回相册资产标识")
        }
        return createdLocalID
    }

    static func saveVideo(
        videoURL: URL,
        originalFilename: String,
        creationDate: Date?,
        location: CLLocationCoordinate2D?,
        archiveIntoLiveTakeAlbum: Bool
    ) async throws -> String {
        guard await ensureAddAuthorization() else {
            throw PhotoLibrarySaveError.permissionDenied
        }

        let targetAlbum = archiveIntoLiveTakeAlbum ? try await findOrCreateLiveTakeAlbum() : nil
        var createdLocalID: String?

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let creationDate {
                request.creationDate = creationDate
            }
            if let location {
                request.location = CLLocation(latitude: location.latitude, longitude: location.longitude)
            }

            let options = PHAssetResourceCreationOptions()
            options.originalFilename = originalFilename
            request.addResource(with: .video, fileURL: videoURL, options: options)

            if let placeholder = request.placeholderForCreatedAsset {
                createdLocalID = placeholder.localIdentifier
                if let targetAlbum,
                   let albumChange = PHAssetCollectionChangeRequest(for: targetAlbum) {
                    albumChange.addAssets([placeholder] as NSArray)
                }
            }
        }

        guard let createdLocalID else {
            throw PhotoLibrarySaveError.creationFailed("未返回视频资产标识")
        }
        return createdLocalID
    }

    static func findLiveTakeAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", liveTakeAlbumTitle)
        let result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options)
        return result.firstObject
    }

    private static func findOrCreateLiveTakeAlbum() async throws -> PHAssetCollection? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            // In addOnly mode we cannot query albums safely without readWrite
            return nil
        }
        if let existing = findLiveTakeAlbum() {
            return existing
        }

        var localID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: liveTakeAlbumTitle)
            localID = req.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let localID else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [localID], options: nil).firstObject
    }
}
