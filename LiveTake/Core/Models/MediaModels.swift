import Foundation
import CoreLocation

enum MediaSourceKind: String, Codable, Sendable {
    case googlePicker = "Google Photos"
    case webZip = "网页导出包"
    case takeoutZip = "Takeout 包"
    case localFiles = "本地文件"
}

enum MotionFormatDetected: String, Codable, Sendable {
    case appleLivePhoto = "苹果实况"
    case androidMotionPhotoV2 = "安卓 MotionPhoto v2"
    case androidMicroVideoV1 = "安卓 MicroVideo"
    case samsungMotionPhoto = "三星动态照片"
    case androidAppendedMP4 = "安卓尾附实况"
    case pickerDualStream = "Google 实况双流"
    case stillPhoto = "静态原图"
    case standaloneVideo = "独立视频"
}

struct EXIFSummary: Sendable, Hashable {
    var make: String?
    var model: String?
    var software: String?
    var lensModel: String?
    var fNumber: Double?
    var exposureTime: Double?
    var iso: Int?
    var focalLength: Double?
    var focalLength35mm: Int?
    var pixelWidth: Int?
    var pixelHeight: Int?
    var dateTaken: Date?
    var latitude: Double?
    var longitude: Double?
    var altitude: Double?
    var fileSizeBytes: Int64?
    var formatDescription: String?
    var makerAppleContentID: String?
    var videoCodec: String?
    var frameRate: Double?
    var durationSeconds: Double?
    var bitRateMbps: Double?
    var dynamicRange: String?
    var isVideo: Bool = false
    var sections: [EXIFSection] = []

    var normalizedDevice: NormalizedCameraDevice {
        CameraDeviceCatalog.normalize(make: make, model: model, software: software, lensModel: lensModel)
    }

    var cameraTitle: String {
        normalizedDevice.displayName
    }

    var formattedAperture: String? {
        guard let fNumber, fNumber > 0 else { return nil }
        return String(format: "ƒ/%.2g", fNumber)
    }

    var formattedShutter: String? {
        guard let exposureTime, exposureTime > 0 else { return nil }
        if exposureTime >= 1.0 {
            return String(format: "%.1fs", exposureTime)
        }
        let denom = Int((1.0 / exposureTime).rounded())
        return denom > 1 ? "1/\(denom)s" : String(format: "%.2fs", exposureTime)
    }

    var formattedISO: String? {
        guard let iso, iso > 0 else { return nil }
        return "ISO \(iso)"
    }

    var formattedFocalLength: String? {
        if let f35 = focalLength35mm, f35 > 0 {
            return "\(f35)mm"
        }
        guard let focalLength, focalLength > 0 else { return nil }
        return String(format: "%.0fmm", focalLength)
    }

    var shortVideoCodec: String? {
        guard let videoCodec, !videoCodec.isEmpty else { return nil }
        if videoCodec.contains("HEVC") { return "HEVC" }
        if videoCodec.contains("H.264") { return "H.264" }
        if videoCodec.contains("ProRes") { return "ProRes" }
        return videoCodec
    }

    var formattedFrameRate: String? {
        guard let frameRate, frameRate > 0 else { return nil }
        if abs(frameRate - frameRate.rounded()) < 0.1 {
            return "\(Int(frameRate.rounded()))fps"
        }
        return String(format: "%.2ffps", frameRate)
    }

    var formattedBitRate: String? {
        guard let bitRateMbps, bitRateMbps > 0 else { return nil }
        return String(format: "%.1f Mbps", bitRateMbps)
    }

    var formattedDuration: String? {
        guard let durationSeconds, durationSeconds > 0 else { return nil }
        let total = Int(durationSeconds.rounded())
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    var formattedResolutionTag: String? {
        guard let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 else { return nil }
        let longEdge = max(w, h)
        if longEdge >= 3800 { return "4K" }
        if longEdge >= 2500 { return "2.7K" }
        if longEdge >= 1900 { return "1080p" }
        return "\(w)×\(h)"
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude,
              (-90.0...90.0).contains(latitude),
              (-180.0...180.0).contains(longitude),
              !(latitude == 0 && longitude == 0) else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var hasCameraExposureInfo: Bool {
        !normalizedDevice.isUnknown || fNumber != nil || exposureTime != nil || iso != nil || focalLength != nil || videoCodec != nil
    }
}

struct EXIFSection: Identifiable, Sendable, Hashable {
    var id: String { title }
    let title: String
    let items: [EXIFEntry]
}

struct EXIFEntry: Identifiable, Sendable, Hashable {
    let id: String
    let key: String
    let value: String
}

struct EXIFSupplement: Sendable {
    var dateTaken: Date?
    var latitude: Double?
    var longitude: Double?
    var altitude: Double?
    var make: String?
    var model: String?
    var focalLength: Double?
    var fNumber: Double?
    var iso: Int?
    var exposureTime: Double?
}

struct ImportTaskRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let title: String
    let source: MediaSourceKind
    var detectedFormat: MotionFormatDetected
    var status: ImportStatus
    var progress: Double
    var detailMessage: String
    var preservedEXIF: Bool
    var preservedGPS: Bool
    var savedAsLivePhoto: Bool
    var savedAssetIdentifier: String?
    let createdAt: Date

    enum ImportStatus: String, Codable, Sendable {
        case queued = "等待处理"
        case downloading = "正在下载"
        case assembling = "正在封装实况"
        case saving = "写入系统相册"
        case completed = "已保存"
        case failed = "失败"
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case livePhotos = "实况"
    case videos = "视频"
    case byDevice = "设备"
    case importedByApp = "LiveTake"

    var id: String { rawValue }
}
