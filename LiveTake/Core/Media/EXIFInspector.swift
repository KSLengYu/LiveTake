import Foundation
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
}
