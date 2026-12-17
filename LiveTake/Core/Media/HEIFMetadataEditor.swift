import Foundation
import CoreGraphics
import CoreLocation
import ImageIO
import UniformTypeIdentifiers

enum OutputImageFormat: String, CaseIterable, Identifiable, Sendable {
    case keepOriginal = "保持原格式"
    case heic = "HEIF (.heic)"
    case jpeg = "JPEG (.jpg)"

    var id: String { rawValue }
}

struct CameraPreset: Identifiable, Sendable {
    let id: String
    let displayName: String
    let make: String
    let model: String
    let lensMake: String
    let lensModel: String
    let fNumberText: String
    let focalLengthText: String
    let focalLength35mmText: String

    static let all: [CameraPreset] = [
        CameraPreset(
            id: "iphone16pro",
            displayName: "iPhone 16 Pro · 24mm ƒ/1.78",
            make: "Apple",
            model: "iPhone 16 Pro",
            lensMake: "Apple",
            lensModel: "iPhone 16 Pro back triple camera 6.765mm f/1.78",
            fNumberText: "1.78",
            focalLengthText: "6.765",
            focalLength35mmText: "24"
        ),
        CameraPreset(
            id: "leica_q3",
            displayName: "Leica Q3 · 28mm ƒ/1.7",
            make: "Leica Camera AG",
            model: "LEICA Q3",
            lensMake: "Leica",
            lensModel: "SUMMILUX 1:1.7/28 ASPH.",
            fNumberText: "1.7",
            focalLengthText: "28",
            focalLength35mmText: "28"
        ),
        CameraPreset(
            id: "fuji_x100vi",
            displayName: "FUJIFILM X100VI · 35mm ƒ/2",
            make: "FUJIFILM",
            model: "X100VI",
            lensMake: "FUJIFILM",
            lensModel: "FUJINON LENS 23mm F2",
            fNumberText: "2.0",
            focalLengthText: "23",
            focalLength35mmText: "35"
        ),
        CameraPreset(
            id: "sony_a7m4",
            displayName: "Sony A7M4 · 35mm ƒ/1.4 GM",
            make: "SONY",
            model: "ILCE-7M4",
            lensMake: "Sony",
            lensModel: "FE 35mm F1.4 GM",
            fNumberText: "1.4",
            focalLengthText: "35",
            focalLength35mmText: "35"
        ),
        CameraPreset(
            id: "ricoh_gr3",
            displayName: "RICOH GR III · 28mm ƒ/2.8",
            make: "RICOH IMAGING COMPANY, LTD.",
            model: "RICOH GR III",
            lensMake: "RICOH",
            lensModel: "GR LENS 18.3mm F2.8",
            fNumberText: "2.8",
            focalLengthText: "18.3",
            focalLength35mmText: "28"
        )
    ]
}

struct EditablePhotoMetadata: Sendable, Equatable {
    // Date & Time
    var hasDateTaken: Bool = false
    var dateTaken: Date = Date()
    var timeZoneOffset: String = HEIFMetadataEditor.currentTimeZoneOffsetString()

    // Location
    var hasLocation: Bool = false
    var latitudeText: String = ""
    var longitudeText: String = ""
    var altitudeText: String = ""

    // Camera & Lens
    var make: String = ""
    var model: String = ""
    var lensMake: String = ""
    var lensModel: String = ""
    var software: String = ""

    // Exposure & Optics
    var fNumberText: String = ""
    var shutterText: String = ""
    var isoText: String = ""
    var focalLengthText: String = ""
    var focalLength35mmText: String = ""
    var exposureBiasText: String = ""
    var whiteBalanceMode: Int = -1 // -1 = none/clear, 0 = auto, 1 = manual
    var flashMode: Int = -1        // -1 = none/clear, 0 = off, 1 = fired

    // Text & Rights
    var imageDescription: String = ""
    var artist: String = ""
    var copyright: String = ""
    var userComment: String = ""

    // Source summary
    var sourceFormat: String = "HEIC"
    var pixelWidth: Int?
    var pixelHeight: Int?
    var fileSizeBytes: Int64?
    var makerAppleContentID: String?

    var parsedCoordinate: CLLocationCoordinate2D? {
        guard hasLocation,
              let lat = Double(latitudeText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let lon = Double(longitudeText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (-90.0...90.0).contains(lat),
              (-180.0...180.0).contains(lon),
              !(lat == 0 && lon == 0) else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var parsedAltitude: Double? {
        let cleaned = altitudeText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }

    var parsedExposureTime: Double? {
        Self.parseShutterSpeed(shutterText)
    }

    mutating func applyPreset(_ preset: CameraPreset) {
        make = preset.make
        model = preset.model
        lensMake = preset.lensMake
        lensModel = preset.lensModel
        fNumberText = preset.fNumberText
        focalLengthText = preset.focalLengthText
        focalLength35mmText = preset.focalLength35mmText
    }

    mutating func stripPrivacyFields() {
        hasLocation = false
        latitudeText = ""
        longitudeText = ""
        altitudeText = ""
        artist = ""
        copyright = ""
        userComment = ""
        imageDescription = ""
    }

    static func parseShutterSpeed(_ raw: String) -> Double? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.hasSuffix("s") {
            cleaned.removeLast()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return nil }
        if cleaned.contains("/") {
            let parts = cleaned.split(separator: "/").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2,
                  let num = Double(parts[0]),
                  let den = Double(parts[1]),
                  num > 0, den > 0 else {
                return nil
            }
            return num / den
        }
        guard let val = Double(cleaned), val > 0 else { return nil }
        return val
    }

    static func formatShutterSpeed(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        if seconds >= 0.5 {
            if abs(seconds - seconds.rounded()) < 0.001 {
                return String(format: "%.0f", seconds)
            }
            return String(format: "%.2g", seconds)
        }
        let denom = Int((1.0 / seconds).rounded())
        if denom > 1 && abs((1.0 / Double(denom)) - seconds) / seconds < 0.03 {
            return "1/\(denom)"
        }
        return String(format: "%.4f", seconds)
    }
}

enum HEIFMetadataEditError: LocalizedError {
    case invalidImageSource
    case destinationCreationFailed(String)
    case finalizeFailed

    var errorDescription: String? {
        switch self {
        case .invalidImageSource:
            return "无法解析所选图片文件"
        case .destinationCreationFailed(let format):
            return "无法创建 \(format) 编码器"
        case .finalizeFailed:
            return "写入图片元数据失败"
        }
    }
}

enum HEIFMetadataEditor {
    static func readMetadata(
        from data: Data,
        fallbackDate: Date? = nil,
        fallbackLocation: CLLocation? = nil
    ) -> EditablePhotoMetadata {
        var meta = EditablePhotoMetadata(fileSizeBytes: Int64(data.count))
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            if let fallbackDate {
                meta.hasDateTaken = true
                meta.dateTaken = fallbackDate
            }
            if let fallbackLocation {
                applyCoordinate(fallbackLocation.coordinate, altitude: fallbackLocation.altitude, to: &meta)
            }
            return meta
        }

        if let uti = CGImageSourceGetType(source) as String?,
           let utType = UTType(uti) {
            meta.sourceFormat = utType.preferredFilenameExtension?.uppercased() ?? uti
        }

        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return meta
        }

        meta.pixelWidth = props[kCGImagePropertyPixelWidth as String] as? Int
        meta.pixelHeight = props[kCGImagePropertyPixelHeight as String] as? Int

        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let gps = props[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
        let iptc = props[kCGImagePropertyIPTCDictionary as String] as? [String: Any] ?? [:]
        let makerApple = props[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any] ?? [:]

        // Date & Time
        if let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
            ?? (exif[kCGImagePropertyExifDateTimeDigitized as String] as? String)
            ?? (tiff[kCGImagePropertyTIFFDateTime as String] as? String) {
            let offset = (exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String)
                ?? (exif[kCGImagePropertyExifOffsetTimeDigitized as String] as? String)
            if let parsed = EXIFInspector.parseExifDate(rawDate, offset: offset) {
                meta.hasDateTaken = true
                meta.dateTaken = parsed
            }
            if let offset, !offset.isEmpty {
                meta.timeZoneOffset = offset
            }
        } else if let fallbackDate {
            meta.hasDateTaken = true
            meta.dateTaken = fallbackDate
        }

        // GPS
        if let lat = doubleValue(gps[kCGImagePropertyGPSLatitude as String]),
           let lon = doubleValue(gps[kCGImagePropertyGPSLongitude as String]) {
            let latRef = (gps[kCGImagePropertyGPSLatitudeRef as String] as? String)?.uppercased() ?? "N"
            let lonRef = (gps[kCGImagePropertyGPSLongitudeRef as String] as? String)?.uppercased() ?? "E"
            let signedLat = latRef == "S" ? -abs(lat) : abs(lat)
            let signedLon = lonRef == "W" ? -abs(lon) : abs(lon)
            var alt: Double?
            if let rawAlt = doubleValue(gps[kCGImagePropertyGPSAltitude as String]) {
                let altRef = intValue(gps[kCGImagePropertyGPSAltitudeRef as String]) ?? 0
                alt = altRef == 1 ? -abs(rawAlt) : abs(rawAlt)
            }
            applyCoordinate(CLLocationCoordinate2D(latitude: signedLat, longitude: signedLon), altitude: alt, to: &meta)
        } else if let fallbackLocation {
            applyCoordinate(fallbackLocation.coordinate, altitude: fallbackLocation.altitude, to: &meta)
        }

        // Camera & Lens
        meta.make = (tiff[kCGImagePropertyTIFFMake as String] as? String) ?? ""
        meta.model = (tiff[kCGImagePropertyTIFFModel as String] as? String) ?? ""
        meta.lensMake = (exif[kCGImagePropertyExifLensMake as String] as? String) ?? ""
        meta.lensModel = (exif[kCGImagePropertyExifLensModel as String] as? String) ?? ""
        meta.software = (tiff[kCGImagePropertyTIFFSoftware as String] as? String) ?? ""

        // Exposure & Optics
        if let fNum = doubleValue(exif[kCGImagePropertyExifFNumber as String]), fNum > 0 {
            meta.fNumberText = formatCleanDecimal(fNum)
        }
        if let exp = doubleValue(exif[kCGImagePropertyExifExposureTime as String]), exp > 0 {
            meta.shutterText = EditablePhotoMetadata.formatShutterSpeed(exp)
        }
        if let isoArr = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Any],
           let first = isoArr.first, let iso = intValue(first), iso > 0 {
            meta.isoText = "\(iso)"
        } else if let iso = intValue(exif[kCGImagePropertyExifISOSpeedRatings as String]), iso > 0 {
            meta.isoText = "\(iso)"
        }
        if let fl = doubleValue(exif[kCGImagePropertyExifFocalLength as String]), fl > 0 {
            meta.focalLengthText = formatCleanDecimal(fl)
        }
        if let fl35 = intValue(exif[kCGImagePropertyExifFocalLenIn35mmFilm as String]), fl35 > 0 {
            meta.focalLength35mmText = "\(fl35)"
        }
        if let bias = doubleValue(exif[kCGImagePropertyExifExposureBiasValue as String]) {
            meta.exposureBiasText = formatCleanDecimal(bias)
        }
        if let wb = intValue(exif[kCGImagePropertyExifWhiteBalance as String]), (0...1).contains(wb) {
            meta.whiteBalanceMode = wb
        }
        if let flash = intValue(exif[kCGImagePropertyExifFlash as String]) {
            meta.flashMode = (flash & 0x1) != 0 ? 1 : 0
        }

        // Text & Rights
        meta.imageDescription = (tiff[kCGImagePropertyTIFFImageDescription as String] as? String)
            ?? (iptc[kCGImagePropertyIPTCCaptionAbstract as String] as? String)
            ?? ""
        meta.artist = (tiff[kCGImagePropertyTIFFArtist as String] as? String)
            ?? firstIPTCString(iptc[kCGImagePropertyIPTCByline as String])
            ?? ""
        meta.copyright = (tiff[kCGImagePropertyTIFFCopyright as String] as? String)
            ?? (iptc[kCGImagePropertyIPTCCopyrightNotice as String] as? String)
            ?? ""
        meta.userComment = (exif[kCGImagePropertyExifUserComment as String] as? String) ?? ""

        meta.makerAppleContentID = makerApple["17"] as? String
        return meta
    }

    static func rewriteImage(
        sourceData: Data,
        metadata: EditablePhotoMetadata,
        outputFormat: OutputImageFormat,
        assetIdentifier: String?,
        outputURL: URL
    ) throws -> (url: URL, uti: String) {
        guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil),
              let sourceType = CGImageSourceGetType(source) as String? else {
            throw HEIFMetadataEditError.invalidImageSource
        }

        let targetUTI: String
        switch outputFormat {
        case .keepOriginal:
            targetUTI = sourceType
        case .heic:
            targetUTI = UTType.heic.identifier
        case .jpeg:
            targetUTI = UTType.jpeg.identifier
        }

        let existingProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        var tiff = (existingProps[kCGImagePropertyTIFFDictionary as String] as? [String: Any]) ?? [:]
        var exif = (existingProps[kCGImagePropertyExifDictionary as String] as? [String: Any]) ?? [:]
        var iptc = (existingProps[kCGImagePropertyIPTCDictionary as String] as? [String: Any]) ?? [:]
        var gps = (existingProps[kCGImagePropertyGPSDictionary as String] as? [String: Any]) ?? [:]
        var makerApple = (existingProps[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any]) ?? [:]

        func setOrDelete(_ dict: inout [String: Any], key: CFString, stringValue: String) {
            let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if dict[key as String] != nil {
                    dict[key as String] = kCFNull
                }
            } else {
                dict[key as String] = trimmed
            }
        }

        func setOrDeleteValue(_ dict: inout [String: Any], key: CFString, value: Any?) {
            if let value {
                dict[key as String] = value
            } else if dict[key as String] != nil {
                dict[key as String] = kCFNull
            }
        }

        func setOrDeleteDouble(_ dict: inout [String: Any], key: CFString, text: String, positiveOnly: Bool = true) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let v = Double(trimmed), (!positiveOnly || v > 0) {
                dict[key as String] = v
            } else if dict[key as String] != nil {
                dict[key as String] = kCFNull
            }
        }

        // Date & Time
        if metadata.hasDateTaken {
            let formatted = formatDate(metadata.dateTaken, timeZoneOffset: metadata.timeZoneOffset)
            exif[kCGImagePropertyExifDateTimeOriginal as String] = formatted.dateString
            exif[kCGImagePropertyExifDateTimeDigitized as String] = formatted.dateString
            exif[kCGImagePropertyExifOffsetTimeOriginal as String] = formatted.offsetString
            exif[kCGImagePropertyExifOffsetTimeDigitized as String] = formatted.offsetString
            tiff[kCGImagePropertyTIFFDateTime as String] = formatted.dateString
        } else {
            setOrDeleteValue(&exif, key: kCGImagePropertyExifDateTimeOriginal, value: nil)
            setOrDeleteValue(&exif, key: kCGImagePropertyExifDateTimeDigitized, value: nil)
            setOrDeleteValue(&exif, key: kCGImagePropertyExifOffsetTimeOriginal, value: nil)
            setOrDeleteValue(&exif, key: kCGImagePropertyExifOffsetTimeDigitized, value: nil)
            setOrDeleteValue(&tiff, key: kCGImagePropertyTIFFDateTime, value: nil)
        }

        // Camera & Lens
        setOrDelete(&tiff, key: kCGImagePropertyTIFFMake, stringValue: metadata.make)
        setOrDelete(&tiff, key: kCGImagePropertyTIFFModel, stringValue: metadata.model)
        setOrDelete(&exif, key: kCGImagePropertyExifLensMake, stringValue: metadata.lensMake)
        setOrDelete(&exif, key: kCGImagePropertyExifLensModel, stringValue: metadata.lensModel)
        setOrDelete(&tiff, key: kCGImagePropertyTIFFSoftware, stringValue: metadata.software)

        // Exposure & Optics
        setOrDeleteDouble(&exif, key: kCGImagePropertyExifFNumber, text: metadata.fNumberText)
        let expVal: Any? = (metadata.parsedExposureTime.flatMap { $0 > 0 ? $0 : nil })
        setOrDeleteValue(&exif, key: kCGImagePropertyExifExposureTime, value: expVal)

        let isoVal: Any? = Int(metadata.isoText.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0 > 0 ? [$0] : nil }
        setOrDeleteValue(&exif, key: kCGImagePropertyExifISOSpeedRatings, value: isoVal)

        setOrDeleteDouble(&exif, key: kCGImagePropertyExifFocalLength, text: metadata.focalLengthText)
        let fl35Val: Any? = Int(metadata.focalLength35mmText.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0 > 0 ? $0 : nil }
        setOrDeleteValue(&exif, key: kCGImagePropertyExifFocalLenIn35mmFilm, value: fl35Val)

        setOrDeleteDouble(&exif, key: kCGImagePropertyExifExposureBiasValue, text: metadata.exposureBiasText, positiveOnly: false)

        let wbVal: Any? = (metadata.whiteBalanceMode == 0 || metadata.whiteBalanceMode == 1) ? metadata.whiteBalanceMode : nil
        setOrDeleteValue(&exif, key: kCGImagePropertyExifWhiteBalance, value: wbVal)

        let flashVal: Any? = (metadata.flashMode == 0 || metadata.flashMode == 1) ? metadata.flashMode : nil
        setOrDeleteValue(&exif, key: kCGImagePropertyExifFlash, value: flashVal)

        // Text & Rights (sync TIFF + IPTC)
        setOrDelete(&tiff, key: kCGImagePropertyTIFFImageDescription, stringValue: metadata.imageDescription)
        setOrDelete(&iptc, key: kCGImagePropertyIPTCCaptionAbstract, stringValue: metadata.imageDescription)
        setOrDelete(&tiff, key: kCGImagePropertyTIFFArtist, stringValue: metadata.artist)
        let trimmedArtist = metadata.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        setOrDeleteValue(&iptc, key: kCGImagePropertyIPTCByline, value: trimmedArtist.isEmpty ? nil : [trimmedArtist])
        setOrDelete(&tiff, key: kCGImagePropertyTIFFCopyright, stringValue: metadata.copyright)
        setOrDelete(&iptc, key: kCGImagePropertyIPTCCopyrightNotice, stringValue: metadata.copyright)
        setOrDelete(&exif, key: kCGImagePropertyExifUserComment, stringValue: metadata.userComment)

        var mergedProps: [String: Any] = [
            kCGImageDestinationMergeMetadata as String: true,
            kCGImageDestinationLossyCompressionQuality as String: 0.98
        ]
        if !tiff.isEmpty { mergedProps[kCGImagePropertyTIFFDictionary as String] = tiff }
        if !exif.isEmpty { mergedProps[kCGImagePropertyExifDictionary as String] = exif }
        if !iptc.isEmpty { mergedProps[kCGImagePropertyIPTCDictionary as String] = iptc }

        // GPS
        if let coord = metadata.parsedCoordinate {
            gps[kCGImagePropertyGPSLatitude as String] = abs(coord.latitude)
            gps[kCGImagePropertyGPSLatitudeRef as String] = coord.latitude >= 0 ? "N" : "S"
            gps[kCGImagePropertyGPSLongitude as String] = abs(coord.longitude)
            gps[kCGImagePropertyGPSLongitudeRef as String] = coord.longitude >= 0 ? "E" : "W"
            if let alt = metadata.parsedAltitude {
                gps[kCGImagePropertyGPSAltitude as String] = abs(alt)
                gps[kCGImagePropertyGPSAltitudeRef as String] = alt < 0 ? 1 : 0
            } else {
                setOrDeleteValue(&gps, key: kCGImagePropertyGPSAltitude, value: nil)
                setOrDeleteValue(&gps, key: kCGImagePropertyGPSAltitudeRef, value: nil)
            }
            if metadata.hasDateTaken {
                let utc = formatUTCDateAndTime(metadata.dateTaken)
                gps[kCGImagePropertyGPSDateStamp as String] = utc.date
                gps[kCGImagePropertyGPSTimeStamp as String] = utc.time
            }
            mergedProps[kCGImagePropertyGPSDictionary as String] = gps
        } else if existingProps[kCGImagePropertyGPSDictionary as String] != nil {
            mergedProps[kCGImagePropertyGPSDictionary as String] = kCFNull
        }

        // Apple Live Photo pairing ID
        if let assetIdentifier {
            makerApple["17"] = assetIdentifier
            mergedProps[kCGImagePropertyMakerAppleDictionary as String] = makerApple
        }

        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, targetUTI as CFString, 1, nil) else {
            throw HEIFMetadataEditError.destinationCreationFailed(targetUTI)
        }

        CGImageDestinationAddImageFromSource(destination, source, 0, mergedProps as CFDictionary)

        // Preserve HEIF/JPEG auxiliary data (HDR Gain Map, Depth, Disparity, Portrait Matte) when supported
        if targetUTI == UTType.heic.identifier || targetUTI == UTType.heif.identifier || targetUTI == UTType.jpeg.identifier {
            let auxTypes: [CFString] = [
                kCGImageAuxiliaryDataTypeHDRGainMap,
                kCGImageAuxiliaryDataTypeDepth,
                kCGImageAuxiliaryDataTypeDisparity,
                kCGImageAuxiliaryDataTypePortraitEffectsMatte
            ]
            for auxType in auxTypes {
                if let auxInfo = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, auxType) {
                    CGImageDestinationAddAuxiliaryDataInfo(destination, auxType, auxInfo)
                }
            }
        }

        guard CGImageDestinationFinalize(destination) else {
            throw HEIFMetadataEditError.finalizeFailed
        }
        return (outputURL, targetUTI)
    }

    static func saveEditedAsset(
        sourceImageData: Data,
        sourceFilename: String,
        pairedVideoURL: URL?,
        metadata: EditablePhotoMetadata,
        outputFormat: OutputImageFormat,
        archiveIntoLiveTakeAlbum: Bool,
        workingDirectory: URL
    ) async throws -> String {
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let jobDir = workingDirectory.appendingPathComponent("edit_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: jobDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: jobDir) }

        let targetExt = resolvedExtension(
            sourceData: sourceImageData,
            sourceFilename: sourceFilename,
            outputFormat: outputFormat
        )
        let outputFilename = cameraStyleFilename(sourceFilename: sourceFilename, targetExtension: targetExt)
        let outPhotoURL = jobDir.appendingPathComponent("edited_\(UUID().uuidString).\(targetExt)")

        let creationDate = metadata.hasDateTaken ? metadata.dateTaken : nil
        let coordinate = metadata.parsedCoordinate

        if let pairedVideoURL {
            let assetID = UUID().uuidString
            _ = try rewriteImage(
                sourceData: sourceImageData,
                metadata: metadata,
                outputFormat: outputFormat,
                assetIdentifier: assetID,
                outputURL: outPhotoURL
            )
            let outMovURL = jobDir.appendingPathComponent("edited_motion_\(UUID().uuidString).mov")
            try await LivePhotoAssembler.writeQuickTimeLiveVideo(
                inputURL: pairedVideoURL,
                outputURL: outMovURL,
                assetIdentifier: assetID,
                presentationTimestampUs: nil
            )
            return try await PhotoLibrarySaver.saveLivePhoto(
                photoURL: outPhotoURL,
                videoURL: outMovURL,
                originalFilename: outputFilename,
                creationDate: creationDate,
                location: coordinate,
                archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
            )
        } else {
            _ = try rewriteImage(
                sourceData: sourceImageData,
                metadata: metadata,
                outputFormat: outputFormat,
                assetIdentifier: nil,
                outputURL: outPhotoURL
            )
            return try await PhotoLibrarySaver.saveStillPhoto(
                photoURL: outPhotoURL,
                originalFilename: outputFilename,
                creationDate: creationDate,
                location: coordinate,
                archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
            )
        }
    }

    // MARK: - Helpers

    static func currentTimeZoneOffsetString(for date: Date = Date()) -> String {
        let seconds = TimeZone.current.secondsFromGMT(for: date)
        let sign = seconds >= 0 ? "+" : "-"
        let absSec = abs(seconds)
        return String(format: "%@%02d:%02d", sign, absSec / 3600, (absSec % 3600) / 60)
    }

    static func cameraStyleFilename(sourceFilename: String, targetExtension: String) -> String {
        let cleanedExt = targetExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).uppercased()
        let finalExt: String
        if cleanedExt == "JPEG" {
            finalExt = "JPG"
        } else if cleanedExt.isEmpty {
            finalExt = "HEIC"
        } else {
            finalExt = cleanedExt
        }

        let stem = (sourceFilename as NSString).deletingPathExtension
        if let regex = try? NSRegularExpression(pattern: "^IMG_(\\d{4,})$", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: stem, range: NSRange(location: 0, length: stem.utf16.count)),
           let digitsRange = Range(match.range(at: 1), in: stem) {
            return "IMG_\(stem[digitsRange]).\(finalExt)"
        }
        let randomNum = Int.random(in: 1000...9999)
        return "IMG_\(randomNum).\(finalExt)"
    }

    static func resolvedExtension(sourceData: Data, sourceFilename: String, outputFormat: OutputImageFormat) -> String {
        switch outputFormat {
        case .heic:
            return "heic"
        case .jpeg:
            return "jpg"
        case .keepOriginal:
            if let source = CGImageSourceCreateWithData(sourceData as CFData, nil),
               let uti = CGImageSourceGetType(source) as String?,
               let ext = UTType(uti)?.preferredFilenameExtension {
                return ext.lowercased()
            }
            let ext = (sourceFilename as NSString).pathExtension.lowercased()
            return ext.isEmpty ? "heic" : ext
        }
    }

    private static func formatDate(_ date: Date, timeZoneOffset: String) -> (dateString: String, offsetString: String) {
        let tz = parseTimeZoneOffset(timeZoneOffset) ?? TimeZone.current
        let resolvedOffset: String
        if parseTimeZoneOffset(timeZoneOffset) != nil {
            resolvedOffset = normalizedOffset(timeZoneOffset)
        } else {
            let seconds = tz.secondsFromGMT(for: date)
            let sign = seconds >= 0 ? "+" : "-"
            let absSec = abs(seconds)
            resolvedOffset = String(format: "%@%02d:%02d", sign, absSec / 3600, (absSec % 3600) / 60)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = tz
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return (formatter.string(from: date), resolvedOffset)
    }

    private static func formatUTCDateAndTime(_ date: Date) -> (date: String, time: String) {
        let dfDate = DateFormatter()
        dfDate.locale = Locale(identifier: "en_US_POSIX")
        dfDate.timeZone = TimeZone(secondsFromGMT: 0)
        dfDate.dateFormat = "yyyy:MM:dd"

        let dfTime = DateFormatter()
        dfTime.locale = Locale(identifier: "en_US_POSIX")
        dfTime.timeZone = TimeZone(secondsFromGMT: 0)
        dfTime.dateFormat = "HH:mm:ss"
        return (dfDate.string(from: date), dfTime.string(from: date))
    }

    private static func parseTimeZoneOffset(_ offset: String) -> TimeZone? {
        let cleaned = offset.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.uppercased() == "Z" { return TimeZone(secondsFromGMT: 0) }
        guard cleaned.count >= 5, (cleaned.hasPrefix("+") || cleaned.hasPrefix("-")) else { return nil }
        let sign: Int = cleaned.hasPrefix("-") ? -1 : 1
        let digits = cleaned.dropFirst().replacingOccurrences(of: ":", with: "")
        guard digits.count == 4,
              let h = Int(digits.prefix(2)),
              let m = Int(digits.suffix(2)),
              h <= 14, m < 60 else { return nil }
        return TimeZone(secondsFromGMT: sign * (h * 3600 + m * 60))
    }

    private static func normalizedOffset(_ offset: String) -> String {
        let cleaned = offset.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.uppercased() == "Z" { return "+00:00" }
        let sign = cleaned.hasPrefix("-") ? "-" : "+"
        let digits = cleaned.dropFirst().replacingOccurrences(of: ":", with: "")
        return "\(sign)\(digits.prefix(2)):\(digits.suffix(2))"
    }

    private static func applyCoordinate(_ coord: CLLocationCoordinate2D, altitude: Double?, to meta: inout EditablePhotoMetadata) {
        guard (-90.0...90.0).contains(coord.latitude),
              (-180.0...180.0).contains(coord.longitude),
              !(coord.latitude == 0 && coord.longitude == 0) else {
            return
        }
        meta.hasLocation = true
        meta.latitudeText = String(format: "%.6f", coord.latitude)
        meta.longitudeText = String(format: "%.6f", coord.longitude)
        if let altitude {
            meta.altitudeText = String(format: "%.1f", altitude)
        }
    }

    private static func formatCleanDecimal(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.0001 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.4g", value)
    }

    private static func firstIPTCString(_ raw: Any?) -> String? {
        if let s = raw as? String { return s }
        if let arr = raw as? [String] { return arr.first }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }
}
