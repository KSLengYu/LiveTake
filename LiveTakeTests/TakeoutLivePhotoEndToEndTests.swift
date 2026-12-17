import XCTest
import AVFoundation
import CoreGraphics
import CoreLocation
import ImageIO
import Photos
import UniformTypeIdentifiers
@testable import LiveTake

final class TakeoutLivePhotoEndToEndTests: XCTestCase {
    private func buildStoreZIP(entries: [(name: String, data: Data)]) -> Data {
        var fileData = Data()
        var centralDir = Data()

        func appendU16(_ d: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            d.append(Data(bytes: &le, count: 2))
        }
        func appendU32(_ d: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            d.append(Data(bytes: &le, count: 4))
        }

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let localOffset = UInt32(fileData.count)

            appendU32(&fileData, 0x04034B50)
            appendU16(&fileData, 20)
            appendU16(&fileData, 0)
            appendU16(&fileData, 0) // STORE
            appendU16(&fileData, 0)
            appendU16(&fileData, 0)
            appendU32(&fileData, 0)
            appendU32(&fileData, UInt32(entry.data.count))
            appendU32(&fileData, UInt32(entry.data.count))
            appendU16(&fileData, UInt16(nameData.count))
            appendU16(&fileData, 0)
            fileData.append(nameData)
            fileData.append(entry.data)

            appendU32(&centralDir, 0x02014B50)
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0) // STORE
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU32(&centralDir, 0)
            appendU32(&centralDir, UInt32(entry.data.count))
            appendU32(&centralDir, UInt32(entry.data.count))
            appendU16(&centralDir, UInt16(nameData.count))
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU32(&centralDir, 0)
            appendU32(&centralDir, localOffset)
            centralDir.append(nameData)
        }

        let cdOffset = UInt32(fileData.count)
        fileData.append(centralDir)

        appendU32(&fileData, 0x06054B50)
        appendU16(&fileData, 0)
        appendU16(&fileData, 0)
        appendU16(&fileData, UInt16(entries.count))
        appendU16(&fileData, UInt16(entries.count))
        appendU32(&fileData, UInt32(centralDir.count))
        appendU32(&fileData, cdOffset)
        appendU16(&fileData, 0)
        return fileData
    }

    private func makeJPEGWithoutDateWithCameraInfo() -> Data {
        let width = 128
        let height = 128
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(red: 0.15, green: 0.45, blue: 0.78, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = ctx.makeImage()!

        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFModel as String: "iPhone 15 Pro"
            ]
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func makeRealH264MP4(at url: URL, frameCount: Int = 12) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 128,
            AVVideoHeightKey: 128
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 128,
                kCVPixelBufferHeightKey as String: 128
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for frameIdx in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            if let pb {
                adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frameIdx), timescale: 15))
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    private struct StillImageTimeSampleInfo {
        let hasFormatDescription: Bool
        let ptsSeconds: Double
        let durationSeconds: Double
        let value: Int?
    }

    private func inspectVideoQuickTimeMetadata(videoURL: URL) async throws -> (contentID: String?, stillImageTimeSample: StillImageTimeSampleInfo?) {
        let asset = AVURLAsset(url: videoURL)
        let metadata = try await asset.load(.metadata)
        let contentID = metadata.first { item in
            let keyStr = (item.key as? String) ?? item.commonKey?.rawValue ?? ""
            return keyStr == "com.apple.quicktime.content.identifier"
        }?.stringValue

        let metaTracks = try await asset.loadTracks(withMediaType: .metadata)
        var targetTrack: AVAssetTrack?
        var hasFormatDesc = false

        for track in metaTracks {
            let formats = try await track.load(.formatDescriptions)
            for desc in formats {
                if let ids = CMMetadataFormatDescriptionGetIdentifiers(desc) as? [String],
                   ids.contains("mdta/com.apple.quicktime.still-image-time") {
                    hasFormatDesc = true
                    targetTrack = track
                    break
                }
            }
            if targetTrack != nil { break }
        }

        guard let track = targetTrack else {
            return (contentID, nil)
        }

        let reader = try AVAssetReader(asset: asset)
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        let metadataAdaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: trackOutput)
        guard reader.canAdd(trackOutput) else {
            return (contentID, StillImageTimeSampleInfo(hasFormatDescription: hasFormatDesc, ptsSeconds: -1, durationSeconds: -1, value: nil))
        }
        reader.add(trackOutput)
        XCTAssertTrue(reader.startReading())

        var sampleInfo: StillImageTimeSampleInfo?
        while let group = metadataAdaptor.nextTimedMetadataGroup() {
            for item in group.items {
                let keyStr = (item.key as? String) ?? ""
                if keyStr == "com.apple.quicktime.still-image-time" {
                    let numVal = item.numberValue?.intValue
                    sampleInfo = StillImageTimeSampleInfo(
                        hasFormatDescription: hasFormatDesc,
                        ptsSeconds: group.timeRange.start.seconds,
                        durationSeconds: group.timeRange.duration.seconds,
                        value: numVal
                    )
                    break
                }
            }
            if sampleInfo != nil { break }
        }
        reader.cancelReading()

        if sampleInfo == nil {
            sampleInfo = StillImageTimeSampleInfo(
                hasFormatDescription: hasFormatDesc,
                ptsSeconds: -1,
                durationSeconds: -1,
                value: nil
            )
        }
        return (contentID, sampleInfo)
    }

    private func verifyTakeoutZIPFivePoints(
        label: String,
        zipEntries: [(name: String, data: Data)],
        expectedTitle: String,
        expectedEpoch: TimeInterval = 1_700_000_000,
        expectedLat: Double = 35.6812,
        expectedLon: Double = 139.7671
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeE2E_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let zipData = buildStoreZIP(entries: zipEntries)
        let zipURL = root.appendingPathComponent("Takeout_Live.zip")
        try zipData.write(to: zipURL)

        let extractDir = root.appendingPathComponent("extract")
        let discovered = try await ImportPipeline.discoverUnits(
            from: [zipURL],
            extractionRoot: extractDir,
            parseTakeoutJSON: true
        )

        XCTAssertEqual(discovered.sourceKind, .takeoutZip)
        XCTAssertEqual(discovered.units.count, 1)
        let unit = try XCTUnwrap(discovered.units.first)
        XCTAssertEqual(unit.title, expectedTitle)

        guard case .appleLivePair(let imageURL, let videoURL) = unit.kind else {
            XCTFail("Expected appleLivePair unit, got \(unit.kind)")
            return
        }

        let unitDate = try XCTUnwrap(unit.supplement?.dateTaken)
        XCTAssertEqual(unitDate.timeIntervalSince1970, expectedEpoch, accuracy: 1.0)

        let workDir = root.appendingPathComponent("work")
        let assembled = try await LivePhotoAssembler.assemble(
            stillImageData: try Data(contentsOf: imageURL),
            stillFilenameExtension: imageURL.pathExtension,
            videoData: try Data(contentsOf: videoURL),
            presentationTimestampUs: nil,
            supplement: unit.supplement,
            workingDirectory: workDir
        )

        // Check 1: Still MakerApple["17"] == Video com.apple.quicktime.content.identifier
        let stillInspector = EXIFInspector.inspect(url: assembled.photoURL)
        let stillContentID = try XCTUnwrap(stillInspector.makerAppleContentID)
        XCTAssertFalse(stillContentID.isEmpty)

        let videoMeta = try await inspectVideoQuickTimeMetadata(videoURL: assembled.videoURL)
        let videoContentID = try XCTUnwrap(videoMeta.contentID)
        XCTAssertEqual(stillContentID, assembled.assetIdentifier)
        XCTAssertEqual(videoContentID, assembled.assetIdentifier)
        XCTAssertEqual(stillContentID, videoContentID)

        // Check 2: Video still-image-time track format description AND readable timed metadata sample
        let stillTimeInfo = try XCTUnwrap(videoMeta.stillImageTimeSample)
        XCTAssertTrue(stillTimeInfo.hasFormatDescription, "Missing mdta/com.apple.quicktime.still-image-time format description")
        XCTAssertNotNil(stillTimeInfo.value, "still-image-time timed metadata track has 0 readable samples")
        XCTAssertGreaterThanOrEqual(stillTimeInfo.ptsSeconds, 0)

        // Check 3 & 4 & 5: Save through single PHAssetCreationRequest & read back from PHPhotoLibrary
        let beforeCount = PHAsset.fetchAssets(with: nil).count
        let assetID = try await PhotoLibrarySaver.saveLivePhoto(
            photoURL: assembled.photoURL,
            videoURL: assembled.videoURL,
            originalFilename: unit.title,
            creationDate: assembled.exifSummary.dateTaken ?? unit.supplement?.dateTaken,
            location: assembled.exifSummary.coordinate,
            archiveIntoLiveTakeAlbum: false
        )
        let afterCount = PHAsset.fetchAssets(with: nil).count
        XCTAssertEqual(afterCount - beforeCount, 1, "PHPhotoLibrary should add exactly 1 asset")

        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        XCTAssertEqual(fetched.count, 1)
        let savedAsset = try XCTUnwrap(fetched.firstObject)
        XCTAssertEqual(savedAsset.mediaType, .image)
        XCTAssertTrue(savedAsset.mediaSubtypes.contains(.photoLive), "Saved PHAsset must have .photoLive subtype, got rawValue=\(savedAsset.mediaSubtypes.rawValue)")

        let resources = PHAssetResource.assetResources(for: savedAsset)
        let resourceTypes = resources.map { $0.type }
        XCTAssertTrue(resourceTypes.contains(.photo), "PHAssetResource missing .photo")
        XCTAssertTrue(resourceTypes.contains(.pairedVideo), "PHAssetResource missing .pairedVideo")

        let savedDate = try XCTUnwrap(savedAsset.creationDate)
        XCTAssertEqual(savedDate.timeIntervalSince1970, expectedEpoch, accuracy: 2.0)
        XCTAssertFalse(Calendar.current.isDateInToday(savedDate), "creationDate must not be today's import date")

        let savedLocation = try XCTUnwrap(savedAsset.location)
        XCTAssertEqual(savedLocation.coordinate.latitude, expectedLat, accuracy: 0.001)
        XCTAssertEqual(savedLocation.coordinate.longitude, expectedLon, accuracy: 0.001)

        let iso = ISO8601DateFormatter()
        let resourceSummary = resources.map { "\($0.type.rawValue):\($0.originalFilename)" }.joined(separator: ", ")
        print("""
        === \(label) ===
        1. ContentID match: still=\(stillContentID) video=\(videoContentID) equal=\(stillContentID == videoContentID) (passthrough=\(assembled.didPassthroughDirectly))
        2. still-image-time: formatDesc=\(stillTimeInfo.hasFormatDescription) sampleValue=\(stillTimeInfo.value.map(String.init) ?? "nil") pts=\(stillTimeInfo.ptsSeconds)s dur=\(stillTimeInfo.durationSeconds)s
        3. Single request: PhotoLibrarySaver.saveLivePhoto -> assetID=\(assetID)
        4. Library delta & LIVE: beforeCount=\(beforeCount) afterCount=\(afterCount) delta=\(afterCount - beforeCount) mediaSubtypes=\(savedAsset.mediaSubtypes.rawValue) hasPhotoLive=\(savedAsset.mediaSubtypes.contains(.photoLive)) resources=[\(resourceSummary)]
        5. CreationDate & GPS: savedDate=\(iso.string(from: savedDate)) isToday=\(Calendar.current.isDateInToday(savedDate)) lat=\(savedLocation.coordinate.latitude) lon=\(savedLocation.coordinate.longitude)
        """)
    }

    func testTakeoutLivePhotoEndToEndFivePointEvidence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeGen_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let jpgData = makeJPEGWithoutDateWithCameraInfo()
        let mp4URL = tempDir.appendingPathComponent("IMG_2023_LIVE.MP4")
        try await makeRealH264MP4(at: mp4URL, frameCount: 12)
        let mp4Data = try Data(contentsOf: mp4URL)

        let takeoutJSON = """
        {
          "title": "IMG_2023_LIVE.JPG",
          "photoTakenTime": { "timestamp": "1700000000" },
          "geoDataExif": { "latitude": 35.6812, "longitude": 139.7671, "altitude": 40.0 }
        }
        """

        try await verifyTakeoutZIPFivePoints(
            label: "EVIDENCE_SUMMARY (Synthetic Takeout Live Photo)",
            zipEntries: [
                ("Takeout/Google Photos/Photos from 2023/IMG_2023_LIVE.JPG", jpgData),
                ("Takeout/Google Photos/Photos from 2023/IMG_2023_LIVE.MP4", mp4Data),
                ("Takeout/Google Photos/Photos from 2023/IMG_2023_LIVE.JPG.supplemental-metadata.json", Data(takeoutJSON.utf8))
            ],
            expectedTitle: "IMG_2023_LIVE.JPG"
        )
    }

    func testRealGooglePhotosLivePairTakeoutEndToEnd() async throws {
        guard let sampleDirPath = ProcessInfo.processInfo.environment["LIVETAKE_REAL_SAMPLE_DIR"],
              !sampleDirPath.isEmpty else {
            throw XCTSkip("Set LIVETAKE_REAL_SAMPLE_DIR to run the real-sample Takeout Live Photo test")
        }

        let sampleDir = URL(fileURLWithPath: sampleDirPath, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: sampleDir, includingPropertiesForKeys: nil)) ?? []
        let imageExts: Set<String> = ["jpg", "jpeg", "heic", "heif"]
        let pairedFiles: (image: URL, video: URL)? = files.compactMap { imgURL in
            guard imageExts.contains(imgURL.pathExtension.lowercased()) else { return nil }
            let stem = imgURL.deletingPathExtension().lastPathComponent.lowercased()
            guard let movURL = files.first(where: {
                $0.pathExtension.lowercased() == "mov" &&
                $0.deletingPathExtension().lastPathComponent.lowercased() == stem
            }) else {
                return nil
            }
            return (imgURL, movURL)
        }.first

        guard let pair = pairedFiles else {
            throw XCTSkip("No matching image + MOV Live Photo pair found in \(sampleDirPath)")
        }

        let imgData = try Data(contentsOf: pair.image)
        let movData = try Data(contentsOf: pair.video)
        let filename = pair.image.lastPathComponent
        let takeoutJSON = """
        {
          "title": "\(filename)",
          "photoTakenTime": { "timestamp": "1700000000" },
          "geoDataExif": { "latitude": 35.6812, "longitude": 139.7671, "altitude": 40.0 }
        }
        """

        try await verifyTakeoutZIPFivePoints(
            label: "REAL_SAMPLE_EVIDENCE (\(filename))",
            zipEntries: [
                ("Takeout/Google Photos/Photos from 2023/\(filename)", imgData),
                ("Takeout/Google Photos/Photos from 2023/\(pair.video.lastPathComponent)", movData),
                ("Takeout/Google Photos/Photos from 2023/\(filename).supplemental-metadata.json", Data(takeoutJSON.utf8))
            ],
            expectedTitle: filename
        )
    }
}
