import XCTest
import Compression
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LiveTake

final class ZIPAndTakeoutImporterTests: XCTestCase {
    /// Builds a valid uncompressed (STORE) ZIP archive in pure Swift for unit tests.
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
            // Local file header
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

            // Central directory header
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

        // End of central directory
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

    func testExtractsZIPAndMatchesTakeoutJSONSidecar() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeZIPTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let takeoutJSON = """
        {
          "title": "IMG_1024.JPG",
          "photoTakenTime": { "timestamp": "1760000000" },
          "geoDataExif": { "latitude": 31.2304, "longitude": 121.4737, "altitude": 12.5 }
        }
        """

        // Create tiny valid JPEG
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let cg = ctx.makeImage()!
        let jpgData = NSMutableData()
        let dest = CGImageDestinationCreateWithData(jpgData, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)

        let zipBytes = buildStoreZIP(entries: [
            ("Takeout/Google Photos/IMG_1024.JPG", jpgData as Data),
            ("Takeout/Google Photos/IMG_1024.JPG.supplemental-metadata.json", Data(takeoutJSON.utf8))
        ])

        let zipURL = root.appendingPathComponent("Photos.zip")
        try zipBytes.write(to: zipURL)

        let extractDir = root.appendingPathComponent("out")
        let discovered = try await ImportPipeline.discoverUnits(
            from: [zipURL],
            extractionRoot: extractDir,
            parseTakeoutJSON: true
        )

        XCTAssertEqual(discovered.sourceKind, .takeoutZip)
        XCTAssertEqual(discovered.units.count, 1)
        let unit = try XCTUnwrap(discovered.units.first)
        XCTAssertEqual(unit.title, "IMG_1024.JPG")
        XCTAssertEqual(unit.supplement?.latitude ?? 0, 31.2304, accuracy: 0.0001)
        XCTAssertEqual(unit.supplement?.longitude ?? 0, 121.4737, accuracy: 0.0001)
        XCTAssertNotNil(unit.supplement?.dateTaken)
    }

    func testRejectsZipSlipTraversal() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeSlipTest_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let maliciousZip = buildStoreZIP(entries: [
            ("../../etc/evil.txt", Data("bad".utf8))
        ])

        XCTAssertThrowsError(try ZIPArchiveExtractor.extract(data: maliciousZip, to: root)) { err in
            guard case ZIPExtractorError.unsafePath = err else {
                XCTFail("Expected unsafePath error, got \(err)")
                return
            }
        }
    }

    func testPickerDownloadURLAppendsModifierEvenWhenBaseURLContainsEquals() {
        let baseWithEquals = "https://lh3.googleusercontent.com/pw/AP1GczMabc=token"
        XCTAssertEqual(
            GooglePhotosPickerService.downloadURL(baseUrl: baseWithEquals, modifier: "=d")?.absoluteString,
            "https://lh3.googleusercontent.com/pw/AP1GczMabc=token=d"
        )
        XCTAssertEqual(
            GooglePhotosPickerService.downloadURL(baseUrl: baseWithEquals, modifier: "=dv")?.absoluteString,
            "https://lh3.googleusercontent.com/pw/AP1GczMabc=token=dv"
        )
        XCTAssertEqual(
            GooglePhotosPickerService.downloadURL(baseUrl: "https://lh3.googleusercontent.com/pw/abc=d", modifier: "=d")?.absoluteString,
            "https://lh3.googleusercontent.com/pw/abc=d"
        )
        XCTAssertEqual(
            GooglePhotosPickerService.downloadURL(baseUrl: "https://lh3.googleusercontent.com/pw/abc=dv", modifier: "=dv")?.absoluteString,
            "https://lh3.googleusercontent.com/pw/abc=dv"
        )
        XCTAssertEqual(
            GooglePhotosPickerService.downloadURL(baseUrl: "https://lh3.googleusercontent.com/pw/abc=s0", modifier: "=dv")?.absoluteString,
            "https://lh3.googleusercontent.com/pw/abc=dv"
        )
        XCTAssertEqual(
            GooglePhotosPickerService.downloadURL(baseUrl: "https://lh3.googleusercontent.com/pw/abc=s0", modifier: "=m37")?.absoluteString,
            "https://lh3.googleusercontent.com/pw/abc=m37"
        )
    }

    func testDiscoverUnitsStagesLocalFilesIntoExtractionRoot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeStageTest_\(UUID().uuidString)")
        let sourceDir = root.appendingPathComponent("src")
        let extractDir = root.appendingPathComponent("extract")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let cg = ctx.makeImage()!
        let jpgData = NSMutableData()
        let dest = CGImageDestinationCreateWithData(jpgData, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)

        let originalFile = sourceDir.appendingPathComponent("staged_sample.jpg")
        try (jpgData as Data).write(to: originalFile)

        let discovered = try await ImportPipeline.discoverUnits(
            from: [originalFile],
            extractionRoot: extractDir,
            parseTakeoutJSON: false
        )

        // Delete original source file to prove ImportPipeline staged an independent copy in extractionRoot
        try FileManager.default.removeItem(at: originalFile)

        XCTAssertEqual(discovered.units.count, 1)
        guard case .singleImage(let stagedURL) = try XCTUnwrap(discovered.units.first).kind else {
            XCTFail("Expected singleImage unit")
            return
        }
        XCTAssertTrue(stagedURL.path.hasPrefix(extractDir.standardizedFileURL.path))
        let readBack = try Data(contentsOf: stagedURL)
        XCTAssertFalse(readBack.isEmpty)
    }

    func testDecodesPickerSessionWithoutPickerURIAndPickedItemsWithStringNumbers() throws {
        // Polling GET /v1/sessions/{id} often omits pickerUri once mediaItemsSet is true
        let sessionJSON = Data("""
        {
          "id": "session-abc",
          "mediaItemsSet": true,
          "pollingConfig": { "pollInterval": "2s" }
        }
        """.utf8)
        let session = try GooglePhotosPickerService.decodeJSON(PickerSession.self, from: sessionJSON, context: "getSession")
        XCTAssertEqual(session.id, "session-abc")
        XCTAssertNil(session.pickerUri)
        XCTAssertEqual(session.mediaItemsSet, true)

        let itemsJSON = Data("""
        {
          "mediaItems": [
            {
              "id": "item-1",
              "createTime": "2026-10-01T10:00:00Z",
              "type": "PHOTO",
              "mediaFile": {
                "baseUrl": "https://lh3.googleusercontent.com/pw/sample",
                "mimeType": "image/jpeg",
                "filename": "PXL_1001.jpg",
                "mediaFileMetadata": {
                  "width": "4032",
                  "height": 3024,
                  "photoMetadata": {
                    "focalLength": "24.0",
                    "apertureFNumber": 1.7,
                    "isoEquivalent": "100",
                    "exposureTime": "0.004s"
                  }
                }
              }
            },
            {
              "id": "item-2",
              "type": "PHOTO"
            }
          ]
        }
        """.utf8)
        let list = try GooglePhotosPickerService.decodeJSON(ListMediaItemsResponse.self, from: itemsJSON, context: "listMediaItems")
        XCTAssertEqual(list.mediaItems?.count, 2)
        XCTAssertEqual(list.mediaItems?[0].mediaFile?.mediaFileMetadata?.width, 4032)
        XCTAssertEqual(list.mediaItems?[0].mediaFile?.mediaFileMetadata?.photoMetadata?.isoEquivalent, 100)
        XCTAssertEqual(list.mediaItems?[0].mediaFile?.mediaFileMetadata?.photoMetadata?.focalLength ?? 0, 24.0, accuracy: 0.01)
        XCTAssertNil(list.mediaItems?[1].mediaFile)
    }

    func testExtractsDeflateCompressedZIP() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeDeflateTest_\(UUID().uuidString)")
        let extractDir = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let payload = Data(repeating: 0x41, count: 1024) + Data("LiveTakeDeflateVerify".utf8)
        // Raw deflate payload using Apple Compression (COMPRESSION_ZLIB)
        let dstCap = payload.count + 256
        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCap)
        defer { dstBuf.deallocate() }
        let compressedSize = payload.withUnsafeBytes { raw -> Int in
            let ptr = raw.bindMemory(to: UInt8.self).baseAddress!
            return compression_encode_buffer(dstBuf, dstCap, ptr, payload.count, nil, COMPRESSION_ZLIB)
        }
        XCTAssertGreaterThan(compressedSize, 0)
        let compressedData = Data(bytes: dstBuf, count: compressedSize)

        var fileData = Data()
        var centralDir = Data()
        func u16(_ d: inout Data, _ v: UInt16) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 2)) }
        func u32(_ d: inout Data, _ v: UInt32) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 4)) }

        let nameData = Data("deflated.txt".utf8)
        u32(&fileData, 0x04034B50); u16(&fileData, 20); u16(&fileData, 0); u16(&fileData, 8)
        u16(&fileData, 0); u16(&fileData, 0); u32(&fileData, 0)
        u32(&fileData, UInt32(compressedData.count)); u32(&fileData, UInt32(payload.count))
        u16(&fileData, UInt16(nameData.count)); u16(&fileData, 0)
        fileData.append(nameData); fileData.append(compressedData)

        let cdOffset = UInt32(fileData.count)
        u32(&centralDir, 0x02014B50); u16(&centralDir, 20); u16(&centralDir, 20); u16(&centralDir, 0); u16(&centralDir, 8)
        u16(&centralDir, 0); u16(&centralDir, 0); u32(&centralDir, 0)
        u32(&centralDir, UInt32(compressedData.count)); u32(&centralDir, UInt32(payload.count))
        u16(&centralDir, UInt16(nameData.count)); u16(&centralDir, 0); u16(&centralDir, 0)
        u16(&centralDir, 0); u16(&centralDir, 0); u32(&centralDir, 0); u32(&centralDir, 0)
        centralDir.append(nameData)
        fileData.append(centralDir)

        u32(&fileData, 0x06054B50); u16(&fileData, 0); u16(&fileData, 0)
        u16(&fileData, 1); u16(&fileData, 1); u32(&fileData, UInt32(centralDir.count)); u32(&fileData, cdOffset); u16(&fileData, 0)

        let extracted = try ZIPArchiveExtractor.extract(data: fileData, to: extractDir)
        XCTAssertEqual(extracted.count, 1)
        let decoded = try Data(contentsOf: extracted[0])
        XCTAssertEqual(decoded, payload)
    }

    func testGridDragSelectionMathRangeSelectDeselectAndReversal() {
        let width: CGFloat = 304 // 3 columns * 100 + 2 * 2 spacing
        XCTAssertEqual(GridDragSelectionMath.itemIndex(at: CGPoint(x: 50, y: 50), gridWidth: width, columns: 3, spacing: 2, totalCount: 8), 0)
        XCTAssertEqual(GridDragSelectionMath.itemIndex(at: CGPoint(x: 260, y: 120), gridWidth: width, columns: 3, spacing: 2, totalCount: 8), 5)
        XCTAssertNil(GridDragSelectionMath.itemIndex(at: CGPoint(x: 260, y: 250), gridWidth: width, columns: 3, spacing: 2, totalCount: 8))

        let ids = (0..<8).map { "asset-\($0)" }
        let baseSelection: Set<String> = ["asset-0"]

        // Drag from index 2 forward to index 5 -> selects 2..5 while keeping 0
        let forward = GridDragSelectionMath.updatedSelection(
            initialSelection: baseSelection,
            assetIDs: ids,
            anchorIndex: 2,
            currentIndex: 5,
            targetSelected: true
        )
        XCTAssertEqual(forward, ["asset-0", "asset-2", "asset-3", "asset-4", "asset-5"])

        // Reverse drag back to index 3 -> unselects 4 and 5 automatically
        let reversed = GridDragSelectionMath.updatedSelection(
            initialSelection: baseSelection,
            assetIDs: ids,
            anchorIndex: 2,
            currentIndex: 3,
            targetSelected: true
        )
        XCTAssertEqual(reversed, ["asset-0", "asset-2", "asset-3"])

        // Drag starting on already-selected item (targetSelected == false) -> batch deselect range
        let deselected = GridDragSelectionMath.updatedSelection(
            initialSelection: ["asset-0", "asset-1", "asset-2", "asset-3"],
            assetIDs: ids,
            anchorIndex: 1,
            currentIndex: 2,
            targetSelected: false
        )
        XCTAssertEqual(deselected, ["asset-0", "asset-3"])
    }
}
