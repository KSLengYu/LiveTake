import XCTest
import CoreGraphics
import CoreLocation
import ImageIO
import Photos
import UniformTypeIdentifiers
@testable import LiveTake

final class HEIFMetadataEditorTests: XCTestCase {
    private func makeRealHEICData(width: Int = 64, height: Int = 64) throws -> Data {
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
        ctx.setFillColor(red: 0.9, green: 0.45, blue: 0.2, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = ctx.makeImage()!

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 1, nil) else {
            throw XCTSkip("HEIC CGImageDestination is unavailable on this runtime")
        }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw XCTSkip("HEIC finalization is unavailable on this runtime")
        }
        return out as Data
    }

    func testCameraStyleFilenameFormatting() {
        XCTAssertEqual(
            HEIFMetadataEditor.cameraStyleFilename(sourceFilename: "IMG_0421.heic", targetExtension: "heic"),
            "IMG_0421.HEIC"
        )
        XCTAssertEqual(
            HEIFMetadataEditor.cameraStyleFilename(sourceFilename: "img_1234.JPG", targetExtension: "heic"),
            "IMG_1234.HEIC"
        )
        let convertedFromName = HEIFMetadataEditor.cameraStyleFilename(sourceFilename: "FullSizeRender.jpg", targetExtension: "heic")
        XCTAssertNotNil(convertedFromName.range(of: "^IMG_\\d{4}\\.HEIC$", options: .regularExpression))

        let convertedFromUUID = HEIFMetadataEditor.cameraStyleFilename(sourceFilename: "7F2A1234-ABCD.heic", targetExtension: "jpeg")
        XCTAssertNotNil(convertedFromUUID.range(of: "^IMG_\\d{4}\\.JPG$", options: .regularExpression))
    }

    func testShutterSpeedParsingAndFormatting() {
        XCTAssertEqual(EditablePhotoMetadata.parseShutterSpeed("1/250") ?? 0, 0.004, accuracy: 0.00001)
        XCTAssertEqual(EditablePhotoMetadata.parseShutterSpeed("1/1000s") ?? 0, 0.001, accuracy: 0.00001)
        XCTAssertEqual(EditablePhotoMetadata.parseShutterSpeed("0.5") ?? 0, 0.5, accuracy: 0.00001)
        XCTAssertEqual(EditablePhotoMetadata.parseShutterSpeed("2.0s") ?? 0, 2.0, accuracy: 0.00001)
        XCTAssertNil(EditablePhotoMetadata.parseShutterSpeed("invalid"))

        XCTAssertEqual(EditablePhotoMetadata.formatShutterSpeed(1.0 / 250.0), "1/250")
        XCTAssertEqual(EditablePhotoMetadata.formatShutterSpeed(2.0), "2")
    }

    func testRewritesAndClearsAllHEIFMetadataFields() throws {
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeHEIFEdit_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let baseHEIC = try makeRealHEICData()

        var edited = HEIFMetadataEditor.readMetadata(from: baseHEIC)
        let targetDate = Date(timeIntervalSince1970: 1_660_564_800) // 2022-08-15T12:00:00Z
        edited.hasDateTaken = true
        edited.dateTaken = targetDate
        edited.timeZoneOffset = "+09:00"
        edited.hasLocation = true
        edited.latitudeText = "35.6812"
        edited.longitudeText = "139.7671"
        edited.altitudeText = "42.5"
        edited.make = "Leica Camera AG"
        edited.model = "LEICA Q3"
        edited.lensMake = "Leica"
        edited.lensModel = "SUMMILUX 1:1.7/28 ASPH."
        edited.software = "LiveTake 1.0"
        edited.fNumberText = "1.7"
        edited.shutterText = "1/500"
        edited.isoText = "200"
        edited.focalLengthText = "28"
        edited.focalLength35mmText = "28"
        edited.exposureBiasText = "-0.3"
        edited.whiteBalanceMode = 1
        edited.flashMode = 0
        edited.imageDescription = "Tokyo Street"
        edited.artist = "KSLengYu"
        edited.copyright = "Copyright 2026 KSLengYu"
        edited.userComment = "Edited in LiveTake"

        let outURL1 = workDir.appendingPathComponent("edited1.heic")
        let result1 = try HEIFMetadataEditor.rewriteImage(
            sourceData: baseHEIC,
            metadata: edited,
            outputFormat: .keepOriginal,
            assetIdentifier: nil,
            outputURL: outURL1
        )
        XCTAssertEqual(result1.uti, UTType.heic.identifier)

        let readData1 = try Data(contentsOf: outURL1)
        let read1 = HEIFMetadataEditor.readMetadata(from: readData1)
        XCTAssertTrue(read1.hasDateTaken)
        XCTAssertEqual(read1.dateTaken.timeIntervalSince1970, targetDate.timeIntervalSince1970, accuracy: 2.0)
        XCTAssertEqual(read1.timeZoneOffset, "+09:00")
        XCTAssertTrue(read1.hasLocation)
        XCTAssertEqual(read1.parsedCoordinate?.latitude ?? 0, 35.6812, accuracy: 0.0002)
        XCTAssertEqual(read1.parsedCoordinate?.longitude ?? 0, 139.7671, accuracy: 0.0002)
        XCTAssertEqual(read1.parsedAltitude ?? 0, 42.5, accuracy: 0.2)
        XCTAssertEqual(read1.make, "Leica Camera AG")
        XCTAssertEqual(read1.model, "LEICA Q3")
        XCTAssertEqual(read1.lensMake, "Leica")
        XCTAssertEqual(read1.lensModel, "SUMMILUX 1:1.7/28 ASPH.")
        XCTAssertEqual(read1.software, "LiveTake 1.0")
        XCTAssertEqual(Double(read1.fNumberText) ?? 0, 1.7, accuracy: 0.01)
        XCTAssertEqual(read1.parsedExposureTime ?? 0, 0.002, accuracy: 0.0001)
        XCTAssertEqual(read1.isoText, "200")
        XCTAssertEqual(read1.focalLengthText, "28")
        XCTAssertEqual(read1.focalLength35mmText, "28")
        XCTAssertEqual(Double(read1.exposureBiasText) ?? 99, -0.3, accuracy: 0.02)
        XCTAssertEqual(read1.whiteBalanceMode, 1)
        XCTAssertEqual(read1.flashMode, 0)
        XCTAssertEqual(read1.imageDescription, "Tokyo Street")
        XCTAssertEqual(read1.artist, "KSLengYu")
        XCTAssertEqual(read1.copyright, "Copyright 2026 KSLengYu")
        XCTAssertEqual(read1.userComment, "Edited in LiveTake")

        // Now test clearing GPS & text/lens fields
        var cleared = read1
        cleared.stripPrivacyFields()
        cleared.lensModel = ""
        let outURL2 = workDir.appendingPathComponent("edited2.heic")
        _ = try HEIFMetadataEditor.rewriteImage(
            sourceData: readData1,
            metadata: cleared,
            outputFormat: .heic,
            assetIdentifier: nil,
            outputURL: outURL2
        )

        let read2 = HEIFMetadataEditor.readMetadata(from: try Data(contentsOf: outURL2))
        XCTAssertFalse(read2.hasLocation)
        XCTAssertNil(read2.parsedCoordinate)
        XCTAssertEqual(read2.artist, "")
        XCTAssertEqual(read2.copyright, "")
        XCTAssertEqual(read2.imageDescription, "")
        XCTAssertEqual(read2.userComment, "")
        XCTAssertEqual(read2.lensModel, "")
        XCTAssertEqual(read2.make, "Leica Camera AG")
    }

    func testSaveEditedHEICAsNewPhotoInPHPhotoLibrary() async throws {
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeHEIFSave_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let baseHEIC = try makeRealHEICData()
        var meta = HEIFMetadataEditor.readMetadata(from: baseHEIC)
        let targetDate = Date(timeIntervalSince1970: 1_660_564_800) // 2022-08-15T12:00:00Z
        meta.hasDateTaken = true
        meta.dateTaken = targetDate
        meta.timeZoneOffset = "+08:00"
        meta.hasLocation = true
        meta.latitudeText = "31.2304"
        meta.longitudeText = "121.4737"
        meta.make = "FUJIFILM"
        meta.model = "X100VI"
        meta.fNumberText = "2.0"
        meta.shutterText = "1/250"
        meta.isoText = "400"

        let beforeCount = PHAsset.fetchAssets(with: nil).count
        let newAssetID = try await HEIFMetadataEditor.saveEditedAsset(
            sourceImageData: baseHEIC,
            sourceFilename: "IMG_RAW.HEIC",
            pairedVideoURL: nil,
            metadata: meta,
            outputFormat: .keepOriginal,
            archiveIntoLiveTakeAlbum: false,
            workingDirectory: workDir
        )
        let afterCount = PHAsset.fetchAssets(with: nil).count
        XCTAssertEqual(afterCount - beforeCount, 1)

        let savedAsset = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: [newAssetID], options: nil).firstObject)
        let resources = PHAssetResource.assetResources(for: savedAsset)
        let savedFilename = try XCTUnwrap(resources.first(where: { $0.type == .photo })?.originalFilename)
        XCTAssertTrue(savedFilename.hasPrefix("IMG_"), "Expected camera-style IMG_ prefix, got \(savedFilename)")
        XCTAssertTrue(savedFilename.uppercased().hasSuffix(".HEIC"), "Expected .HEIC suffix, got \(savedFilename)")

        let savedDate = try XCTUnwrap(savedAsset.creationDate)
        XCTAssertEqual(savedDate.timeIntervalSince1970, targetDate.timeIntervalSince1970, accuracy: 2.0)

        let savedLoc = try XCTUnwrap(savedAsset.location)
        XCTAssertEqual(savedLoc.coordinate.latitude, 31.2304, accuracy: 0.001)
        XCTAssertEqual(savedLoc.coordinate.longitude, 121.4737, accuracy: 0.001)

        let loadedImageData: Data = try await withCheckedThrowingContinuation { continuation in
            let opts = PHImageRequestOptions()
            opts.version = .current
            opts.deliveryMode = .highQualityFormat
            opts.isNetworkAccessAllowed = true
            var resumed = false
            PHImageManager.default().requestImageDataAndOrientation(for: savedAsset, options: opts) { data, _, _, _ in
                guard !resumed else { return }
                resumed = true
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: HEIFMetadataEditError.invalidImageSource)
                }
            }
        }

        let summary = EXIFInspector.inspect(data: loadedImageData)
        XCTAssertEqual(summary.make, "FUJIFILM")
        XCTAssertEqual(summary.model, "X100VI")
        XCTAssertEqual(summary.iso, 400)
        XCTAssertEqual(summary.fNumber ?? 0, 2.0, accuracy: 0.05)
    }
}
