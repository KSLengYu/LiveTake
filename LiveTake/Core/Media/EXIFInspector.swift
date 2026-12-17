import Foundation
import AVFoundation
import CoreLocation
import ImageIO
import UniformTypeIdentifiers

enum EXIFInspector {
    private static let exifDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return df
    }()

    static func inspect(data: Data, fileSizeBytes: Int64? = nil) -> EXIFSummary {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return EXIFSummary(fileSizeBytes: fileSizeBytes ?? Int64(data.count))
        }
        return inspect(source: source, fileSizeBytes: fileSizeBytes ?? Int64(data.count))
    }

    static func inspect(url: URL) -> EXIFSummary {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return EXIFSummary(fileSizeBytes: size)
        }
        return inspect(source: source, fileSizeBytes: size)
    }

    static func inspect(source: CGImageSource, fileSizeBytes: Int64? = nil) -> EXIFSummary {
        var summary = EXIFSummary(fileSizeBytes: fileSizeBytes)
        if let uti = CGImageSourceGetType(source) as String?,
           let utType = UTType(uti) {
            summary.formatDescription = utType.preferredFilenameExtension?.uppercased() ?? uti
        }

        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return summary
        }

        summary.pixelWidth = props[kCGImagePropertyPixelWidth as String] as? Int
        summary.pixelHeight = props[kCGImagePropertyPixelHeight as String] as? Int

        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let gps = props[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
        let makerApple = props[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any] ?? [:]

        summary.make = tiff[kCGImagePropertyTIFFMake as String] as? String
        summary.model = tiff[kCGImagePropertyTIFFModel as String] as? String
        summary.software = tiff[kCGImagePropertyTIFFSoftware as String] as? String
        summary.lensModel = exif[kCGImagePropertyExifLensModel as String] as? String
        summary.fNumber = doubleValue(exif[kCGImagePropertyExifFNumber as String])
        summary.exposureTime = doubleValue(exif[kCGImagePropertyExifExposureTime as String])
        summary.focalLength = doubleValue(exif[kCGImagePropertyExifFocalLength as String])
        summary.focalLength35mm = intValue(exif[kCGImagePropertyExifFocalLenIn35mmFilm as String])

        if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Any],
           let first = isoArray.first {
            summary.iso = intValue(first)
        } else if let isoSingle = exif[kCGImagePropertyExifISOSpeedRatings as String] {
            summary.iso = intValue(isoSingle)
        }

        if let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
            ?? (tiff[kCGImagePropertyTIFFDateTime as String] as? String) {
            let offset = exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String
            summary.dateTaken = parseExifDate(rawDate, offset: offset)
        }

        if let lat = doubleValue(gps[kCGImagePropertyGPSLatitude as String]),
           let lon = doubleValue(gps[kCGImagePropertyGPSLongitude as String]) {
            let latRef = (gps[kCGImagePropertyGPSLatitudeRef as String] as? String)?.uppercased() ?? "N"
            let lonRef = (gps[kCGImagePropertyGPSLongitudeRef as String] as? String)?.uppercased() ?? "E"
            summary.latitude = latRef == "S" ? -abs(lat) : abs(lat)
            summary.longitude = lonRef == "W" ? -abs(lon) : abs(lon)
        }
        if let alt = doubleValue(gps[kCGImagePropertyGPSAltitude as String]) {
            let altRef = intValue(gps[kCGImagePropertyGPSAltitudeRef as String]) ?? 0
            summary.altitude = altRef == 1 ? -abs(alt) : abs(alt)
        }

        summary.makerAppleContentID = makerApple["17"] as? String

        var sections: [EXIFSection] = []
        if !tiff.isEmpty {
            sections.append(EXIFSection(title: "相机与设备 (TIFF)", items: flattenDict(tiff, prefix: "tiff")))
        }
        if !exif.isEmpty {
            sections.append(EXIFSection(title: "曝光与镜头 (EXIF)", items: flattenDict(exif, prefix: "exif")))
        }
        if !gps.isEmpty {
            sections.append(EXIFSection(title: "位置信息 (GPS)", items: flattenDict(gps, prefix: "gps")))
        }
        if !makerApple.isEmpty {
            sections.append(EXIFSection(title: "Apple 实况标记", items: flattenDict(makerApple, prefix: "apple")))
        }
        summary.sections = sections
        return summary
    }

    static func parseExifDate(_ raw: String, offset: String?) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let offset, let tz = parseTimeZoneOffset(offset) {
            formatter.timeZone = tz
        } else {
            formatter.timeZone = .current
        }
        return formatter.date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func formatExifDate(_ date: Date) -> (dateString: String, offsetString: String) {
        let tz = TimeZone.current
        let seconds = tz.secondsFromGMT(for: date)
        let sign = seconds >= 0 ? "+" : "-"
        let absSec = abs(seconds)
        let hours = absSec / 3600
        let mins = (absSec % 3600) / 60
        let offset = String(format: "%@%02d:%02d", sign, hours, mins)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = tz
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return (formatter.string(from: date), offset)
    }

    private static func parseTimeZoneOffset(_ offset: String) -> TimeZone? {
        let cleaned = offset.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned == "Z" { return TimeZone(secondsFromGMT: 0) }
        guard cleaned.count >= 5 else { return nil }
        let sign: Int = cleaned.hasPrefix("-") ? -1 : 1
        let digits = cleaned.dropFirst().replacingOccurrences(of: ":", with: "")
        guard digits.count >= 4,
              let h = Int(digits.prefix(2)),
              let m = Int(digits.dropFirst(2).prefix(2)) else { return nil }
        return TimeZone(secondsFromGMT: sign * (h * 3600 + m * 60))
    }

    private static func flattenDict(_ dict: [String: Any], prefix: String) -> [EXIFEntry] {
        dict.keys.sorted().compactMap { key in
            guard let rawVal = dict[key] else { return nil }
            let formatted: String
            if let arr = rawVal as? [Any] {
                formatted = arr.map { "\($0)" }.joined(separator: ", ")
            } else if let num = rawVal as? NSNumber {
                formatted = "\(num)"
            } else if let str = rawVal as? String {
                formatted = str
            } else {
                formatted = String(describing: rawVal)
            }
            return EXIFEntry(id: "\(prefix).\(key)", key: key, value: formatted)
        }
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

    // MARK: - Video Metadata Inspection

    static func extractVideoCameraIdentity(
        from asset: AVAsset,
        filename: String?
    ) async -> (make: String?, model: String?, software: String?, lensModel: String?) {
        let items = await collectAllVideoMetadataItems(from: asset)
        var make: String?
        var model: String?
        var software: String?
        var lensModel: String?

        for item in items {
            let key = metadataKeyIdentifier(item)
            let common = item.commonKey?.rawValue ?? ""
            let str = (try? await item.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let str, !str.isEmpty else { continue }

            if make == nil && (key == "com.apple.quicktime.make" || key == "©mak" || key == "com.android.manufacturer" || common == AVMetadataKey.commonKeyMake.rawValue) {
                make = str
            } else if model == nil && (key == "com.apple.quicktime.model" || key == "©mod" || key == "©prd" || key == "com.android.model" || common == AVMetadataKey.commonKeyModel.rawValue) {
                model = str
            } else if software == nil && (key == "com.apple.quicktime.software" || key == "©swr" || key == "©too" || common == AVMetadataKey.commonKeySoftware.rawValue) {
                software = str
            } else if lensModel == nil && (key == "com.apple.quicktime.camera.lens_model" || key == "com.apple.quicktime.lens_model") {
                lensModel = str
            }
        }

        if make == nil, let filename {
            let upper = filename.uppercased()
            if upper.hasPrefix("DJI_") {
                make = "DJI"
            } else if upper.hasPrefix("GX") || upper.hasPrefix("GH") || upper.hasPrefix("GOPR") {
                if let software, software.lowercased().contains("gopro") {
                    make = "GoPro"
                }
            }
        }
        return (make, model, software, lensModel)
    }

    static func inspectVideo(
        asset: AVAsset,
        resourceFilename: String?,
        resourceFileSize: Int64?,
        fallbackDate: Date?,
        fallbackLocation: CLLocation?
    ) async -> EXIFSummary {
        var summary = EXIFSummary(fileSizeBytes: resourceFileSize, isVideo: true)
        summary.dateTaken = fallbackDate
        if let fallbackLocation {
            summary.latitude = fallbackLocation.coordinate.latitude
            summary.longitude = fallbackLocation.coordinate.longitude
            summary.altitude = fallbackLocation.altitude
        }

        let items = await collectAllVideoMetadataItems(from: asset)
        var rawMetaEntries: [EXIFEntry] = []

        for item in items {
            let key = metadataKeyIdentifier(item)
            let common = item.commonKey?.rawValue ?? ""
            let strVal = (try? await item.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines)

            if summary.make == nil, let strVal, !strVal.isEmpty,
               (key == "com.apple.quicktime.make" || key == "©mak" || key == "com.android.manufacturer" || common == AVMetadataKey.commonKeyMake.rawValue) {
                summary.make = strVal
            } else if summary.model == nil, let strVal, !strVal.isEmpty,
                      (key == "com.apple.quicktime.model" || key == "©mod" || key == "©prd" || key == "com.android.model" || common == AVMetadataKey.commonKeyModel.rawValue) {
                summary.model = strVal
            } else if summary.software == nil, let strVal, !strVal.isEmpty,
                      (key == "com.apple.quicktime.software" || key == "©swr" || key == "©too" || common == AVMetadataKey.commonKeySoftware.rawValue) {
                summary.software = strVal
            } else if summary.lensModel == nil, let strVal, !strVal.isEmpty,
                      key == "com.apple.quicktime.camera.lens_model" {
                summary.lensModel = strVal
            } else if summary.focalLength35mm == nil,
                      key == "com.apple.quicktime.camera.focal_length.35mm_equivalent" {
                if let num = try? await item.load(.numberValue) {
                    summary.focalLength35mm = num.intValue
                } else if let strVal, let iv = Int(strVal) {
                    summary.focalLength35mm = iv
                }
            } else if summary.makerAppleContentID == nil, let strVal, !strVal.isEmpty,
                      key == "com.apple.quicktime.content.identifier" {
                summary.makerAppleContentID = strVal
            } else if key == "com.apple.quicktime.location.ISO6709" || key == "©xyz" || common == AVMetadataKey.commonKeyLocation.rawValue {
                if let strVal, let parsed = parseISO6709(strVal) {
                    summary.latitude = parsed.latitude
                    summary.longitude = parsed.longitude
                    if let alt = parsed.altitude {
                        summary.altitude = alt
                    }
                }
            } else if key == "com.apple.quicktime.creationdate" || key == "©day" || common == AVMetadataKey.commonKeyCreationDate.rawValue {
                if let d = try? await item.load(.dateValue) {
                    summary.dateTaken = d
                } else if let strVal, let d = parseISO8601Date(strVal) {
                    summary.dateTaken = d
                }
            }

            if !key.isEmpty, let strVal, !strVal.isEmpty {
                rawMetaEntries.append(EXIFEntry(id: "qt.\(key).\(rawMetaEntries.count)", key: key, value: strVal))
            }
        }

        if summary.make == nil, let resourceFilename {
            let upper = resourceFilename.uppercased()
            if upper.hasPrefix("DJI_") {
                summary.make = "DJI"
            }
        }

        // Container format
        let container: String = {
            if let ext = (resourceFilename as NSString?)?.pathExtension.uppercased(), !ext.isEmpty {
                return ext
            }
            if let urlAsset = asset as? AVURLAsset {
                let ext = urlAsset.url.pathExtension.uppercased()
                if !ext.isEmpty { return ext }
            }
            return "VIDEO"
        }()

        if let duration = try? await asset.load(.duration), duration.isNumeric && duration.seconds > 0 {
            summary.durationSeconds = duration.seconds
        }

        var videoSpecItems: [EXIFEntry] = []
        videoSpecItems.append(EXIFEntry(id: "v.container", key: "封装格式", value: container))

        if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first {
            let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
            let transform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
            let oriented = naturalSize.applying(transform)
            let w = abs(Int(oriented.width.rounded()))
            let h = abs(Int(oriented.height.rounded()))
            if w > 0 && h > 0 {
                summary.pixelWidth = w
                summary.pixelHeight = h
                videoSpecItems.append(EXIFEntry(id: "v.res", key: "视频分辨率", value: "\(w) × \(h)"))
            }

            if let fps = try? await videoTrack.load(.nominalFrameRate), fps > 0 {
                summary.frameRate = Double(fps)
                videoSpecItems.append(EXIFEntry(id: "v.fps", key: "帧率", value: String(format: "%.2f fps", fps)))
            }

            if let bps = try? await videoTrack.load(.estimatedDataRate), bps > 0 {
                let mbps = Double(bps) / 1_000_000.0
                summary.bitRateMbps = mbps
                videoSpecItems.append(EXIFEntry(id: "v.bps", key: "平均码率", value: String(format: "%.1f Mbps", mbps)))
            }

            if let formats = try? await videoTrack.load(.formatDescriptions), let desc = formats.first {
                let subType = CMFormatDescriptionGetMediaSubType(desc)
                let codec = readableVideoCodec(fourCC: subType)
                summary.videoCodec = codec
                summary.formatDescription = "\(container) · \(codec)"
                videoSpecItems.append(EXIFEntry(id: "v.codec", key: "视频编码", value: codec))

                let dr = detectDynamicRange(from: desc)
                summary.dynamicRange = dr
                videoSpecItems.append(EXIFEntry(id: "v.dr", key: "动态范围", value: dr))
            } else {
                summary.formatDescription = container
            }
        } else {
            summary.formatDescription = container
        }

        if let audioTracks = try? await asset.loadTracks(withMediaType: .audio), !audioTracks.isEmpty {
            videoSpecItems.append(EXIFEntry(id: "v.audio", key: "音轨数", value: "\(audioTracks.count)"))
        }

        if let resourceFileSize {
            summary.fileSizeBytes = resourceFileSize
        } else if let urlAsset = asset as? AVURLAsset,
                  let size = (try? FileManager.default.attributesOfItem(atPath: urlAsset.url.path)[.size] as? NSNumber)?.int64Value {
            summary.fileSizeBytes = size
        }

        var sections: [EXIFSection] = []
        if !videoSpecItems.isEmpty {
            sections.append(EXIFSection(title: "视频编码与流信息", items: videoSpecItems))
        }
        if !rawMetaEntries.isEmpty {
            sections.append(EXIFSection(title: "QuickTime 元数据", items: rawMetaEntries))
        }
        summary.sections = sections
        return summary
    }

    private static func collectAllVideoMetadataItems(from asset: AVAsset) async -> [AVMetadataItem] {
        var collected: [AVMetadataItem] = []
        if let meta = try? await asset.load(.metadata) {
            collected.append(contentsOf: meta)
        }
        if let common = try? await asset.load(.commonMetadata) {
            collected.append(contentsOf: common)
        }
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for fmt in formats {
                if let list = try? await asset.loadMetadata(for: fmt) {
                    collected.append(contentsOf: list)
                }
            }
        }
        return collected
    }

    private static func metadataKeyIdentifier(_ item: AVMetadataItem) -> String {
        if let key = item.key {
            if let str = key as? String {
                return str
            }
            if let num = key as? NSNumber {
                let code = num.uint32Value
                let bytes: [UInt8] = [
                    UInt8((code >> 24) & 0xFF),
                    UInt8((code >> 16) & 0xFF),
                    UInt8((code >> 8) & 0xFF),
                    UInt8(code & 0xFF)
                ]
                return String(bytes.map { Character(UnicodeScalar($0)) })
            }
        }
        return item.commonKey?.rawValue ?? ""
    }

    private static func readableVideoCodec(fourCC: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((fourCC >> 24) & 0xFF),
            UInt8((fourCC >> 16) & 0xFF),
            UInt8((fourCC >> 8) & 0xFF),
            UInt8(fourCC & 0xFF)
        ]
        let code = String(bytes.map { Character(UnicodeScalar($0)) })
        switch code {
        case "hvc1", "hev1": return "HEVC (H.265)"
        case "avc1", "avc3": return "H.264 (AVC)"
        case "apch": return "Apple ProRes 422 HQ"
        case "apcn": return "Apple ProRes 422"
        case "apcs": return "Apple ProRes 422 LT"
        case "apco": return "Apple ProRes 422 Proxy"
        case "ap4h", "ap4x": return "Apple ProRes 4444"
        case "av01": return "AV1"
        case "vp09": return "VP9"
        case "mp4v": return "MPEG-4"
        default: return code
        }
    }

    private static func detectDynamicRange(from desc: CMFormatDescription) -> String {
        guard let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any],
              let tf = ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String else {
            return "SDR"
        }
        if tf.contains("HLG") {
            return "HDR (HLG)"
        }
        if tf.contains("2084") || tf.contains("PQ") {
            return "HDR (Dolby Vision / PQ)"
        }
        return "SDR"
    }

    private static func parseISO6709(_ raw: String) -> (latitude: Double, longitude: Double, altitude: Double?)? {
        let pattern = "^([+-]\\d+(?:\\.\\d+)?)([+-]\\d+(?:\\.\\d+)?)([+-]\\d+(?:\\.\\d+)?)?"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(location: 0, length: raw.utf16.count)),
              let latR = Range(match.range(at: 1), in: raw),
              let lonR = Range(match.range(at: 2), in: raw),
              let lat = Double(raw[latR]),
              let lon = Double(raw[lonR]) else {
            return nil
        }
        var alt: Double?
        if match.range(at: 3).location != NSNotFound,
           let altR = Range(match.range(at: 3), in: raw) {
            alt = Double(raw[altR])
        }
        return (lat, lon, alt)
    }

    private static func parseISO8601Date(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }
}
