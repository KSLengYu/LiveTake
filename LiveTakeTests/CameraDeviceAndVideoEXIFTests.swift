import XCTest
import AVFoundation
import CoreGraphics
import CoreLocation
import UIKit
@testable import LiveTake

final class CameraDeviceAndVideoEXIFTests: XCTestCase {
    func testNormalizesDJICodesAndCameraModels() {
        let djiAction5 = CameraDeviceCatalog.normalize(make: "DJI", model: "DJI004")
        XCTAssertEqual(djiAction5.brand, .dji)
        XCTAssertEqual(djiAction5.displayName, "DJI Osmo Action 5 Pro")
        XCTAssertEqual(djiAction5.visualForm, .djiAction)
        XCTAssertFalse(djiAction5.isUnknown)
        XCTAssertFalse(djiAction5.isPhoneOrTablet)

        let redmiK50 = CameraDeviceCatalog.normalize(make: "Xiaomi", model: "22041211AC")
        XCTAssertEqual(redmiK50.brand, .xiaomi)
        XCTAssertEqual(redmiK50.displayName, "Redmi K50")
        XCTAssertTrue(redmiK50.isPhoneOrTablet)

        let djiAC004 = CameraDeviceCatalog.normalize(make: nil, model: "AC004")
        XCTAssertEqual(djiAC004.displayName, "DJI Osmo Action 5 Pro")

        let djiPocket3 = CameraDeviceCatalog.normalize(make: "DJI", model: "OT310")
        XCTAssertEqual(djiPocket3.displayName, "DJI Osmo Pocket 3")
        XCTAssertEqual(djiPocket3.visualForm, .djiPocket)

        let djiMini4 = CameraDeviceCatalog.normalize(make: "DJI", model: "FC8482")
        XCTAssertEqual(djiMini4.displayName, "DJI Mini 4 Pro")
        XCTAssertEqual(djiMini4.visualForm, .djiDrone)

        let sonyA7M4 = CameraDeviceCatalog.normalize(make: "SONY", model: "ILCE-7M4")
        XCTAssertEqual(sonyA7M4.brand, .sony)
        XCTAssertEqual(sonyA7M4.displayName, "Sony α7 IV")
        XCTAssertEqual(sonyA7M4.visualForm, .mirrorlessDSLR)

        let nikonZ8 = CameraDeviceCatalog.normalize(make: "NIKON CORPORATION", model: "NIKON Z 8")
        XCTAssertEqual(nikonZ8.brand, .nikon)
        XCTAssertEqual(nikonZ8.displayName, "Nikon Z8")

        let iphone18PM = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone 18 Pro Max")
        XCTAssertEqual(iphone18PM.brand, .apple)
        XCTAssertEqual(iphone18PM.displayName, "iPhone 18 Pro Max")
        XCTAssertEqual(iphone18PM.visualForm, .iphoneProBar)

        let iphone16Plus = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone 16 Plus")
        XCTAssertEqual(iphone16Plus.brand, .apple)
        XCTAssertEqual(iphone16Plus.displayName, "iPhone 16 Plus")
        XCTAssertEqual(iphone16Plus.visualForm, .iphoneDualVertical)

        let iphone16PMHW = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone17,2")
        XCTAssertEqual(iphone16PMHW.brand, .apple)
        XCTAssertEqual(iphone16PMHW.displayName, "iPhone 16 Pro Max")
        XCTAssertEqual(iphone16PMHW.visualForm, .iphoneProSquare)

        let unknown = CameraDeviceCatalog.normalize(make: nil, model: "   ")
        XCTAssertTrue(unknown.isUnknown)
        XCTAssertEqual(unknown.displayName, "无拍摄设备")
        XCTAssertEqual(unknown.visualForm, .none)
        XCTAssertFalse(unknown.allowOnlineProductLookup)

        // Screenshot edge cases: garbage / placeholder / concatenated DJI / firmware Insta360 / Honor / future iPhone
        for garbage in ["--", "---", "Default Phone", "Unknown", "jVG4bOPrysZgKKabCdEfGh", "abc123def456+789="] {
            let dev = CameraDeviceCatalog.normalize(make: nil, model: garbage)
            XCTAssertTrue(dev.isUnknown, "Expected \(garbage) to map to unknownDevice, got \(dev.displayName)")
            XCTAssertEqual(dev.displayName, "无拍摄设备")
            XCTAssertFalse(dev.allowOnlineProductLookup)
        }

        let djiConcat = CameraDeviceCatalog.normalize(make: "DJI", model: "DJI OsmoAction4")
        XCTAssertEqual(djiConcat.displayName, "DJI Osmo Action 4")
        XCTAssertTrue(djiConcat.allowOnlineProductLookup)

        let instaGo3 = CameraDeviceCatalog.normalize(make: "Insta360", model: "Insta360 Go3.PH1234")
        XCTAssertEqual(instaGo3.displayName, "Insta360 GO 3")
        XCTAssertEqual(instaGo3.brand, .insta360)

        let honorPlay40 = CameraDeviceCatalog.normalize(make: "HONOR", model: "WDY-AN00")
        XCTAssertEqual(honorPlay40.brand, .honor)
        XCTAssertEqual(honorPlay40.displayName, "HONOR Play 40")

        let samsungJ3 = CameraDeviceCatalog.normalize(make: "Samsung", model: "SM-J330F")
        XCTAssertEqual(samsungJ3.displayName, "Galaxy J3 (2017)")

        let futureIPhone = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone 20 Pro Max")
        XCTAssertEqual(futureIPhone.displayName, "iPhone 20 Pro Max")
        XCTAssertFalse(futureIPhone.allowOnlineProductLookup)

        let bareIPhone = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone")
        XCTAssertEqual(bareIPhone.displayName, "iPhone")
        XCTAssertTrue(bareIPhone.allowOnlineProductLookup)
        XCTAssertEqual(
            DeviceProductPhotoService.searchQueries(for: bareIPhone).first,
            "Apple iPhone 2G 2007 official product"
        )
    }

    func testLensModelFallbackInfersDeviceWhenMakeModelMissing() {
        let missingMakeModel = CameraDeviceCatalog.normalize(
            make: nil,
            model: nil,
            software: nil,
            lensModel: "iPhone 16 Pro Max back triple camera 6.765mm f/1.78"
        )
        XCTAssertEqual(missingMakeModel.brand, .apple)
        XCTAssertEqual(missingMakeModel.displayName, "iPhone 16 Pro Max")
        XCTAssertFalse(missingMakeModel.isUnknown)
        XCTAssertTrue(missingMakeModel.allowOnlineProductLookup)

        let garbageIdentity = CameraDeviceCatalog.normalize(
            make: "--",
            model: "Default Phone",
            software: nil,
            lensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78"
        )
        XCTAssertEqual(garbageIdentity.brand, .apple)
        XCTAssertEqual(garbageIdentity.displayName, "iPhone 15 Pro")
        XCTAssertFalse(garbageIdentity.isUnknown)

        let bareUpgradedByLens = CameraDeviceCatalog.normalize(
            make: "Apple",
            model: "iPhone",
            software: nil,
            lensModel: "iPhone 14 Pro back triple camera 6.86mm f/1.78"
        )
        XCTAssertEqual(bareUpgradedByLens.brand, .apple)
        XCTAssertEqual(bareUpgradedByLens.displayName, "iPhone 14 Pro")

        let ricohGR3 = CameraDeviceCatalog.normalize(
            make: nil,
            model: nil,
            software: nil,
            lensModel: "GR LENS 18.3mm F2.8"
        )
        XCTAssertEqual(ricohGR3.brand, .ricoh)
        XCTAssertEqual(ricohGR3.displayName, "RICOH GR III")
        XCTAssertTrue(ricohGR3.allowOnlineProductLookup)

        let sonyMount = CameraDeviceCatalog.normalize(
            make: nil,
            model: nil,
            software: nil,
            lensModel: "FE 35mm F1.4 GM"
        )
        XCTAssertEqual(sonyMount.brand, .sony)
        XCTAssertEqual(sonyMount.displayName, "Sony 相机")
        XCTAssertFalse(sonyMount.allowOnlineProductLookup)
        XCTAssertFalse(sonyMount.isUnknown)
    }

    func testInspectsRealQuickTimeVideoMetadataWithoutJPEGError() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeVideoEXIF_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let movURL = dir.appendingPathComponent("DJI_20260101_0001.MOV")
        let writer = try AVAssetWriter(outputURL: movURL, fileType: .mov)

        func qtItem(_ key: String, value: String) -> AVMutableMetadataItem {
            let item = AVMutableMetadataItem()
            item.keySpace = .quickTimeMetadata
            item.key = key as NSString
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }

        writer.metadata = [
            qtItem("com.apple.quicktime.make", value: "DJI"),
            qtItem("com.apple.quicktime.model", value: "DJI004"),
            qtItem("com.apple.quicktime.location.ISO6709", value: "+31.2304+121.4737+015.0/")
        ]

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 128,
            AVVideoHeightKey: 96
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 128,
                kCVPixelBufferHeightKey as String: 96
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for idx in 0..<8 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            if let pb {
                adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(idx), timescale: 30))
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        let fileSize = (try FileManager.default.attributesOfItem(atPath: movURL.path)[.size] as? NSNumber)?.int64Value
        let summary = await EXIFInspector.inspectVideo(
            asset: AVURLAsset(url: movURL),
            resourceFilename: "DJI_20260101_0001.MOV",
            resourceFileSize: fileSize,
            fallbackDate: nil,
            fallbackLocation: nil
        )

        XCTAssertTrue(summary.isVideo)
        XCTAssertEqual(summary.cameraTitle, "DJI Osmo Action 5 Pro")
        XCTAssertEqual(summary.normalizedDevice.brand, .dji)
        XCTAssertEqual(summary.normalizedDevice.visualForm, .djiAction)
        XCTAssertTrue(summary.formatDescription?.contains("H.264") == true)
        XCTAssertFalse(summary.formatDescription?.contains("JPEG") == true)
        XCTAssertEqual(summary.pixelWidth, 128)
        XCTAssertEqual(summary.pixelHeight, 96)
        XCTAssertGreaterThan(summary.frameRate ?? 0, 0)
        XCTAssertEqual(summary.coordinate?.latitude ?? 0, 31.2304, accuracy: 0.001)
        XCTAssertEqual(summary.coordinate?.longitude ?? 0, 121.4737, accuracy: 0.001)
    }

    func testDeviceCategoryGroupingSeparatesModelsAndPlacesUnknownLast() {
        let descriptors: [AssetDeviceDescriptor] = [
            AssetDeviceDescriptor(localIdentifier: "1", make: nil, model: nil, software: nil),
            AssetDeviceDescriptor(localIdentifier: "2", make: "Apple", model: "iPhone 18 Pro Max", software: nil),
            AssetDeviceDescriptor(localIdentifier: "3", make: "Apple", model: "iPhone 18 Pro Max", software: nil),
            AssetDeviceDescriptor(localIdentifier: "4", make: "Apple", model: "iPhone 16 Plus", software: nil),
            AssetDeviceDescriptor(localIdentifier: "5", make: "DJI", model: "DJI004", software: nil),
            AssetDeviceDescriptor(localIdentifier: "6", make: nil, model: "", software: nil),
            AssetDeviceDescriptor(
                localIdentifier: "7",
                make: "--",
                model: "Default Phone",
                software: nil,
                lensModel: "iPhone 18 Pro Max back triple camera 6.765mm f/1.78"
            )
        ]

        let buckets = DeviceCategoryIndexer.buildBuckets(from: descriptors)
        XCTAssertEqual(buckets.count, 4)

        // Most numerous concrete device first; unknown always last
        XCTAssertEqual(buckets.first?.device.displayName, "iPhone 18 Pro Max")
        XCTAssertEqual(buckets.first?.count, 3)
        XCTAssertEqual(buckets.last?.device.displayName, "无拍摄设备")
        XCTAssertEqual(buckets.last?.count, 2)

        let names = Set(buckets.map(\.device.displayName))
        XCTAssertTrue(names.contains("iPhone 16 Plus"))
        XCTAssertTrue(names.contains("DJI Osmo Action 5 Pro"))
    }

    func testProductPhotoQueryGenerationAndWhiteCornerScoring() {
        let sony = CameraDeviceCatalog.normalize(make: "SONY", model: "ILCE-7M4")
        let sonyQueries = DeviceProductPhotoService.searchQueries(for: sony)
        XCTAssertEqual(sonyQueries.first, "Sony a7 IV camera official product")
        XCTAssertFalse(sonyQueries.contains(where: { $0.hasSuffix(" png") }))

        let dji = CameraDeviceCatalog.normalize(make: "DJI", model: "DJI004")
        let djiQueries = DeviceProductPhotoService.searchQueries(for: dji)
        XCTAssertEqual(djiQueries.first, "DJI Osmo Action 5 Pro official product")
        let djiURL = DeviceProductPhotoService.candidateURL(forQuery: djiQueries[0])
        XCTAssertEqual(djiURL?.host, "tse1.mm.bing.net")

        func makeSolidImage(red: CGFloat, green: CGFloat, blue: CGFloat) -> UIImage {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160))
            return renderer.image { ctx in
                UIColor(red: red, green: green, blue: blue, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            }
        }

        let darkImg = makeSolidImage(red: 0.08, green: 0.06, blue: 0.05)
        XCTAssertFalse(DeviceProductPhotoService.auditProductImage(darkImg).accepted)

        // Fake PNG checkerboard (white + gray grid) must be rejected
        let checkerboard = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            for row in 0..<16 {
                for col in 0..<16 {
                    let isGray = (row + col) % 2 == 0
                    UIColor(white: isGray ? 0.78 : 1.0, alpha: 1).setFill()
                    ctx.fill(CGRect(x: col * 10, y: row * 10, width: 10, height: 10))
                }
            }
        }
        XCTAssertFalse(DeviceProductPhotoService.auditProductImage(checkerboard).accepted)

        // Flat neon-green phone clipart on white must be rejected
        let neonClipart = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            UIColor(red: 0.0, green: 1.0, blue: 0.0, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 50, y: 20, width: 60, height: 120))
        }
        XCTAssertFalse(DeviceProductPhotoService.auditProductImage(neonClipart).accepted)

        // Shaded metallic product silhouette centered on pure white studio background must pass
        let studioProduct = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            for i in 0..<100 {
                let shade = 0.15 + 0.65 * (CGFloat(i) / 100.0)
                UIColor(white: shade, alpha: 1.0).setFill()
                ctx.fill(CGRect(x: 45, y: 25 + i, width: 70, height: 1))
            }
        }
        let studioAudit = DeviceProductPhotoService.auditProductImage(studioProduct)
        XCTAssertTrue(studioAudit.accepted, "Expected studio render to pass, reason: \(studioAudit.reason ?? "nil")")
        XCTAssertGreaterThanOrEqual(studioAudit.score, 0.90)

        // Transparent PNG cutout with shaded phone must pass (white-composited before audit)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let transparentPhone = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160), format: format).image { ctx in
            for i in 0..<100 {
                let shade = 0.12 + 0.65 * (CGFloat(i) / 100.0)
                UIColor(white: shade, alpha: 1.0).setFill()
                ctx.fill(CGRect(x: 45, y: 25 + i, width: 70, height: 1))
            }
        }
        let transparentAudit = DeviceProductPhotoService.auditProductImage(transparentPhone, isPhone: true)
        XCTAssertTrue(transparentAudit.accepted, "Expected transparent cutout PNG to pass, reason: \(transparentAudit.reason ?? "nil")")

        // White studio product with soft gray drop shadow at the bottom edge must NOT trigger false checkerboard rejection
        let shadowStudio = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            UIColor(white: 0.78, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 10, y: 150, width: 140, height: 6))
            for i in 0..<100 {
                let shade = 0.15 + 0.65 * (CGFloat(i) / 100.0)
                UIColor(white: shade, alpha: 1.0).setFill()
                ctx.fill(CGRect(x: 45, y: 25 + i, width: 70, height: 1))
            }
        }
        let shadowAudit = DeviceProductPhotoService.auditProductImage(shadowStudio, isPhone: true)
        XCTAssertTrue(shadowAudit.accepted, "Expected studio render with bottom shadow to pass, reason: \(shadowAudit.reason ?? "nil")")

        // Multi-device lineup (4 phones side by side) must be rejected when isPhone == true
        let lineupImage = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            for colIdx in 0..<4 {
                let x = 14 + colIdx * 36
                for i in 0..<96 {
                    let shade = 0.15 + 0.65 * (CGFloat(i) / 96.0)
                    UIColor(white: shade, alpha: 1.0).setFill()
                    ctx.fill(CGRect(x: x, y: 30 + i, width: 22, height: 1))
                }
            }
        }
        let lineupAudit = DeviceProductPhotoService.auditProductImage(lineupImage, isPhone: true)
        XCTAssertFalse(lineupAudit.accepted)
        XCTAssertEqual(lineupAudit.reason, "multi_device_lineup")
    }

    func testGSMArenaSlugMappingAndBingCandidateRanking() {
        let iphone16PM = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone 16 Pro Max")
        XCTAssertEqual(DeviceProductPhotoService.gsmarenaSlugCandidates(for: iphone16PM), ["apple-iphone-16-pro-max"])

        let iphone14PM = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone 14 Pro Max")
        XCTAssertEqual(DeviceProductPhotoService.gsmarenaSlugCandidates(for: iphone14PM), ["apple-iphone-14-pro-max-"])

        let iphone6 = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone 6")
        XCTAssertEqual(DeviceProductPhotoService.gsmarenaSlugCandidates(for: iphone6), ["apple-iphone-6-4"])

        let iphoneSE1 = CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone SE (1st generation)")
        XCTAssertEqual(DeviceProductPhotoService.gsmarenaSlugCandidates(for: iphoneSE1), ["apple-iphone-5se-ofic"])

        let pura80 = CameraDeviceCatalog.normalize(make: "HUAWEI", model: "Pura 80")
        XCTAssertTrue(DeviceProductPhotoService.gsmarenaSlugCandidates(for: pura80).contains("huawei-pura80"))

        let redmiK50 = CameraDeviceCatalog.normalize(make: "Xiaomi", model: "22041211AC")
        XCTAssertTrue(DeviceProductPhotoService.gsmarenaSlugCandidates(for: redmiK50).contains("xiaomi-redmi-k50"))

        let sony = CameraDeviceCatalog.normalize(make: "SONY", model: "ILCE-7M4")
        XCTAssertFalse(sony.isPhoneOrTablet)
        XCTAssertEqual(DeviceProductPhotoService.gsmarenaSlugCandidates(for: sony), [])

        let syntheticHTML = """
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://image.shutterstock.com/z/iphone-6.jpg&quot;,&quot;turl&quot;:&quot;https://tse1.mm.bing.net/th?id=1&quot;,&quot;t&quot;:&quot;iPhone 6 vector&quot;}"></a>
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://example.com/iphone6-all-colors.jpg&quot;,&quot;turl&quot;:&quot;https://tse1.mm.bing.net/th?id=2&quot;,&quot;t&quot;:&quot;Apple iPhone 6 all colors lineup&quot;}"></a>
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://m.media-amazon.com/images/iphone15pro.jpg&quot;,&quot;turl&quot;:&quot;https://tse1.mm.bing.net/th?id=3&quot;,&quot;t&quot;:&quot;Apple iPhone 15 Pro Studio&quot;}"></a>
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://fdn2.gsmarena.com/vv/pics/apple/apple-iphone-6-1.jpg&quot;,&quot;turl&quot;:&quot;https://tse1.mm.bing.net/th?id=4&quot;,&quot;t&quot;:&quot;Apple iPhone 6 official gallery&quot;}"></a>
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://fdn2.gsmarena.com/vv/bigpic/apple-iphone-6-4.jpg&quot;,&quot;turl&quot;:&quot;https://tse1.mm.bing.net/th?id=5&quot;,&quot;t&quot;:&quot;Apple iPhone 6 specs&quot;}"></a>
        """
        let parsed = DeviceProductPhotoService.parseBingAsyncCandidates(html: syntheticHTML)
        XCTAssertEqual(parsed.count, 5)

        let ranked = DeviceProductPhotoService.rankCandidates(parsed, for: iphone6)
        XCTAssertEqual(ranked.count, 3)
        XCTAssertEqual(ranked.first?.murl, "https://fdn2.gsmarena.com/vv/bigpic/apple-iphone-6-4.jpg")
        XCTAssertEqual(ranked.last?.murl, "https://m.media-amazon.com/images/iphone15pro.jpg")
    }

    func testBrandLogoURLMappingRankingAndAudit() {
        for brand in CameraBrand.allCases where brand != .other && brand != .unknown {
            let url = DeviceBrandLogoService.officialLogoURL(for: brand)
            XCTAssertNotNil(url, "Missing official logo URL for \(brand.rawValue)")
            XCTAssertEqual(url?.host, "upload.wikimedia.org")
        }
        XCTAssertNil(DeviceBrandLogoService.officialLogoURL(for: .other))
        XCTAssertNil(DeviceBrandLogoService.officialLogoURL(for: .unknown))

        let sony = CameraDeviceCatalog.normalize(make: "SONY", model: "ILCE-7M4")
        XCTAssertEqual(DeviceBrandLogoService.cacheKey(for: sony), "sony")

        let pentax = CameraDeviceCatalog.normalize(make: "PENTAX", model: "K-1")
        XCTAssertEqual(DeviceBrandLogoService.cacheKey(for: pentax), "other_pentax")
        XCTAssertNil(DeviceBrandLogoService.cacheKey(for: CameraDeviceCatalog.unknownDevice))

        let candidates = [
            ProductImageCandidate(
                murl: "https://image.shutterstock.com/pentax-logo.jpg",
                turl: "https://tse1.mm.bing.net/th?id=1",
                title: "Pentax logo vector",
                purl: "",
                score: 0
            ),
            ProductImageCandidate(
                murl: "https://w7.pngwing.com/pngs/123/pentax.png",
                turl: "https://tse1.mm.bing.net/th?id=2",
                title: "Pentax transparent PNG",
                purl: "",
                score: 0
            ),
            ProductImageCandidate(
                murl: "https://example.com/camera-blog/pentax-review.jpg",
                turl: "https://tse1.mm.bing.net/th?id=3",
                title: "Pentax K-1 photo",
                purl: "",
                score: 0
            ),
            ProductImageCandidate(
                murl: "https://upload.wikimedia.org/wikipedia/commons/thumb/8/81/Pentax_Logo.svg/250px-Pentax_Logo.svg.png",
                turl: "https://tse1.mm.bing.net/th?id=4",
                title: "Pentax Logo",
                purl: "",
                score: 0
            )
        ]
        let ranked = DeviceBrandLogoService.rankLogoCandidates(candidates, brandName: "PENTAX")
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked.first?.murl, "https://upload.wikimedia.org/wikipedia/commons/thumb/8/81/Pentax_Logo.svg/250px-Pentax_Logo.svg.png")

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false

        // Wide transparent wordmark logo (e.g. Canon / Sony / Hasselblad proportions)
        let wideWordmark = UIGraphicsImageRenderer(size: CGSize(width: 250, height: 48), format: format).image { ctx in
            UIColor(red: 0.78, green: 0.08, blue: 0.12, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 20, y: 10, width: 210, height: 28))
        }
        let wordmarkAudit = DeviceBrandLogoService.auditBrandLogo(wideWordmark)
        XCTAssertTrue(wordmarkAudit.accepted, "Expected wide wordmark to pass, reason: \(wordmarkAudit.reason ?? "nil")")

        // Solid red square icon with white emblem (Leica / Nikon / Xiaomi badge style)
        let squareBadge = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            UIColor(red: 0.86, green: 0.08, blue: 0.14, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 45, y: 45, width: 70, height: 70))
        }
        let squareAudit = DeviceBrandLogoService.auditBrandLogo(squareBadge)
        XCTAssertTrue(squareAudit.accepted, "Expected solid square brand badge to pass, reason: \(squareAudit.reason ?? "nil")")

        // Blank solid white square must be rejected
        let blankWhite = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
        }
        XCTAssertFalse(DeviceBrandLogoService.auditBrandLogo(blankWhite).accepted)

        // Fake PNG checkerboard must be rejected
        let checkerboard = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { ctx in
            for row in 0..<16 {
                for col in 0..<16 {
                    let isGray = (row + col) % 2 == 0
                    UIColor(white: isGray ? 0.78 : 1.0, alpha: 1).setFill()
                    ctx.fill(CGRect(x: col * 10, y: row * 10, width: 10, height: 10))
                }
            }
        }
        XCTAssertFalse(DeviceBrandLogoService.auditBrandLogo(checkerboard).accepted)
    }

    func testTimelineScrubberMathAndDateFormatting() {
        // Row-start index alignment and clamping
        XCTAssertEqual(TimelineScrubberMath.rowStartIndex(forProgress: 0.0, count: 10, columns: 3), 0)
        XCTAssertEqual(TimelineScrubberMath.rowStartIndex(forProgress: 1.0, count: 10, columns: 3), 9)
        XCTAssertEqual(TimelineScrubberMath.rowStartIndex(forProgress: -0.5, count: 10, columns: 3), 0)
        XCTAssertEqual(TimelineScrubberMath.rowStartIndex(forProgress: 1.5, count: 10, columns: 3), 9)
        XCTAssertEqual(TimelineScrubberMath.rowStartIndex(forProgress: 0.5, count: 0, columns: 3), 0)
        for p in stride(from: 0.0, through: 1.0, by: 0.1) {
            let idx = TimelineScrubberMath.rowStartIndex(forProgress: p, count: 31, columns: 3)
            XCTAssertEqual(idx % 3, 0)
        }

        // Scroll progress normalization
        XCTAssertEqual(TimelineScrubberMath.scrollProgress(contentMinY: 0, contentHeight: 2000, viewportHeight: 500), 0.0, accuracy: 0.001)
        XCTAssertEqual(TimelineScrubberMath.scrollProgress(contentMinY: 40, contentHeight: 2000, viewportHeight: 500), 0.0, accuracy: 0.001)
        XCTAssertEqual(TimelineScrubberMath.scrollProgress(contentMinY: -750, contentHeight: 2000, viewportHeight: 500), 0.5, accuracy: 0.001)
        XCTAssertEqual(TimelineScrubberMath.scrollProgress(contentMinY: -1500, contentHeight: 2000, viewportHeight: 500), 1.0, accuracy: 0.001)
        XCTAssertEqual(TimelineScrubberMath.scrollProgress(contentMinY: -200, contentHeight: 400, viewportHeight: 500), 0.0, accuracy: 0.001)

        // Date bubble formatting
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 19, minute: 0))!
        let todayDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 8, minute: 30))!
        let yesterdayDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 21, minute: 15))!
        let olderDate = cal.date(from: DateComponents(year: 2024, month: 8, day: 19, hour: 14, minute: 0))!

        let todayBubble = TimelineScrubberMath.formattedBubbleText(for: todayDate, now: now, calendar: cal)
        XCTAssertEqual(todayBubble.primary, "今天")
        XCTAssertNotNil(todayBubble.secondary)

        let yesterdayBubble = TimelineScrubberMath.formattedBubbleText(for: yesterdayDate, now: now, calendar: cal)
        XCTAssertEqual(yesterdayBubble.primary, "昨天")
        XCTAssertNotNil(yesterdayBubble.secondary)

        let olderBubble = TimelineScrubberMath.formattedBubbleText(for: olderDate, now: now, calendar: cal)
        XCTAssertEqual(olderBubble.primary, "2024年8月")
        XCTAssertEqual(olderBubble.secondary, "19日")

        let nilBubble = TimelineScrubberMath.formattedBubbleText(for: nil, now: now, calendar: cal)
        XCTAssertEqual(nilBubble.primary, "未知日期")
        XCTAssertNil(nilBubble.secondary)

        // PhotoDetailView header title formatting
        let detailParts = PhotoDetailView.headerTitleParts(for: todayDate, calendar: cal)
        XCTAssertEqual(detailParts.dateLine, "2026年12月17日")
        XCTAssertEqual(detailParts.timeLine, "08:30")

        let detailNil = PhotoDetailView.headerTitleParts(for: nil, calendar: cal)
        XCTAssertEqual(detailNil.dateLine, "照片详情")
        XCTAssertNil(detailNil.timeLine)
    }
}
