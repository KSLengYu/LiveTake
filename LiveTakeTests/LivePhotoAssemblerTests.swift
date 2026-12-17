import XCTest
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LiveTake

final class LivePhotoAssemblerTests: XCTestCase {
    private func makeRichEXIFJPEG() -> Data {
        let width = 64
        let height = 64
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
        ctx.setFillColor(red: 0.2, green: 0.6, blue: 0.85, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = ctx.makeImage()!

        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Xiaomi",
                kCGImagePropertyTIFFModel as String: "14 Ultra"
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifFNumber as String: 1.63,
                kCGImagePropertyExifExposureTime as String: 0.002,
                kCGImagePropertyExifISOSpeedRatings as String: [64],
                kCGImagePropertyExifFocalLength as String: 23.0,
                kCGImagePropertyExifDateTimeOriginal as String: "2026:10:01 14:22:10"
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 35.6812,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 139.7671,
                kCGImagePropertyGPSLongitudeRef as String: "E"
            ]
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func makeRealTestMP4(at url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for frameIdx in 0..<6 {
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

    func testAssemblesLivePhotoPreservingCameraEXIFAndGPS() async throws {
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let jpegData = makeRichEXIFJPEG()
        let mp4URL = workDir.appendingPathComponent("sample.mp4")
        try await makeRealTestMP4(at: mp4URL)
        let mp4Data = try Data(contentsOf: mp4URL)

        let assembled = try await LivePhotoAssembler.assemble(
            stillImageData: jpegData,
            stillFilenameExtension: "jpg",
            videoData: mp4Data,
            presentationTimestampUs: 100_000,
            supplement: nil,
            workingDirectory: workDir
        )

        XCTAssertFalse(assembled.didPassthroughDirectly)
        XCTAssertTrue(assembled.preservedEXIF)
        XCTAssertTrue(assembled.preservedGPS)
        XCTAssertEqual(assembled.exifSummary.make, "Xiaomi")
        XCTAssertEqual(assembled.exifSummary.model, "14 Ultra")
        XCTAssertEqual(assembled.exifSummary.iso, 64)
        XCTAssertEqual(assembled.exifSummary.makerAppleContentID, assembled.assetIdentifier)
        XCTAssertNotNil(assembled.exifSummary.coordinate)
        XCTAssertEqual(assembled.exifSummary.coordinate!.latitude, 35.6812, accuracy: 0.0002)

        // Verify QuickTime video metadata contains matching identifier and still-image-time track
        let movAsset = AVURLAsset(url: assembled.videoURL)
        let meta = try await movAsset.load(.metadata)
        let hasMatchingContentID = meta.contains { item in
            ((item.key as? String) == "com.apple.quicktime.content.identifier")
                && (item.stringValue == assembled.assetIdentifier)
        }
        XCTAssertTrue(hasMatchingContentID)

        let metaTracks = try await movAsset.loadTracks(withMediaType: .metadata)
        XCTAssertFalse(metaTracks.isEmpty)
        var foundStillImageTime = false
        for track in metaTracks {
            let formats = try await track.load(.formatDescriptions)
            for desc in formats {
                if let ids = CMMetadataFormatDescriptionGetIdentifiers(desc) as? [String],
                   ids.contains("mdta/com.apple.quicktime.still-image-time") {
                    foundStillImageTime = true
                }
            }
        }
        XCTAssertTrue(foundStillImageTime)

        // Second pass with already-valid Live Photo pair should hit zero-reencode direct passthrough
        let validStillData = try Data(contentsOf: assembled.photoURL)
        let validMovData = try Data(contentsOf: assembled.videoURL)
        let passthroughResult = try await LivePhotoAssembler.assemble(
            stillImageData: validStillData,
            stillFilenameExtension: "jpg",
            videoData: validMovData,
            presentationTimestampUs: nil,
            supplement: nil,
            workingDirectory: workDir
        )
        XCTAssertTrue(passthroughResult.didPassthroughDirectly)
        XCTAssertEqual(passthroughResult.assetIdentifier, assembled.assetIdentifier)
    }
}
