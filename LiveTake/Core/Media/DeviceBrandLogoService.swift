import Foundation
import CryptoKit
import CoreGraphics
import UIKit

@MainActor
final class DeviceBrandLogoService: ObservableObject {
    static let shared = DeviceBrandLogoService()

    @Published private(set) var revision: Int = 0

    private var memoryCache: [String: UIImage] = [:]
    private var inFlightKeys: Set<String> = []
    private var pendingQueue: [(key: String, device: NormalizedCameraDevice)] = []
    private var queuedKeys: Set<String> = []
    private var isProcessingQueue = false
    private var recentFailures: [String: Date] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    private nonisolated static let wikimediaUA =
        "LiveTake/1.1 (https://github.com/KSLengYu/LiveTake; iOS app)"
    private nonisolated static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private var baseTakeDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LiveTake", isDirectory: true)
    }

    private var cacheDirectoryURL: URL {
        baseTakeDir.appendingPathComponent("BrandLogoCache_v1", isDirectory: true)
    }

    private init() {}

    // MARK: - Public API

    func cachedLogo(for device: NormalizedCameraDevice) -> UIImage? {
        guard let key = Self.cacheKey(for: device) else { return nil }
        if let hit = memoryCache[key] {
            return hit
        }
        let url = diskURL(for: key)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let img = UIImage(data: data) else {
            return nil
        }
        memoryCache[key] = img
        return img
    }

    func ensureLoaded(for device: NormalizedCameraDevice) {
        guard let key = Self.cacheKey(for: device) else { return }
        if cachedLogo(for: device) != nil || inFlightKeys.contains(key) || queuedKeys.contains(key) {
            return
        }
        if let lastFail = recentFailures[key], Date().timeIntervalSince(lastFail) < 180 {
            return
        }

        queuedKeys.insert(key)
        pendingQueue.append((key, device))
        processQueueIfNeeded()
    }

    func clearCache() {
        memoryCache.removeAll()
        recentFailures.removeAll()
        try? FileManager.default.removeItem(at: cacheDirectoryURL)
        revision += 1
    }

    // MARK: - Brand Key & Official Wikimedia URLs

    nonisolated static func cacheKey(for device: NormalizedCameraDevice) -> String? {
        guard !device.isUnknown else { return nil }
        if device.brand != .other {
            return device.brand.rawValue
        }
        guard let queryBrand = brandQueryName(for: device) else { return nil }
        return "other_\(queryBrand.lowercased())"
    }

    nonisolated static func brandQueryName(for device: NormalizedCameraDevice) -> String? {
        guard !device.isUnknown else { return nil }
        if device.brand != .other {
            return device.brand.displayName
        }
        let rawMake = (device.rawMake ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: String
        if !rawMake.isEmpty {
            candidate = rawMake
        } else {
            candidate = device.displayName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespaces)
                .first ?? ""
        }
        let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean == "相机" {
            return nil
        }
        return clean
    }

    nonisolated static func officialLogoURL(for brand: CameraBrand) -> URL? {
        let urlString: String?
        switch brand {
        case .apple:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/f/fa/Apple_logo_black.svg/250px-Apple_logo_black.svg.png"
        case .dji:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/9/9a/DJI_Innovations_logo.svg/250px-DJI_Innovations_logo.svg.png"
        case .sony:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/c/ca/Sony_logo.svg/250px-Sony_logo.svg.png"
        case .canon:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/Canon_wordmark.svg/250px-Canon_wordmark.svg.png"
        case .nikon:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/f/f3/Nikon_Logo.svg/250px-Nikon_Logo.svg.png"
        case .fujifilm:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a1/Fujifilm_logo.svg/250px-Fujifilm_logo.svg.png"
        case .leica:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/e/ec/Leica_Camera_logo.svg/250px-Leica_Camera_logo.svg.png"
        case .ricoh:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/8/8f/Ricoh_logo_2012.svg/250px-Ricoh_logo_2012.svg.png"
        case .hasselblad:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/d/dd/Hasselblad_logo.svg/250px-Hasselblad_logo.svg.png"
        case .panasonic:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/3/3e/Lumix_logo.svg/250px-Lumix_logo.svg.png"
        case .olympus:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/e/e6/OM-System-Logo.svg/250px-OM-System-Logo.svg.png"
        case .insta360:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/1/1b/Insta360_logo_%28transparent%29.svg/250px-Insta360_logo_%28transparent%29.svg.png"
        case .gopro:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c3/GoPro_logo.svg/250px-GoPro_logo.svg.png"
        case .xiaomi:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ae/Xiaomi_logo_%282021-%29.svg/250px-Xiaomi_logo_%282021-%29.svg.png"
        case .oppo:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/0/0a/OPPO_LOGO_2019.svg/250px-OPPO_LOGO_2019.svg.png"
        case .vivo:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/0/04/Vivo_%28China%29_logo.svg/250px-Vivo_%28China%29_logo.svg.png"
        case .huawei:
            urlString = "https://upload.wikimedia.org/wikipedia/en/thumb/0/04/Huawei_Standard_logo.svg/250px-Huawei_Standard_logo.svg.png"
        case .honor:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/2/20/Honor_Logo_%282020%29.svg/250px-Honor_Logo_%282020%29.svg.png"
        case .samsung:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/b/b4/Samsung_wordmark.svg/250px-Samsung_wordmark.svg.png"
        case .google:
            urlString = "https://upload.wikimedia.org/wikipedia/commons/thumb/c/c1/Google_%22G%22_logo.svg/250px-Google_%22G%22_logo.svg.png"
        case .other, .unknown:
            urlString = nil
        }
        return urlString.flatMap(URL.init(string:))
    }

    // MARK: - Bing Async Logo Ranking & Visual Audit

    nonisolated static func rankLogoCandidates(
        _ candidates: [ProductImageCandidate],
        brandName: String
    ) -> [ProductImageCandidate] {
        let badDomains = [
            "dreamstime", "shutterstock", "istockphoto", "123rf", "alamy", "depositphotos",
            "vecteezy", "freepik", "pngwing", "pngtree", "cleanpng", "citypng", "clipart",
            "stock.adobe", "gettyimages", "pinterest", "pinimg"
        ]
        let badTitles = [
            "wallpaper", "review", "unboxing", "case", "cover", "store",
            "building", "ceo", " vs ", "comparison"
        ]
        let trustedDomains = [
            "logos-world.net", "1000logos.net", "logos-marcas.com",
            "seeklogo.com", "brandlogos.net", "liblogo.com"
        ]

        let brandTokens = brandName
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        var ranked: [ProductImageCandidate] = []
        for cand in candidates {
            let murlLower = cand.murl.lowercased()
            let titleLower = cand.title.lowercased()
            let host = URL(string: cand.murl)?.host?.lowercased() ?? ""

            if badDomains.contains(where: { host.contains($0) || murlLower.contains($0) }) {
                continue
            }
            if badTitles.contains(where: { titleLower.contains($0) }) {
                continue
            }

            var score = 0
            if host.contains("upload.wikimedia.org") || murlLower.contains("upload.wikimedia.org") {
                score += 70
            } else if trustedDomains.contains(where: { host.contains($0) || murlLower.contains($0) }) {
                score += 45
            }

            if titleLower.contains("logo") || murlLower.contains("logo") {
                score += 10
            }

            let haystack = "\(titleLower) \(murlLower)"
            for token in brandTokens where haystack.contains(token) {
                score += 12
            }

            ranked.append(ProductImageCandidate(
                murl: cand.murl,
                turl: cand.turl,
                title: cand.title,
                purl: cand.purl,
                score: score
            ))
        }

        return ranked.sorted { $0.score > $1.score }
    }

    nonisolated static func auditBrandLogo(_ image: UIImage) -> ProductImageAuditResult {
        guard let cgImage = image.cgImage else {
            return ProductImageAuditResult(accepted: false, score: 0, reason: "invalid_cgimage")
        }
        let pw = cgImage.width
        let ph = cgImage.height
        guard min(pw, ph) >= 16 else {
            return ProductImageAuditResult(accepted: false, score: 0, reason: "too_small")
        }
        let ratio = Double(max(pw, ph)) / Double(max(1, min(pw, ph)))
        guard ratio <= 14.0 else {
            return ProductImageAuditResult(accepted: false, score: 0, reason: "aspect_ratio")
        }

        let size = 64
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return ProductImageAuditResult(accepted: false, score: 0, reason: "ctx_failed")
        }

        // Composite onto white with aspect-fit so ultra-wide wordmarks keep true proportions.
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        let iw = CGFloat(pw)
        let ih = CGFloat(ph)
        let scale = min(CGFloat(size) / max(1, iw), CGFloat(size) / max(1, ih))
        let dw = iw * scale
        let dh = ih * scale
        let drawRect = CGRect(
            x: (CGFloat(size) - dw) / 2.0,
            y: (CGFloat(size) - dh) / 2.0,
            width: dw,
            height: dh
        )
        ctx.draw(cgImage, in: drawRect)

        func pixelAt(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, lum: Double, spread: Double) {
            let idx = (y * size + x) * 4
            let r = Double(pixels[idx]) / 255.0
            let g = Double(pixels[idx + 1]) / 255.0
            let b = Double(pixels[idx + 2]) / 255.0
            let lum = (r + g + b) / 3.0
            let spread = max(r, g, b) - min(r, g, b)
            return (r, g, b, lum, spread)
        }

        // 1. Edge-by-edge checkerboard fake-PNG rejection
        let topEdge = (2..<(size - 2)).map { pixelAt($0, 2) }
        let bottomEdge = (2..<(size - 2)).map { pixelAt($0, size - 3) }
        let leftEdge = (2..<(size - 2)).map { pixelAt(2, $0) }
        let rightEdge = (2..<(size - 2)).map { pixelAt(size - 3, $0) }

        for edge in [topEdge, bottomEdge, leftEdge, rightEdge] {
            var transitions = 0
            var neutralGrayCount = 0
            var whiteCount = 0
            for i in 0..<edge.count {
                let cur = edge[i]
                let curWhite = cur.lum >= 0.93 && cur.spread <= 0.06
                let curGray = (0.64...0.90).contains(cur.lum) && cur.spread <= 0.06
                if curWhite { whiteCount += 1 }
                if curGray { neutralGrayCount += 1 }
                if i > 0 {
                    let prev = edge[i - 1]
                    let prevWhite = prev.lum >= 0.93 && prev.spread <= 0.06
                    let prevGray = (0.64...0.90).contains(prev.lum) && prev.spread <= 0.06
                    if (curWhite && prevGray) || (prevWhite && curGray) {
                        transitions += 1
                    }
                }
            }
            let grayRatio = Double(neutralGrayCount) / Double(max(1, edge.count))
            let whiteRatio = Double(whiteCount) / Double(max(1, edge.count))
            if transitions >= 6 || (grayRatio >= 0.22 && whiteRatio >= 0.22 && transitions >= 3) {
                return ProductImageAuditResult(accepted: false, score: 0.1, reason: "checkerboard_fake_png")
            }
        }

        // 2. White or solid-colored badge corners check
        let cornerOrigins = [(2, 2), (size - 6, 2), (2, size - 6), (size - 6, size - 6)]
        var whiteCorners = 0
        var uniformCorners = 0
        var cornerScoreSum = 0.0
        for (ox, oy) in cornerOrigins {
            var rs: [Double] = []
            var gs: [Double] = []
            var bs: [Double] = []
            var lums: [Double] = []
            var spreads: [Double] = []
            for dy in 0..<4 {
                for dx in 0..<4 {
                    let p = pixelAt(ox + dx, oy + dy)
                    rs.append(p.r)
                    gs.append(p.g)
                    bs.append(p.b)
                    lums.append(p.lum)
                    spreads.append(p.spread)
                }
            }
            let n = Double(lums.count)
            let meanLum = lums.reduce(0, +) / n
            let meanSpread = spreads.reduce(0, +) / n
            let meanR = rs.reduce(0, +) / n
            let meanG = gs.reduce(0, +) / n
            let meanB = bs.reduce(0, +) / n

            let lumVar = lums.reduce(0) { $0 + ($1 - meanLum) * ($1 - meanLum) } / n
            let rVar = rs.reduce(0) { $0 + ($1 - meanR) * ($1 - meanR) } / n
            let gVar = gs.reduce(0) { $0 + ($1 - meanG) * ($1 - meanG) } / n
            let bVar = bs.reduce(0) { $0 + ($1 - meanB) * ($1 - meanB) } / n

            cornerScoreSum += max(0.0, meanLum - meanSpread * 1.5)
            if meanLum >= 0.85 && meanSpread <= 0.08 && lumVar <= 0.008 {
                whiteCorners += 1
            }
            if lumVar <= 0.004 && rVar <= 0.004 && gVar <= 0.004 && bVar <= 0.004 {
                uniformCorners += 1
            }
        }
        let cornerScore = cornerScoreSum / Double(cornerOrigins.count)
        guard whiteCorners >= 3 || uniformCorners >= 3 else {
            return ProductImageAuditResult(accepted: false, score: cornerScore, reason: "non_studio_background")
        }

        // 3. Reject blank/solid images: verify clear contrast inside the logo region.
        let origin = pixelAt(6, 6)
        var maxDiff = 0.0
        for y in 6..<(size - 6) {
            for x in 6..<(size - 6) {
                let p = pixelAt(x, y)
                let diff = abs(p.r - origin.r) + abs(p.g - origin.g) + abs(p.b - origin.b)
                if diff > maxDiff {
                    maxDiff = diff
                }
            }
        }
        guard maxDiff >= 0.15 else {
            return ProductImageAuditResult(accepted: false, score: 0.1, reason: "blank_or_solid")
        }

        return ProductImageAuditResult(accepted: true, score: max(0.75, cornerScore), reason: nil)
    }

    // MARK: - Private Serialized Queue & Network

    private func processQueueIfNeeded() {
        guard !isProcessingQueue else { return }
        isProcessingQueue = true

        Task {
            defer { isProcessingQueue = false }
            while !pendingQueue.isEmpty {
                let (key, device) = pendingQueue.removeFirst()
                queuedKeys.remove(key)
                if cachedLogo(for: device) != nil || inFlightKeys.contains(key) {
                    continue
                }
                inFlightKeys.insert(key)
                let fetched = await fetchOfficialLogo(for: device)
                inFlightKeys.remove(key)

                if let fetched {
                    saveToCache(fetched, for: key)
                } else {
                    recentFailures[key] = Date()
                }

                // Serialize Wikimedia requests cleanly with a short interval to avoid HTTP 429 rate limiting.
                try? await Task.sleep(nanoseconds: 220_000_000)
            }
        }
    }

    private func fetchOfficialLogo(for device: NormalizedCameraDevice) async -> UIImage? {
        // Tier 1: Curated Wikimedia official brand logo PNG
        if let officialURL = Self.officialLogoURL(for: device.brand),
           let img = await downloadImage(url: officialURL, userAgent: Self.wikimediaUA),
           Self.auditBrandLogo(img).accepted {
            return img
        }

        // Tier 2: Bing async search fallback (used for `.other` brands or if Tier 1 fails)
        guard let brandName = Self.brandQueryName(for: device),
              let searchURL = DeviceProductPhotoService.bingAsyncSearchURL(
                forQuery: "\(brandName) official brand logo",
                count: 12
              ),
              let htmlData = await downloadData(
                url: searchURL,
                userAgent: Self.desktopUA,
                acceptLanguage: "en-US,en;q=0.9"
              ),
              let html = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .ascii) else {
            return nil
        }

        let candidates = DeviceProductPhotoService.parseBingAsyncCandidates(html: html)
        let ranked = Self.rankLogoCandidates(candidates, brandName: brandName)
        for cand in ranked.prefix(6) {
            let primaryURL = URL(string: cand.turl) ?? URL(string: cand.murl)
            let fallbackURL = cand.turl.isEmpty ? nil : URL(string: cand.murl)

            if let primaryURL,
               let img = await downloadImage(url: primaryURL, userAgent: Self.desktopUA),
               Self.auditBrandLogo(img).accepted {
                return img
            }
            if let fallbackURL, fallbackURL != primaryURL,
               let img = await downloadImage(url: fallbackURL, userAgent: Self.desktopUA),
               Self.auditBrandLogo(img).accepted {
                return img
            }
        }
        return nil
    }

    private func downloadImage(url: URL, userAgent: String) async -> UIImage? {
        guard let data = await downloadData(url: url, userAgent: userAgent),
              data.count > 200,
              let img = UIImage(data: data) else {
            return nil
        }
        return img
    }

    private func downloadData(url: URL, userAgent: String, acceptLanguage: String? = nil) async -> Data? {
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let acceptLanguage {
            req.setValue(acceptLanguage, forHTTPHeaderField: "Accept-Language")
        }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    private func saveToCache(_ image: UIImage, for key: String) {
        memoryCache[key] = image
        recentFailures.removeValue(forKey: key)
        if let png = image.pngData() {
            try? FileManager.default.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
            try? png.write(to: diskURL(for: key), options: .atomic)
        }
        revision += 1
    }

    private func diskURL(for key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDirectoryURL.appendingPathComponent("\(hash).png")
    }
}
