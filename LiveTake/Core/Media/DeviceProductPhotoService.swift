import Foundation
import CryptoKit
import CoreGraphics
import UIKit

struct ProductImageAuditResult: Sendable {
    let accepted: Bool
    let score: Double
    let reason: String?
}

struct ProductImageCandidate: Sendable {
    let murl: String
    let turl: String
    let title: String
    let purl: String
    let score: Int
}

@MainActor
final class DeviceProductPhotoService: ObservableObject {
    static let shared = DeviceProductPhotoService()

    @Published private(set) var revision: Int = 0

    private var memoryCache: [String: UIImage] = [:]
    private var inFlightKeys: Set<String> = []
    private var recentFailures: [String: Date] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    private nonisolated static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private var baseTakeDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LiveTake", isDirectory: true)
    }

    private var cacheDirectoryURL: URL {
        baseTakeDir.appendingPathComponent("DeviceProductCache_v3", isDirectory: true)
    }

    private init() {
        for legacyName in ["DeviceProductCache", "DeviceProductCache_v2"] {
            let legacyDir = baseTakeDir.appendingPathComponent(legacyName, isDirectory: true)
            if FileManager.default.fileExists(atPath: legacyDir.path) {
                try? FileManager.default.removeItem(at: legacyDir)
            }
        }
    }

    func cachedImage(for device: NormalizedCameraDevice) -> UIImage? {
        guard !device.isUnknown && device.allowOnlineProductLookup else { return nil }
        let key = device.displayName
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
        guard !device.isUnknown && device.allowOnlineProductLookup else { return }
        let key = device.displayName
        if cachedImage(for: device) != nil || inFlightKeys.contains(key) {
            return
        }
        if let lastFail = recentFailures[key], Date().timeIntervalSince(lastFail) < 180 {
            return
        }

        inFlightKeys.insert(key)
        Task {
            defer { inFlightKeys.remove(key) }
            let variantIdx = variantIndex(for: key)
            if let best = await fetchProductImage(for: device, variantIndex: variantIdx) {
                saveToCache(best, for: key)
            } else {
                recentFailures[key] = Date()
            }
        }
    }

    func cycleVariant(for device: NormalizedCameraDevice) async {
        guard !device.isUnknown && device.allowOnlineProductLookup else { return }
        let key = device.displayName
        let nextIdx = variantIndex(for: key) + 1

        if let hit = await fetchProductImage(for: device, variantIndex: nextIdx) {
            setVariantIndex(nextIdx, for: key)
            saveToCache(hit, for: key)
        } else if let wrappedHit = await fetchProductImage(for: device, variantIndex: 0) {
            setVariantIndex(0, for: key)
            saveToCache(wrappedHit, for: key)
        }
    }

    func clearCache() {
        memoryCache.removeAll()
        recentFailures.removeAll()
        try? FileManager.default.removeItem(at: cacheDirectoryURL)
        revision += 1
    }

    // MARK: - Tier 1: GSMArena Direct Catalog Slugs

    private nonisolated static let gsmarenaAppleSlugs: [String: String] = [
        "iphone 3gs": "apple-iphone-3gs",
        "iphone 4": "apple-iphone-4",
        "iphone 4s": "apple-iphone-4s",
        "iphone 5": "apple-iphone-5",
        "iphone 5s": "apple-iphone-5s",
        "iphone 5c": "apple-iphone-5c",
        "iphone 6": "apple-iphone-6-4",
        "iphone 6 plus": "apple-iphone-6-plus",
        "iphone 6s": "apple-iphone-6s",
        "iphone 6s plus": "apple-iphone-6s-plus",
        "iphone se (1st generation)": "apple-iphone-5se-ofic",
        "iphone se": "apple-iphone-5se-ofic",
        "iphone 7": "apple-iphone-7r4",
        "iphone 7 plus": "apple-iphone-7-plus-r2",
        "iphone 8": "apple-iphone-8",
        "iphone 8 plus": "apple-iphone-8-plus",
        "iphone x": "apple-iphone-x",
        "iphone xr": "apple-iphone-xr",
        "iphone xs": "apple-iphone-xs",
        "iphone xs max": "apple-iphone-xs-max",
        "iphone 11": "apple-iphone-11",
        "iphone 11 pro": "apple-iphone-11-pro",
        "iphone 11 pro max": "apple-iphone-11-pro-max-",
        "iphone se (2nd generation)": "apple-iphone-se-2020",
        "iphone 12 mini": "apple-iphone-12-mini",
        "iphone 12": "apple-iphone-12",
        "iphone 12 pro": "apple-iphone-12-pro",
        "iphone 12 pro max": "apple-iphone-12-pro-max",
        "iphone 13 mini": "apple-iphone-13-mini",
        "iphone 13": "apple-iphone-13",
        "iphone 13 pro": "apple-iphone-13-pro",
        "iphone 13 pro max": "apple-iphone-13-pro-max",
        "iphone se (3rd generation)": "apple-iphone-se-2022",
        "iphone 14": "apple-iphone-14",
        "iphone 14 plus": "apple-iphone-14-plus",
        "iphone 14 pro": "apple-iphone-14-pro",
        "iphone 14 pro max": "apple-iphone-14-pro-max-",
        "iphone 15": "apple-iphone-15",
        "iphone 15 plus": "apple-iphone-15-plus-",
        "iphone 15 pro": "apple-iphone-15-pro",
        "iphone 15 pro max": "apple-iphone-15-pro-max",
        "iphone 16": "apple-iphone-16",
        "iphone 16 plus": "apple-iphone-16-plus",
        "iphone 16 pro": "apple-iphone-16-pro",
        "iphone 16 pro max": "apple-iphone-16-pro-max",
        "iphone 16e": "apple-iphone-16e",
        "iphone 17": "apple-iphone-17",
        "iphone 17 air": "apple-iphone-air",
        "iphone air": "apple-iphone-air",
        "iphone 17 pro": "apple-iphone-17-pro",
        "iphone 17 pro max": "apple-iphone-17-pro-max"
    ]

    nonisolated static func gsmarenaSlugCandidates(for device: NormalizedCameraDevice) -> [String] {
        guard device.isPhoneOrTablet else { return [] }
        let low = device.displayName
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Original 2007 iPhone has no standard bigpic slug; let Tier 2 search handle it directly.
        if low == "iphone" { return [] }

        if let exact = gsmarenaAppleSlugs[low] {
            return [exact]
        }

        if low.hasPrefix("ipad") {
            if low.contains("pro") && low.contains("11") {
                if low.contains("1st") { return ["apple-ipad-pro-11-2018"] }
                if low.contains("2nd") { return ["apple-ipad-pro-11-2020"] }
                if low.contains("3rd") { return ["apple-ipad-pro-11-2021"] }
                if low.contains("4th") { return ["apple-ipad-pro-11-2022", "apple-ipad-pro-11-2024"] }
                return ["apple-ipad-pro-11-2024", "apple-ipad-pro-11-2022"]
            }
            if low.contains("pro") && low.contains("13") {
                return ["apple-ipad-pro-13-2024"]
            }
            if low.contains("pro") && low.contains("12.9") {
                return ["apple-ipad-pro-129-2022", "apple-ipad-pro-129-2021"]
            }
            if low.contains("air") {
                return ["apple-ipad-air-11-2024", "apple-ipad-air-5-2022"]
            }
            if low.contains("mini") {
                return ["apple-ipad-mini-2024", "apple-ipad-mini-2021"]
            }
            return ["apple-ipad-10-2022", "apple-ipad-102-2021"]
        }

        let slug = low
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard !slug.isEmpty else { return [] }

        let compact = slug.replacingOccurrences(
            of: "([a-z])-([0-9])",
            with: "$1$2",
            options: .regularExpression
        )

        var out: [String] = []
        if low.hasPrefix("redmi ") {
            out.append("xiaomi-\(slug)")
            if compact != slug { out.append("xiaomi-\(compact)") }
        } else if low.hasPrefix("galaxy ") {
            out.append("samsung-\(slug)")
            if compact != slug { out.append("samsung-\(compact)") }
        } else if low.hasPrefix("pixel ") {
            out.append("google-\(slug)")
            if compact != slug { out.append("google-\(compact)") }
        }

        out.append(slug)
        if compact != slug {
            out.append(compact)
        }

        if slug.hasSuffix("-ultra") || slug.hasSuffix("-pro-max") {
            out.append("\(slug)-")
            if compact != slug {
                out.append("\(compact)-")
            }
        }

        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    nonisolated static func gsmarenaURL(forSlug slug: String) -> URL? {
        URL(string: "https://fdn2.gsmarena.com/vv/bigpic/\(slug).jpg")
    }

    // MARK: - Tier 2 & Tier 3: Structured Bing Async Search + Fallback Queries

    nonisolated static func bingAsyncSearchQuery(for device: NormalizedCameraDevice) -> String {
        let base = device.displayName
            .replacingOccurrences(of: "α", with: "a")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if device.brand == .apple && base.lowercased() == "iphone" {
            return "Apple iPhone 2G 2007 original phone"
        }
        if device.isPhoneOrTablet {
            return "\(base) smartphone"
        }
        return base.lowercased().contains("camera") ? "\(base) product" : "\(base) camera product"
    }

    nonisolated static func bingAsyncSearchURL(forQuery query: String, count: Int = 15) -> URL? {
        var components = URLComponents(string: "https://www.bing.com/images/async")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "first", value: "1"),
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "mmasync", value: "1")
        ]
        return components?.url
    }

    nonisolated static func parseBingAsyncCandidates(html: String) -> [ProductImageCandidate] {
        guard let regex = try? NSRegularExpression(pattern: #"m="(\{[^"]+\})""#) else {
            return []
        }
        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        var candidates: [ProductImageCandidate] = []
        candidates.reserveCapacity(matches.count)

        for match in matches {
            guard match.numberOfRanges >= 2 else { continue }
            let escaped = nsHTML.substring(with: match.range(at: 1))
            let jsonStr = unescapeHTMLEntities(escaped)
            guard let data = jsonStr.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let murl = (dict["murl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let turl = (dict["turl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !turl.isEmpty || !murl.isEmpty else { continue }
            let title = (dict["t"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let purl = (dict["purl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            candidates.append(ProductImageCandidate(murl: murl, turl: turl, title: title, purl: purl, score: 0))
        }
        return candidates
    }

    nonisolated static func rankCandidates(
        _ candidates: [ProductImageCandidate],
        for device: NormalizedCameraDevice
    ) -> [ProductImageCandidate] {
        let badDomains = [
            "dreamstime", "shutterstock", "istockphoto", "123rf", "alamy", "depositphotos",
            "vecteezy", "freepik", "pngwing", "pngtree", "cleanpng", "clipart", "iconfinder",
            "flaticon", "stock.adobe", "gettyimages", "olx.", "karousell", "gumtree", "offerup",
            "pinterest", "pinimg", "free3d", "cults3d"
        ]
        let tierADomains = [
            "store.storeimages.cdn-apple.com", "cdsassets.apple.com",
            "m-cdn.phonearena.com", "cdn.beebom.com"
        ]
        let tierBDomains = [
            "m.media-amazon.com", "i5.walmartimages.com", "pisces.bbystatic.com",
            "static.bhphoto.com", "images.crutchfieldonline.com", "c1.neweggimages.com",
            "cdn.cs.1worldsync.com", "cdn.idealo.com", "static.swappa.com",
            "se-cdn.djiits.com", "dji-official-fe.djicdn.com", "consumer.huawei.com",
            "ricoh-imaging", "canon."
        ]
        let badTitleWords = [
            "all colors", "color options", "colors", "lineup", " vs ", "versus",
            "comparison", "compare ", " case", "cover", "screen protector", "tempered",
            "sticker", "unboxing", "hands-on", "wallpaper", "mockup", "vector",
            "icon", "silhouette", "schematic", "battery", "repair", "charger",
            "cable", "combo", "bundle"
        ]

        let cleanName = device.displayName
            .replacingOccurrences(of: "α", with: "a")
            .lowercased()
        let nameTokens = cleanName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 || $0.allSatisfy(\.isNumber) }
        let digitTokens = nameTokens.filter { $0.allSatisfy(\.isNumber) }

        var ranked: [ProductImageCandidate] = []
        for cand in candidates {
            let murlLower = cand.murl.lowercased()
            let titleLower = cand.title.lowercased()
            let host = URL(string: cand.murl)?.host?.lowercased() ?? ""

            if badDomains.contains(where: { host.contains($0) || murlLower.contains($0) }) {
                continue
            }
            if badTitleWords.contains(where: { titleLower.contains($0) }) {
                continue
            }

            var score = 0
            if murlLower.contains("fdn2.gsmarena.com/vv/bigpic/") {
                score += 70
            } else if tierADomains.contains(where: { host.contains($0) }) {
                score += 50
            } else if tierBDomains.contains(where: { host.contains($0) }) {
                score += 35
            } else if murlLower.contains("fdn2.gsmarena.com/vv/pics/") {
                score += 10
            }

            let haystack = "\(titleLower) \(murlLower)"
            let tokenHits = nameTokens.filter { haystack.contains($0) }.count
            score += tokenHits * 8

            if !digitTokens.isEmpty {
                let allDigitsMatched = digitTokens.allSatisfy { haystack.contains($0) }
                if !allDigitsMatched {
                    score -= 30
                }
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

    nonisolated static func searchQueries(for device: NormalizedCameraDevice) -> [String] {
        var base = device.displayName
            .replacingOccurrences(of: "α", with: "a")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if device.brand == .apple && base.lowercased() == "iphone" {
            return [
                "Apple iPhone 2G 2007 official product",
                "iPhone 2G original 2007",
                "iPhone 1st generation 2007 studio",
                "Apple iPhone 1st gen 2007"
            ]
        }

        let cameraBrands: Set<CameraBrand> = [.sony, .canon, .nikon, .fujifilm, .leica, .ricoh, .hasselblad, .panasonic, .olympus]
        if cameraBrands.contains(device.brand) && !base.lowercased().contains("camera") {
            base += " camera"
        }

        return [
            "\(base) official product",
            "\(base) studio product",
            "\(base) product",
            "\(base) official"
        ]
    }

    nonisolated static func candidateURL(forQuery query: String) -> URL? {
        var components = URLComponents(string: "https://tse1.mm.bing.net/th")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "w", value: "320"),
            URLQueryItem(name: "h", value: "320"),
            URLQueryItem(name: "c", value: "7"),
            URLQueryItem(name: "rs", value: "1"),
            URLQueryItem(name: "p", value: "0")
        ]
        return components?.url
    }

    // MARK: - Visual Quality Audit

    nonisolated static func whiteCornerScore(of image: UIImage) -> Double {
        auditProductImage(image).score
    }

    nonisolated static func auditProductImage(
        _ image: UIImage,
        isPhone: Bool = false
    ) -> ProductImageAuditResult {
        guard let cgImage = image.cgImage else {
            return ProductImageAuditResult(accepted: false, score: 0, reason: "invalid_cgimage")
        }
        let pw = cgImage.width
        let ph = cgImage.height
        guard min(pw, ph) >= 100 else {
            return ProductImageAuditResult(accepted: false, score: 0, reason: "too_small")
        }
        let ratio = Double(max(pw, ph)) / Double(max(1, min(pw, ph)))
        guard ratio <= 2.1 else {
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

        // Fill solid white before drawing so transparent PNG cutouts are composited onto white.
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        func pixelAt(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, lum: Double, spread: Double) {
            let idx = (y * size + x) * 4
            let r = Double(pixels[idx]) / 255.0
            let g = Double(pixels[idx + 1]) / 255.0
            let b = Double(pixels[idx + 2]) / 255.0
            let lum = (r + g + b) / 3.0
            let spread = max(r, g, b) - min(r, g, b)
            return (r, g, b, lum, spread)
        }

        // 1. Edge-by-edge fake-PNG checkerboard detection (each edge evaluated independently).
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

        // 2. Studio corners check (white studio OR uniform studio backdrop).
        let cornerOrigins = [(2, 2), (size - 6, 2), (2, size - 6), (size - 6, size - 6)]
        var whiteCorners = 0
        var uniformCorners = 0
        var cornerScoreSum = 0.0
        for (ox, oy) in cornerOrigins {
            var lums: [Double] = []
            var spreads: [Double] = []
            for dy in 0..<4 {
                for dx in 0..<4 {
                    let p = pixelAt(ox + dx, oy + dy)
                    lums.append(p.lum)
                    spreads.append(p.spread)
                }
            }
            let meanLum = lums.reduce(0, +) / Double(lums.count)
            let meanSpread = spreads.reduce(0, +) / Double(spreads.count)
            let variance = lums.reduce(0) { $0 + ($1 - meanLum) * ($1 - meanLum) } / Double(lums.count)
            cornerScoreSum += max(0.0, meanLum - meanSpread * 1.5)
            if meanLum >= 0.84 && meanSpread <= 0.08 && variance <= 0.008 {
                whiteCorners += 1
            }
            if variance <= 0.004 && meanSpread <= 0.08 {
                uniformCorners += 1
            }
        }
        let cornerScore = cornerScoreSum / Double(cornerOrigins.count)
        guard whiteCorners >= 3 || uniformCorners >= 4 else {
            return ProductImageAuditResult(accepted: false, score: cornerScore, reason: "non_white_background")
        }

        // 3. Reject multi-color / multi-device lineup photos for phones/tablets.
        if isPhone && whiteCorners >= 3 {
            var clusters = 0
            var inCluster = false
            let heightSpan = Double((size - 6) - 6)
            for x in 4..<(size - 4) {
                var fg = 0
                for y in 6..<(size - 6) {
                    let p = pixelAt(x, y)
                    if !(p.lum >= 0.90 && p.spread <= 0.08) {
                        fg += 1
                    }
                }
                let ratioX = Double(fg) / max(1.0, heightSpan)
                if !inCluster && ratioX >= 0.22 {
                    clusters += 1
                    inCluster = true
                } else if inCluster && ratioX <= 0.06 {
                    inCluster = false
                }
            }
            if clusters >= 3 {
                return ProductImageAuditResult(accepted: false, score: 0.15, reason: "multi_device_lineup")
            }
        }

        // 4. Subject coverage + flat neon clipart / solid square rejection.
        var subjectCount = 0
        var interiorCount = 0
        var neonCount = 0
        var subjectLumBuckets = Set<Int>()
        var allLumBuckets = Set<Int>()

        for y in 6..<(size - 6) {
            for x in 6..<(size - 6) {
                interiorCount += 1
                let p = pixelAt(x, y)
                let allBucket = min(15, max(0, Int(p.lum * 16.0)))
                allLumBuckets.insert(allBucket)

                let maxC = max(p.r, max(p.g, p.b))
                let minC = min(p.r, min(p.g, p.b))
                let sat = maxC > 0 ? (maxC - minC) / maxC : 0
                let isNeon = sat > 0.82 && maxC > 0.65

                let isWhiteBg = p.lum >= 0.90 && p.spread <= 0.08
                if !isWhiteBg {
                    subjectCount += 1
                    if isNeon { neonCount += 1 }
                    subjectLumBuckets.insert(allBucket)
                } else if whiteCorners < 3 && isNeon {
                    neonCount += 1
                }
            }
        }

        if whiteCorners >= 3 {
            let subjectRatio = Double(subjectCount) / Double(max(1, interiorCount))
            guard subjectRatio >= 0.06 && subjectRatio <= 0.96 else {
                return ProductImageAuditResult(accepted: false, score: cornerScore * 0.5, reason: "bad_subject_coverage")
            }
            let neonRatio = Double(neonCount) / Double(max(1, subjectCount))
            if neonRatio > 0.45 || (neonRatio > 0.22 && subjectLumBuckets.count < 10) || (subjectLumBuckets.count < 7 && subjectRatio < 0.60) {
                return ProductImageAuditResult(accepted: false, score: 0.2, reason: "flat_or_neon_clipart")
            }
            return ProductImageAuditResult(accepted: true, score: cornerScore, reason: nil)
        } else {
            let neonRatio = Double(neonCount) / Double(max(1, interiorCount))
            if allLumBuckets.count < 6 || neonRatio > 0.45 {
                return ProductImageAuditResult(accepted: false, score: 0.2, reason: "flat_or_neon_clipart")
            }
            return ProductImageAuditResult(accepted: true, score: 0.62, reason: "uniform_studio")
        }
    }

    // MARK: - Private Network & Disk

    private func fetchProductImage(for device: NormalizedCameraDevice, variantIndex: Int) async -> UIImage? {
        let isPhone = device.isPhoneOrTablet
        let slugs = Self.gsmarenaSlugCandidates(for: device)

        if variantIndex == 0 {
            // Tier 1: Direct GSMArena single-device white studio shot
            for slug in slugs {
                if let url = Self.gsmarenaURL(forSlug: slug),
                   let img = await downloadImage(url: url),
                   Self.auditProductImage(img, isPhone: isPhone).accepted {
                    return img
                }
            }

            // Tier 2: Bing structured async search with domain/title ranking
            let asyncQuery = Self.bingAsyncSearchQuery(for: device)
            let ranked = await fetchBingRankedCandidates(query: asyncQuery, device: device)
            var uniformFallback: UIImage?

            for cand in ranked.prefix(8) {
                if let img = await downloadCandidateImage(cand) {
                    let audit = Self.auditProductImage(img, isPhone: isPhone)
                    if audit.accepted {
                        if audit.reason == nil {
                            return img
                        } else if uniformFallback == nil {
                            uniformFallback = img
                        }
                    }
                }
            }
            if let uniformFallback {
                return uniformFallback
            }

            // Tier 3: Legacy tse1 thumbnail queries as final fallback
            for query in Self.searchQueries(for: device) {
                if let url = Self.candidateURL(forQuery: query),
                   let img = await downloadImage(url: url),
                   Self.auditProductImage(img, isPhone: isPhone).accepted {
                    return img
                }
            }
            return nil
        }

        // variantIndex > 0: cycle across Tier 1, Tier 2, Tier 3 candidate URLs
        var candidateURLPairs: [(primary: URL, fallback: URL?)] = []
        for slug in slugs {
            if let u = Self.gsmarenaURL(forSlug: slug) {
                candidateURLPairs.append((u, nil))
            }
        }
        let asyncQuery = Self.bingAsyncSearchQuery(for: device)
        let ranked = await fetchBingRankedCandidates(query: asyncQuery, device: device)
        for cand in ranked.prefix(10) {
            if cand.murl.lowercased().contains("fdn2.gsmarena.com/vv/bigpic/"),
               let mURL = URL(string: cand.murl) {
                candidateURLPairs.append((mURL, URL(string: cand.turl)))
            } else if let tURL = URL(string: cand.turl) {
                candidateURLPairs.append((tURL, URL(string: cand.murl)))
            } else if let mURL = URL(string: cand.murl) {
                candidateURLPairs.append((mURL, nil))
            }
        }
        for query in Self.searchQueries(for: device) {
            if let u = Self.candidateURL(forQuery: query) {
                candidateURLPairs.append((u, nil))
            }
        }

        guard !candidateURLPairs.isEmpty else { return nil }
        let start = variantIndex % candidateURLPairs.count
        for offset in 0..<candidateURLPairs.count {
            let pair = candidateURLPairs[(start + offset) % candidateURLPairs.count]
            if let img = await downloadImage(url: pair.primary),
               Self.auditProductImage(img, isPhone: isPhone).accepted {
                return img
            }
            if let fb = pair.fallback,
               let img = await downloadImage(url: fb),
               Self.auditProductImage(img, isPhone: isPhone).accepted {
                return img
            }
        }
        return nil
    }

    private func fetchBingRankedCandidates(
        query: String,
        device: NormalizedCameraDevice
    ) async -> [ProductImageCandidate] {
        guard let url = Self.bingAsyncSearchURL(forQuery: query),
              let data = await downloadData(url: url, acceptLanguage: "en-US,en;q=0.9"),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return []
        }
        let parsed = Self.parseBingAsyncCandidates(html: html)
        return Self.rankCandidates(parsed, for: device)
    }

    private func downloadCandidateImage(_ candidate: ProductImageCandidate) async -> UIImage? {
        if candidate.murl.lowercased().contains("fdn2.gsmarena.com/vv/bigpic/"),
           let mURL = URL(string: candidate.murl),
           let img = await downloadImage(url: mURL) {
            return img
        }
        if let tURL = URL(string: candidate.turl),
           let img = await downloadImage(url: tURL) {
            return img
        }
        if let mURL = URL(string: candidate.murl) {
            return await downloadImage(url: mURL)
        }
        return nil
    }

    private func downloadImage(url: URL) async -> UIImage? {
        guard let data = await downloadData(url: url),
              data.count > 1000,
              let img = UIImage(data: data) else {
            return nil
        }
        return img
    }

    private func downloadData(url: URL, acceptLanguage: String? = nil) async -> Data? {
        var req = URLRequest(url: url)
        req.setValue(Self.desktopUA, forHTTPHeaderField: "User-Agent")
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

    private nonisolated static func unescapeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private func saveToCache(_ image: UIImage, for key: String) {
        memoryCache[key] = image
        recentFailures.removeValue(forKey: key)
        if let jpg = image.jpegData(compressionQuality: 0.9) {
            try? FileManager.default.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
            try? jpg.write(to: diskURL(for: key), options: .atomic)
        }
        revision += 1
    }

    private func diskURL(for deviceName: String) -> URL {
        let hash = SHA256.hash(data: Data(deviceName.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDirectoryURL.appendingPathComponent("\(hash).jpg")
    }

    private func variantIndex(for key: String) -> Int {
        UserDefaults.standard.integer(forKey: "livetake.productVariant.\(key)")
    }

    private func setVariantIndex(_ idx: Int, for key: String) {
        UserDefaults.standard.set(idx, forKey: "livetake.productVariant.\(key)")
    }
}
