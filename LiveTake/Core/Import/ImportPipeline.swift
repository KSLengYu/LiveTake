import Foundation
import AVFoundation
import CoreLocation

struct DiscoveredImportUnit: Sendable {
    enum Kind: Sendable {
        case appleLivePair(imageURL: URL, videoURL: URL)
        case singleImage(imageURL: URL)
        case singleVideo(videoURL: URL)
    }

    let title: String
    let kind: Kind
    let supplement: EXIFSupplement?
}

enum ImportPipeline {
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "dng", "webp"]
    private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    /// Scans URLs (files, folders, or ZIP archives), pairs Apple Live Photo HEIC+MOV pairs, and matches Takeout JSONs.
    static func discoverUnits(
        from inputURLs: [URL],
        extractionRoot: URL,
        parseTakeoutJSON: Bool
    ) async throws -> (units: [DiscoveredImportUnit], sourceKind: MediaSourceKind) {
        let fm = FileManager.default
        try fm.createDirectory(at: extractionRoot, withIntermediateDirectories: true)
        let stagedRoot = extractionRoot.appendingPathComponent("staged_files", isDirectory: true)
        try fm.createDirectory(at: stagedRoot, withIntermediateDirectories: true)

        var collectedFiles: [URL] = []
        var sawZip = false
        var sawTakeoutJSON = false

        for url in inputURLs {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let ext = url.pathExtension.lowercased()
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                let dirStageRoot = extractionRoot.appendingPathComponent("staged_dir_\(UUID().uuidString)", isDirectory: true)
                try fm.createDirectory(at: dirStageRoot, withIntermediateDirectories: true)
                let stagedFromDir = try stageDirectoryWithCoordinator(url, into: dirStageRoot)
                collectedFiles.append(contentsOf: stagedFromDir)
            } else if ext == "zip" {
                sawZip = true
                let extractDir = extractionRoot.appendingPathComponent("zip_\(UUID().uuidString)")
                let extracted = try ZIPArchiveExtractor.extract(archiveURL: url, to: extractDir)
                collectedFiles.append(contentsOf: extracted)
            } else {
                var destURL = stagedRoot.appendingPathComponent(url.lastPathComponent)
                if fm.fileExists(atPath: destURL.path) {
                    let conflictDir = stagedRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try fm.createDirectory(at: conflictDir, withIntermediateDirectories: true)
                    destURL = conflictDir.appendingPathComponent(url.lastPathComponent)
                }
                try fm.copyItem(at: url, to: destURL)
                collectedFiles.append(destURL)
            }
        }

        // Handle nested ZIPs if any exist inside a selected folder
        var expandedFiles: [URL] = []
        for file in collectedFiles {
            if file.pathExtension.lowercased() == "zip" {
                sawZip = true
                let extractDir = extractionRoot.appendingPathComponent("zip_\(UUID().uuidString)")
                let extracted = try ZIPArchiveExtractor.extract(archiveURL: file, to: extractDir)
                expandedFiles.append(contentsOf: extracted)
            } else {
                expandedFiles.append(file)
            }
        }

        var jsonByDir: [URL: [URL]] = [:]
        var mediaFiles: [URL] = []

        for file in expandedFiles {
            let ext = file.pathExtension.lowercased()
            if ext == "json" {
                sawTakeoutJSON = true
                let dir = file.deletingLastPathComponent()
                jsonByDir[dir, default: []].append(file)
            } else if imageExtensions.contains(ext) || videoExtensions.contains(ext) {
                mediaFiles.append(file)
            }
        }

        let sourceKind: MediaSourceKind = sawTakeoutJSON ? .takeoutZip : (sawZip ? .webZip : .localFiles)

        // Group images and videos by directory + normalized stem to pair Apple Live Photos
        struct StemKey: Hashable {
            let dir: String
            let stem: String
        }

        var imagesByKey: [StemKey: [URL]] = [:]
        var videosByKey: [StemKey: [URL]] = [:]

        for url in mediaFiles {
            let ext = url.pathExtension.lowercased()
            let key = StemKey(
                dir: url.deletingLastPathComponent().path,
                stem: url.deletingPathExtension().lastPathComponent.lowercased()
            )
            if imageExtensions.contains(ext) {
                imagesByKey[key, default: []].append(url)
            } else if videoExtensions.contains(ext) {
                videosByKey[key, default: []].append(url)
            }
        }

        var consumedVideos: Set<URL> = []
        var units: [DiscoveredImportUnit] = []

        for (key, images) in imagesByKey {
            guard let primaryImage = images.first else { continue }
            let supplement = parseTakeoutJSON
                ? TakeoutMetadataParser.findMatchingSidecar(for: primaryImage, jsonFilesByDir: jsonByDir)
                    .flatMap { TakeoutMetadataParser.parseSidecar(at: $0) }
                : nil

            if let candidateVideo = videosByKey[key]?.first,
               await isLivePhotoCompanionVideo(candidateVideo, imageURL: primaryImage) {
                consumedVideos.insert(candidateVideo)
                units.append(DiscoveredImportUnit(
                    title: primaryImage.lastPathComponent,
                    kind: .appleLivePair(imageURL: primaryImage, videoURL: candidateVideo),
                    supplement: supplement
                ))
            } else {
                units.append(DiscoveredImportUnit(
                    title: primaryImage.lastPathComponent,
                    kind: .singleImage(imageURL: primaryImage),
                    supplement: supplement
                ))
            }

            // Any extra images sharing the same stem
            for extraImg in images.dropFirst() {
                units.append(DiscoveredImportUnit(
                    title: extraImg.lastPathComponent,
                    kind: .singleImage(imageURL: extraImg),
                    supplement: supplement
                ))
            }
        }

        for url in mediaFiles where videoExtensions.contains(url.pathExtension.lowercased()) && !consumedVideos.contains(url) {
            let supplement = parseTakeoutJSON
                ? TakeoutMetadataParser.findMatchingSidecar(for: url, jsonFilesByDir: jsonByDir)
                    .flatMap { TakeoutMetadataParser.parseSidecar(at: $0) }
                : nil
            units.append(DiscoveredImportUnit(
                title: url.lastPathComponent,
                kind: .singleVideo(videoURL: url),
                supplement: supplement
            ))
        }

        units.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return (units, sourceKind)
    }

    static func processAndSaveUnit(
        _ unit: DiscoveredImportUnit,
        archiveIntoLiveTakeAlbum: Bool,
        saveToSystemLibrary: Bool,
        workingRoot: URL,
        statusCallback: @escaping @Sendable (MotionFormatDetected, ImportTaskRecord.ImportStatus, Double, String) -> Void
    ) async throws -> (format: MotionFormatDetected, preservedEXIF: Bool, preservedGPS: Bool, savedAsLive: Bool, assetID: String?) {
        let taskWorkDir = workingRoot.appendingPathComponent("job_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: taskWorkDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: taskWorkDir) }

        switch unit.kind {
        case .appleLivePair(let imageURL, let videoURL):
            statusCallback(.appleLivePhoto, .assembling, 0.45, "配对苹果实况图片与视频")
            let imgData = try Data(contentsOf: imageURL)
            let vidData = try Data(contentsOf: videoURL)
            let assembled = try await LivePhotoAssembler.assemble(
                stillImageData: imgData,
                stillFilenameExtension: imageURL.pathExtension,
                videoData: vidData,
                presentationTimestampUs: nil,
                supplement: unit.supplement,
                workingDirectory: taskWorkDir
            )
            var assetID: String?
            if saveToSystemLibrary {
                statusCallback(.appleLivePhoto, .saving, 0.85, "写入系统相册")
                assetID = try await PhotoLibrarySaver.saveLivePhoto(
                    photoURL: assembled.photoURL,
                    videoURL: assembled.videoURL,
                    originalFilename: imageURL.lastPathComponent,
                    creationDate: assembled.exifSummary.dateTaken ?? unit.supplement?.dateTaken,
                    location: assembled.exifSummary.coordinate,
                    archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
                )
            }
            return (.appleLivePhoto, assembled.preservedEXIF, assembled.preservedGPS, true, assetID)

        case .singleImage(let imageURL):
            let imgData = try Data(contentsOf: imageURL)
            if let extracted = AndroidMotionPhotoParser.extract(from: imgData) {
                statusCallback(extracted.format, .assembling, 0.45, "提取内嵌安卓实况视频并封装")
                let assembled = try await LivePhotoAssembler.assemble(
                    stillImageData: extracted.stillImageData,
                    stillFilenameExtension: imageURL.pathExtension,
                    videoData: extracted.videoData,
                    presentationTimestampUs: extracted.presentationTimestampUs,
                    supplement: unit.supplement,
                    workingDirectory: taskWorkDir
                )
                var assetID: String?
                if saveToSystemLibrary {
                    statusCallback(extracted.format, .saving, 0.85, "写入系统相册")
                    assetID = try await PhotoLibrarySaver.saveLivePhoto(
                        photoURL: assembled.photoURL,
                        videoURL: assembled.videoURL,
                        originalFilename: imageURL.lastPathComponent,
                        creationDate: assembled.exifSummary.dateTaken ?? unit.supplement?.dateTaken,
                        location: assembled.exifSummary.coordinate,
                        archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
                    )
                }
                return (extracted.format, assembled.preservedEXIF, assembled.preservedGPS, true, assetID)
            } else {
                statusCallback(.stillPhoto, .assembling, 0.5, "校验并保留原图相机 EXIF")
                let prepared = try LivePhotoAssembler.prepareStillPhoto(
                    stillImageData: imgData,
                    stillFilenameExtension: imageURL.pathExtension,
                    supplement: unit.supplement,
                    workingDirectory: taskWorkDir
                )
                var assetID: String?
                if saveToSystemLibrary {
                    statusCallback(.stillPhoto, .saving, 0.85, "写入系统相册")
                    assetID = try await PhotoLibrarySaver.saveStillPhoto(
                        photoURL: prepared.photoURL,
                        originalFilename: imageURL.lastPathComponent,
                        creationDate: prepared.exifSummary.dateTaken ?? unit.supplement?.dateTaken,
                        location: prepared.exifSummary.coordinate,
                        archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
                    )
                }
                let hasEXIF = prepared.exifSummary.hasCameraExposureInfo || prepared.exifSummary.dateTaken != nil
                return (.stillPhoto, hasEXIF, prepared.exifSummary.coordinate != nil, false, assetID)
            }

        case .singleVideo(let videoURL):
            statusCallback(.standaloneVideo, .saving, 0.7, "写入视频到系统相册")
            var assetID: String?
            if saveToSystemLibrary {
                let loc: CLLocationCoordinate2D? = {
                    if let lat = unit.supplement?.latitude, let lon = unit.supplement?.longitude {
                        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
                    }
                    return nil
                }()
                assetID = try await PhotoLibrarySaver.saveVideo(
                    videoURL: videoURL,
                    originalFilename: videoURL.lastPathComponent,
                    creationDate: unit.supplement?.dateTaken,
                    location: loc,
                    archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
                )
            }
            return (.standaloneVideo, unit.supplement?.dateTaken != nil, unit.supplement?.latitude != nil, false, assetID)
        }
    }

    private static func isLivePhotoCompanionVideo(_ videoURL: URL, imageURL: URL) async -> Bool {
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration) else { return false }
        if duration.seconds > 0 && duration.seconds <= 10.5 {
            return true
        }
        let imgID = EXIFInspector.inspect(url: imageURL).makerAppleContentID
        if let imgID, !imgID.isEmpty,
           let meta = try? await asset.load(.metadata),
           meta.contains(where: { $0.stringValue == imgID }) {
            return true
        }
        return false
    }

    private static func stageDirectoryWithCoordinator(_ directoryURL: URL, into destRoot: URL) throws -> [URL] {
        var coordError: NSError?
        var innerError: Error?
        var copiedFiles: [URL] = []

        NSFileCoordinator().coordinate(readingItemAt: directoryURL, options: [], error: &coordError) { coordinatedDir in
            do {
                let fm = FileManager.default
                let basePath = coordinatedDir.standardizedFileURL.path
                var sourceFiles = enumerateFiles(in: coordinatedDir)
                if sourceFiles.isEmpty,
                   let directContents = try? fm.contentsOfDirectory(
                       at: coordinatedDir,
                       includingPropertiesForKeys: [.isRegularFileKey],
                       options: [.skipsHiddenFiles]
                   ) {
                    sourceFiles = directContents.filter {
                        (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                    }
                }
                for sourceFile in sourceFiles {
                    let fullPath = sourceFile.standardizedFileURL.path
                    var relPath = fullPath.hasPrefix(basePath)
                        ? String(fullPath.dropFirst(basePath.count))
                        : sourceFile.lastPathComponent
                    if relPath.hasPrefix("/") { relPath.removeFirst() }
                    let destURL = destRoot.appendingPathComponent(relPath.isEmpty ? sourceFile.lastPathComponent : relPath)
                    try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: destURL.path) {
                        try fm.removeItem(at: destURL)
                    }
                    try fm.copyItem(at: sourceFile, to: destURL)
                    copiedFiles.append(destURL)
                }
            } catch {
                innerError = error
            }
        }

        if let coordError { throw coordError }
        if let innerError { throw innerError }
        return copiedFiles
    }

    private static func enumerateFiles(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
               values.isRegularFile == true {
                results.append(fileURL)
            }
        }
        return results
    }
}
