import Foundation
import CoreLocation

enum PickerServiceError: LocalizedError {
    case apiError(Int, String)
    case invalidSession
    case downloadFailed(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .apiError(let code, let message):
            return "Google Photos API 返回 \(code)：\(message)"
        case .invalidSession:
            return "Google Picker 会话无效或已过期"
        case .downloadFailed(let detail):
            return "媒体下载失败：\(detail)"
        case .timedOut:
            return "等待选图超时，请重新发起选图"
        }
    }
}

struct PickerSession: Decodable, Sendable {
    struct PollingConfig: Decodable, Sendable {
        let pollInterval: String?
        let timeoutIn: String?
    }
    let id: String
    let pickerUri: String?
    let expireTime: String?
    let mediaItemsSet: Bool?
    let pollingConfig: PollingConfig?
}

private enum FlexibleJSONNumber {
    static func decodeInt<K: CodingKey>(from container: KeyedDecodingContainer<K>, key: K) -> Int? {
        if let v = try? container.decodeIfPresent(Int.self, forKey: key) {
            return v
        }
        if let d = try? container.decodeIfPresent(Double.self, forKey: key) {
            return Int(d)
        }
        if let s = try? container.decodeIfPresent(String.self, forKey: key) {
            return Int(s)
        }
        return nil
    }

    static func decodeDouble<K: CodingKey>(from container: KeyedDecodingContainer<K>, key: K) -> Double? {
        if let v = try? container.decodeIfPresent(Double.self, forKey: key) {
            return v
        }
        if let i = try? container.decodeIfPresent(Int.self, forKey: key) {
            return Double(i)
        }
        if let s = try? container.decodeIfPresent(String.self, forKey: key) {
            return Double(s)
        }
        return nil
    }
}

struct PickedMediaItem: Decodable, Sendable {
    struct MediaFile: Decodable, Sendable {
        struct MediaFileMetadata: Decodable, Sendable {
            struct PhotoMetadata: Decodable, Sendable {
                let focalLength: Double?
                let apertureFNumber: Double?
                let isoEquivalent: Int?
                let exposureTime: String?
                let cameraMake: String?
                let cameraModel: String?

                enum CodingKeys: String, CodingKey {
                    case focalLength, apertureFNumber, isoEquivalent, exposureTime, cameraMake, cameraModel
                }

                init(from decoder: Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self.focalLength = FlexibleJSONNumber.decodeDouble(from: c, key: .focalLength)
                    self.apertureFNumber = FlexibleJSONNumber.decodeDouble(from: c, key: .apertureFNumber)
                    self.isoEquivalent = FlexibleJSONNumber.decodeInt(from: c, key: .isoEquivalent)
                    self.exposureTime = try? c.decodeIfPresent(String.self, forKey: .exposureTime)
                    self.cameraMake = try? c.decodeIfPresent(String.self, forKey: .cameraMake)
                    self.cameraModel = try? c.decodeIfPresent(String.self, forKey: .cameraModel)
                }
            }

            struct VideoMetadata: Decodable, Sendable {
                let fps: Double?
                let processingStatus: String?

                enum CodingKeys: String, CodingKey {
                    case fps, processingStatus
                }

                init(from decoder: Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self.fps = FlexibleJSONNumber.decodeDouble(from: c, key: .fps)
                    self.processingStatus = try? c.decodeIfPresent(String.self, forKey: .processingStatus)
                }
            }

            let width: Int?
            let height: Int?
            let cameraMake: String?
            let cameraModel: String?
            let photoMetadata: PhotoMetadata?
            let videoMetadata: VideoMetadata?

            enum CodingKeys: String, CodingKey {
                case width, height, cameraMake, cameraModel, photoMetadata, videoMetadata
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                self.width = FlexibleJSONNumber.decodeInt(from: c, key: .width)
                self.height = FlexibleJSONNumber.decodeInt(from: c, key: .height)
                self.cameraMake = try? c.decodeIfPresent(String.self, forKey: .cameraMake)
                self.cameraModel = try? c.decodeIfPresent(String.self, forKey: .cameraModel)
                self.photoMetadata = try? c.decodeIfPresent(PhotoMetadata.self, forKey: .photoMetadata)
                self.videoMetadata = try? c.decodeIfPresent(VideoMetadata.self, forKey: .videoMetadata)
            }
        }

        let baseUrl: String?
        let mimeType: String?
        let filename: String?
        let mediaFileMetadata: MediaFileMetadata?
    }

    let id: String
    let createTime: String?
    let type: String?
    let mediaFile: MediaFile?
}

struct ListMediaItemsResponse: Decodable {
    let mediaItems: [PickedMediaItem]?
    let nextPageToken: String?
}

private final class GoogleMediaRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var nextReq = request
        if let auth = task.originalRequest?.value(forHTTPHeaderField: "Authorization"),
           let host = nextReq.url?.host?.lowercased(),
           host == "googleusercontent.com" || host.hasSuffix(".googleusercontent.com")
            || host == "google.com" || host.hasSuffix(".google.com") {
            nextReq.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        completionHandler(nextReq)
    }
}

actor GooglePhotosPickerService {
    private static let baseEndpoint = "https://photospicker.googleapis.com/v1"
    private let session: URLSession
    private let redirectDelegate: GoogleMediaRedirectDelegate?

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
            self.redirectDelegate = nil
        } else {
            let delegate = GoogleMediaRedirectDelegate()
            let config = URLSessionConfiguration.default
            self.redirectDelegate = delegate
            self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        }
    }

    func createSession(accessToken: String) async throws -> PickerSession {
        var req = URLRequest(url: URL(string: "\(Self.baseEndpoint)/sessions")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("{}".utf8)

        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)
        return try Self.decodeJSON(PickerSession.self, from: data, context: "createSession")
    }

    func getSession(id: String, accessToken: String) async throws -> PickerSession {
        var req = URLRequest(url: URL(string: "\(Self.baseEndpoint)/sessions/\(id)")!)
        req.httpMethod = "GET"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)
        return try Self.decodeJSON(PickerSession.self, from: data, context: "getSession")
    }

    func deleteSession(id: String, accessToken: String) async {
        guard let url = URL(string: "\(Self.baseEndpoint)/sessions/\(id)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: req)
    }

    func waitForSelection(
        sessionId: String,
        initialInterval: TimeInterval = 2.0,
        tokenProvider: @escaping () async throws -> String
    ) async throws {
        let deadline = Date().addingTimeInterval(600)
        var interval = max(1.5, initialInterval)
        while Date() < deadline {
            try Task.checkCancellation()
            let token = try await tokenProvider()
            let current = try await getSession(id: sessionId, accessToken: token)
            if current.mediaItemsSet == true {
                return
            }
            if let rawPoll = current.pollingConfig?.pollInterval,
               let parsed = Self.parseGoogleDuration(rawPoll) {
                interval = max(1.5, min(10.0, parsed))
            }
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
        throw PickerServiceError.timedOut
    }

    func listAllMediaItems(sessionId: String, accessToken: String) async throws -> [PickedMediaItem] {
        var items: [PickedMediaItem] = []
        var pageToken: String? = nil

        repeat {
            var comps = URLComponents(string: "\(Self.baseEndpoint)/mediaItems")!
            var query: [URLQueryItem] = [
                URLQueryItem(name: "sessionId", value: sessionId),
                URLQueryItem(name: "pageSize", value: "100")
            ]
            if let pageToken {
                query.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            comps.queryItems = query

            var req = URLRequest(url: comps.url!)
            req.httpMethod = "GET"
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await session.data(for: req)
            try validateHTTP(response: response, data: data)
            let decoded = try Self.decodeJSON(ListMediaItemsResponse.self, from: data, context: "listMediaItems")
            if let batch = decoded.mediaItems {
                items.append(contentsOf: batch)
            }
            pageToken = decoded.nextPageToken
        } while pageToken != nil && !pageToken!.isEmpty

        return items
    }

    /// Downloads original image (`=d`) and probes companion motion/live video (`=dv`), then assembles & saves.
    func downloadAndSaveItem(
        _ item: PickedMediaItem,
        accessToken: String,
        archiveIntoLiveTakeAlbum: Bool,
        saveToSystemLibrary: Bool,
        workingRoot: URL,
        statusCallback: @escaping @Sendable (MotionFormatDetected, ImportTaskRecord.ImportStatus, Double, String) -> Void
    ) async throws -> (format: MotionFormatDetected, preservedEXIF: Bool, preservedGPS: Bool, savedAsLive: Bool, assetID: String?, customMessage: String?) {
        let taskDir = workingRoot.appendingPathComponent("picker_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: taskDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: taskDir) }

        guard let mediaFile = item.mediaFile,
              let baseUrl = mediaFile.baseUrl,
              !baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PickerServiceError.downloadFailed("该媒体缺少下载地址")
        }

        let filename = mediaFile.filename ?? "GPhoto_\(item.id.prefix(8)).jpg"
        let supplement = buildSupplement(from: item)
        let isVideoItem = (item.type?.uppercased() == "VIDEO")
            || (mediaFile.mimeType?.lowercased().hasPrefix("video/") == true)

        if isVideoItem {
            statusCallback(.standaloneVideo, .downloading, 0.35, "正在下载原视频")
            let videoURL = try await downloadBinaryToTemp(
                baseUrl: baseUrl,
                modifier: "=dv",
                accessToken: accessToken,
                targetURL: taskDir.appendingPathComponent(filename.hasSuffix(".mp4") ? filename : "\(filename).mp4")
            )
            statusCallback(.standaloneVideo, .saving, 0.85, "写入系统相册")
            var assetID: String?
            if saveToSystemLibrary {
                assetID = try await PhotoLibrarySaver.saveVideo(
                    videoURL: videoURL,
                    originalFilename: filename,
                    creationDate: supplement.dateTaken,
                    location: nil,
                    archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
                )
            }
            return (.standaloneVideo, supplement.dateTaken != nil, false, false, assetID, nil)
        }

        // Photo item: 1. Download `=d` original image
        statusCallback(.stillPhoto, .downloading, 0.3, "正在下载原图 (=d)")
        let imageData = try await downloadData(baseUrl: baseUrl, modifier: "=d", accessToken: accessToken)
        let imageInspection = EXIFInspector.inspect(data: imageData)
        let hasAppleLiveTag = imageInspection.makerAppleContentID != nil

        // 2. First check if the `=d` image itself already embeds an Android Motion Photo MP4
        if let embedded = AndroidMotionPhotoParser.extract(from: imageData) {
            statusCallback(embedded.format, .assembling, 0.65, "剥离内嵌安卓实况并封装 Live Photo")
            let assembled = try await LivePhotoAssembler.assemble(
                stillImageData: embedded.stillImageData,
                stillFilenameExtension: (filename as NSString).pathExtension,
                videoData: embedded.videoData,
                presentationTimestampUs: embedded.presentationTimestampUs,
                supplement: supplement,
                workingDirectory: taskDir
            )
            var assetID: String?
            if saveToSystemLibrary {
                statusCallback(embedded.format, .saving, 0.88, "写入系统相册")
                assetID = try await PhotoLibrarySaver.saveLivePhoto(
                    photoURL: assembled.photoURL,
                    videoURL: assembled.videoURL,
                    originalFilename: filename,
                    creationDate: assembled.exifSummary.dateTaken ?? supplement.dateTaken,
                    location: assembled.exifSummary.coordinate,
                    archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
                )
            }
            return (embedded.format, assembled.preservedEXIF, assembled.preservedGPS, true, assetID, nil)
        }

        // 3. Probe `=dv` (and alternate motion/video modifiers for Apple Live Photos)
        statusCallback(.pickerDualStream, .downloading, 0.5, hasAppleLiveTag ? "深度探测云端实况视频流" : "探测云端实况视频流 (=dv)")
        let probeResult = await probeMotionVideoStream(
            baseUrl: baseUrl,
            accessToken: accessToken,
            hasAppleLiveTag: hasAppleLiveTag
        )
        if let companionVideoData = probeResult.data {
            statusCallback(.pickerDualStream, .assembling, 0.72, "合成原生 iOS Live Photo")
            let assembled = try await LivePhotoAssembler.assemble(
                stillImageData: imageData,
                stillFilenameExtension: (filename as NSString).pathExtension,
                videoData: companionVideoData,
                presentationTimestampUs: nil,
                supplement: supplement,
                workingDirectory: taskDir
            )
            var assetID: String?
            if saveToSystemLibrary {
                statusCallback(.pickerDualStream, .saving, 0.9, "写入系统相册")
                assetID = try await PhotoLibrarySaver.saveLivePhoto(
                    photoURL: assembled.photoURL,
                    videoURL: assembled.videoURL,
                    originalFilename: filename,
                    creationDate: assembled.exifSummary.dateTaken ?? supplement.dateTaken,
                    location: assembled.exifSummary.coordinate,
                    archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
                )
            }
            return (.pickerDualStream, assembled.preservedEXIF, assembled.preservedGPS, true, assetID, nil)
        }

        // 4. Plain still photo
        statusCallback(.stillPhoto, .assembling, 0.65, "校验相机 EXIF 并保存原图")
        let prepared = try LivePhotoAssembler.prepareStillPhoto(
            stillImageData: imageData,
            stillFilenameExtension: (filename as NSString).pathExtension,
            supplement: supplement,
            workingDirectory: taskDir
        )
        var assetID: String?
        if saveToSystemLibrary {
            statusCallback(.stillPhoto, .saving, 0.9, "写入系统相册")
            assetID = try await PhotoLibrarySaver.saveStillPhoto(
                photoURL: prepared.photoURL,
                originalFilename: filename,
                creationDate: prepared.exifSummary.dateTaken ?? supplement.dateTaken,
                location: prepared.exifSummary.coordinate,
                archiveIntoLiveTakeAlbum: archiveIntoLiveTakeAlbum
            )
        }
        let hasEXIF = prepared.exifSummary.hasCameraExposureInfo || prepared.exifSummary.dateTaken != nil
        let customMessage: String? = (prepared.exifSummary.makerAppleContentID != nil)
            ? "检测到苹果实况标记，但 Google API 未下发伴随视频（\(probeResult.diagnostic)），请从网页下载 .zip 无损导入"
            : nil
        return (.stillPhoto, hasEXIF, prepared.exifSummary.coordinate != nil, false, assetID, customMessage)
    }

    // MARK: - Helpers

    static func downloadURL(baseUrl: String, modifier: String) -> URL? {
        var trimmed = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix("=d") || trimmed.hasSuffix("=dv") || trimmed.hasSuffix("=d-mv")
            || trimmed.hasSuffix("=mv") || trimmed.hasSuffix("=m37") || trimmed.hasSuffix("=m22") || trimmed.hasSuffix("=m18") {
            return URL(string: trimmed)
        }
        if trimmed.hasSuffix("=s0") {
            trimmed = String(trimmed.dropLast(3))
        }
        return URL(string: "\(trimmed)\(modifier)")
    }

    private func downloadData(baseUrl: String, modifier: String, accessToken: String) async throws -> Data {
        guard let url = Self.downloadURL(baseUrl: baseUrl, modifier: modifier) else {
            throw PickerServiceError.downloadFailed("URL 格式无效")
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, data: data)
        return data
    }

    private func downloadBinaryToTemp(baseUrl: String, modifier: String, accessToken: String, targetURL: URL) async throws -> URL {
        let data = try await downloadData(baseUrl: baseUrl, modifier: modifier, accessToken: accessToken)
        try data.write(to: targetURL, options: .atomic)
        return targetURL
    }

    private func probeMotionVideoStream(
        baseUrl: String,
        accessToken: String,
        hasAppleLiveTag: Bool
    ) async -> (data: Data?, diagnostic: String) {
        let modifiers = hasAppleLiveTag
            ? ["=dv", "=d-mv", "=mv", "=m37", "=m22", "=m18"]
            : ["=dv"]
        var traces: [String] = []

        for modifier in modifiers {
            let shortName = String(modifier.dropFirst())
            guard let url = Self.downloadURL(baseUrl: baseUrl, modifier: modifier) else {
                traces.append("\(shortName):badURL")
                continue
            }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            do {
                let (data, response) = try await session.data(for: req)
                guard let http = response as? HTTPURLResponse else {
                    traces.append("\(shortName):noHTTP")
                    continue
                }
                let mime = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? "unknown"
                guard (200..<300).contains(http.statusCode) else {
                    traces.append("\(shortName):\(http.statusCode)")
                    continue
                }
                guard data.count > 1024 else {
                    traces.append("\(shortName):\(data.count)B")
                    continue
                }
                if mime.contains("video") || mime.contains("quicktime") || mime.contains("octet-stream") || hasMP4Signature(data) {
                    return (data, "OK(\(shortName))")
                }
                traces.append("\(shortName):\(mime)")
            } catch {
                traces.append("\(shortName):err")
            }
        }
        return (nil, traces.joined(separator: ", "))
    }

    private func hasMP4Signature(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let tag = String(data: data.subdata(in: 4..<8), encoding: .ascii)
        return tag == "ftyp" || tag == "wide" || tag == "moov" || tag == "mdat"
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw PickerServiceError.downloadFailed("非 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw PickerServiceError.apiError(http.statusCode, text)
        }
    }

    private func buildSupplement(from item: PickedMediaItem) -> EXIFSupplement {
        var dateTaken: Date?
        if let raw = item.createTime {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            dateTaken = iso.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        }
        let meta = item.mediaFile?.mediaFileMetadata
        let photoMeta = meta?.photoMetadata
        var exposureSeconds: Double?
        if let expStr = photoMeta?.exposureTime?.replacingOccurrences(of: "s", with: "") {
            exposureSeconds = Double(expStr)
        }
        return EXIFSupplement(
            dateTaken: dateTaken,
            latitude: nil,
            longitude: nil,
            altitude: nil,
            make: photoMeta?.cameraMake ?? meta?.cameraMake,
            model: photoMeta?.cameraModel ?? meta?.cameraModel,
            focalLength: photoMeta?.focalLength,
            fNumber: photoMeta?.apertureFNumber,
            iso: photoMeta?.isoEquivalent,
            exposureTime: exposureSeconds
        )
    }

    static func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data, context: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let decodingError as DecodingError {
            let reason: String
            switch decodingError {
            case .keyNotFound(let key, _):
                reason = "\(context) 缺少字段 \(key.stringValue)"
            case .typeMismatch(_, let ctx):
                reason = "\(context) 字段类型不匹配（\(ctx.codingPath.map(\.stringValue).joined(separator: "."))）"
            case .valueNotFound(_, let ctx):
                reason = "\(context) 字段为空（\(ctx.codingPath.map(\.stringValue).joined(separator: "."))）"
            case .dataCorrupted(let ctx):
                reason = "\(context) 数据格式异常（\(ctx.debugDescription)）"
            @unknown default:
                reason = "\(context) 解析失败"
            }
            throw PickerServiceError.downloadFailed(reason)
        }
    }

    static func parseGoogleDuration(_ raw: String) -> TimeInterval? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.hasSuffix("s") else { return nil }
        return Double(cleaned.dropLast())
    }
}
