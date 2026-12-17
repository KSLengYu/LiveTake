import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LiveTake

final class AndroidMotionPhotoParserTests: XCTestCase {
    // Minimal synthetic MP4 with ftyp + moov + mdat boxes
    private func makeMinimalMP4(brand: String = "mp42", payloadSize: Int = 512) -> Data {
        func box(_ type: String, _ payload: Data) -> Data {
            var d = Data()
            var len = UInt32(8 + payload.count).bigEndian
            d.append(Data(bytes: &len, count: 4))
            d.append(Data(type.utf8))
            d.append(payload)
            return d
        }
        var ftypPayload = Data(brand.utf8)
        ftypPayload.append(Data([0, 0, 0, 0]))
        ftypPayload.append(Data(brand.utf8))
        let ftyp = box("ftyp", ftypPayload)
        let moov = box("moov", Data(repeating: 0x01, count: 32))
        let mdat = box("mdat", Data(repeating: 0xAA, count: payloadSize))
        return ftyp + moov + mdat
    }

    private func makeTestJPEGWithEXIF(embeddedThumbnailFakeEOI: Bool = false) -> Data {
        let width = 16
        let height = 16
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
        ctx.setFillColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = ctx.makeImage()!

        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        var exif: [String: Any] = [
            kCGImagePropertyExifFNumber as String: 1.8,
            kCGImagePropertyExifISOSpeedRatings as String: [125],
            kCGImagePropertyExifFocalLength as String: 24.0
        ]
        if embeddedThumbnailFakeEOI {
            // Add user comment containing 0xFF 0xD9 bytes inside APP1 EXIF segment
            exif[kCGImagePropertyExifUserComment as String] = "thumb_\u{00FF}\u{00D9}_marker"
        }
        let props: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Google",
                kCGImagePropertyTIFFModel as String: "Pixel 9 Pro"
            ],
            kCGImagePropertyExifDictionary as String: exif
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func testExtractsMotionPhotoV2XMP() {
        let jpeg = makeTestJPEGWithEXIF()
        let mp4 = makeMinimalMP4(brand: "mp42", payloadSize: 600)
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description GCamera:MotionPhoto="1" GCamera:MotionPhotoPresentationTimestampUs="350000">
        <Container:Directory><rdf:Seq>
        <rdf:li Container:Item Item:Mime="image/jpeg" Item:Semantic="Primary"/>
        <rdf:li Container:Item Item:Mime="video/mp4" Item:Semantic="MotionPhoto" Item:Length="\(mp4.count)" Item:Padding="0"/>
        </rdf:Seq></Container:Directory>
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """
        var combined = Data([0xFF, 0xD8])
        let xmpBytes = Data(xmp.utf8)
        let segLen = UInt16(xmpBytes.count + 2)
        combined.append(0xFF)
        combined.append(0xE1)
        combined.append(UInt8((segLen >> 8) & 0xFF))
        combined.append(UInt8(segLen & 0xFF))
        combined.append(xmpBytes)
        combined.append(jpeg.subdata(in: 2..<jpeg.count))
        combined.append(mp4)

        let extracted = AndroidMotionPhotoParser.extract(from: combined)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted?.format, .androidMotionPhotoV2)
        XCTAssertEqual(extracted?.presentationTimestampUs, 350000)
        XCTAssertEqual(extracted?.videoData, mp4)
        let summary = EXIFInspector.inspect(data: extracted!.stillImageData)
        XCTAssertEqual(summary.model, "Pixel 9 Pro")
    }

    func testExtractsMicroVideoV1() {
        let jpeg = makeTestJPEGWithEXIF()
        let mp4 = makeMinimalMP4(brand: "isom", payloadSize: 400)
        let xmp = "<x:xmpmeta><rdf:RDF><rdf:Description GCamera:MicroVideo=\"1\" GCamera:MicroVideoOffset=\"\(mp4.count)\" GCamera:MicroVideoPresentationTimestampUs=\"120000\"/></rdf:RDF></x:xmpmeta>"
        var combined = Data([0xFF, 0xD8])
        let xmpBytes = Data(xmp.utf8)
        let segLen = UInt16(xmpBytes.count + 2)
        combined.append(contentsOf: [0xFF, 0xE1, UInt8(segLen >> 8), UInt8(segLen & 0xFF)])
        combined.append(xmpBytes)
        combined.append(jpeg.subdata(in: 2..<jpeg.count))
        combined.append(mp4)

        let extracted = AndroidMotionPhotoParser.extract(from: combined)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted?.format, .androidMicroVideoV1)
        XCTAssertEqual(extracted?.presentationTimestampUs, 120000)
        XCTAssertEqual(extracted?.videoData, mp4)
    }

    func testExtractsSamsungMotionPhotoAndTrimsSEFT() {
        let jpeg = makeTestJPEGWithEXIF()
        let mp4 = makeMinimalMP4(brand: "mp42", payloadSize: 500)
        let seftTrailer = Data("SEFTheader_garbage_123456".utf8)
        var combined = jpeg
        combined.append(Data("MotionPhoto_Data".utf8))
        combined.append(mp4)
        combined.append(seftTrailer)

        let extracted = AndroidMotionPhotoParser.extract(from: combined)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted?.format, .samsungMotionPhoto)
        XCTAssertEqual(extracted?.videoData, mp4)
    }

    func testSkipsAPP1FakeEOIAndExtractsTrailingMP4() {
        let jpeg = makeTestJPEGWithEXIF(embeddedThumbnailFakeEOI: true)
        let mp4 = makeMinimalMP4(brand: "mp42", payloadSize: 450)
        var combined = jpeg
        combined.append(mp4)

        let extracted = AndroidMotionPhotoParser.extract(from: combined)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted?.format, .androidAppendedMP4)
        XCTAssertEqual(extracted?.videoData, mp4)
        XCTAssertEqual(extracted?.stillImageData.count, jpeg.count)
    }

    func testExtractsMultilinePixelMotionPhotoV2XMP() {
        let jpeg = makeTestJPEGWithEXIF()
        let mp4 = makeMinimalMP4(brand: "mp42", payloadSize: 520)
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:GCamera="http://ns.google.com/photos/1.0/camera/"
            xmlns:Container="http://ns.google.com/photos/1.0/container/"
            xmlns:Item="http://ns.google.com/photos/1.0/container/item/"
            GCamera:MotionPhoto="1"
            GCamera:MotionPhotoVersion="1"
            GCamera:MotionPhotoPresentationTimestampUs="420000">
           <Container:Directory>
            <rdf:Seq>
             <rdf:li rdf:parseType="Resource">
              <Container:Item
                Item:Mime="image/jpeg"
                Item:Semantic="Primary"
                Item:Length="0"
                Item:Padding="0"/>
             </rdf:li>
             <rdf:li rdf:parseType="Resource">
              <Container:Item
                Item:Mime="video/mp4"
                Item:Semantic="MotionPhoto"
                Item:Length="\(mp4.count)"
                Item:Padding="0"/>
             </rdf:li>
            </rdf:Seq>
           </Container:Directory>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
        var combined = Data([0xFF, 0xD8])
        let xmpBytes = Data(xmp.utf8)
        let segLen = UInt16(xmpBytes.count + 2)
        combined.append(contentsOf: [0xFF, 0xE1, UInt8(segLen >> 8), UInt8(segLen & 0xFF)])
        combined.append(xmpBytes)
        combined.append(jpeg.subdata(in: 2..<jpeg.count))
        combined.append(mp4)

        let extracted = AndroidMotionPhotoParser.extract(from: combined)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted?.format, .androidMotionPhotoV2)
        XCTAssertEqual(extracted?.presentationTimestampUs, 420000)
        XCTAssertEqual(extracted?.videoData, mp4)
    }

    func testDeepScanExtractsTrailingMP4WithLargeGapAnd3GPBrand() {
        let jpeg = makeTestJPEGWithEXIF()
        let mp4 = makeMinimalMP4(brand: "3gp4", payloadSize: 480)
        var combined = jpeg
        combined.append(Data(repeating: 0x55, count: 10 * 1024)) // > 4 KB gap before MP4
        combined.append(mp4)

        let extracted = AndroidMotionPhotoParser.extract(from: combined)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted?.format, .androidAppendedMP4)
        XCTAssertEqual(extracted?.videoData, mp4)
        XCTAssertEqual(extracted?.stillImageData.count, jpeg.count)
    }
}
