import Foundation

struct TakeoutSidecar: Decodable, Sendable {
    struct TimestampBox: Decodable, Sendable {
        let timestamp: String?
    }
    struct GeoData: Decodable, Sendable {
        let latitude: Double?
        let longitude: Double?
        let altitude: Double?
    }

    let title: String?
    let photoTakenTime: TimestampBox?
    let creationTime: TimestampBox?
    let geoData: GeoData?
    let geoDataExif: GeoData?
}

enum TakeoutMetadataParser {
    static func parseSidecar(at url: URL) -> EXIFSupplement? {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(TakeoutSidecar.self, from: data) else {
            return nil
        }
        return toSupplement(decoded)
    }

    static func toSupplement(_ sidecar: TakeoutSidecar) -> EXIFSupplement? {
        var dateTaken: Date?
        if let tsStr = sidecar.photoTakenTime?.timestamp ?? sidecar.creationTime?.timestamp,
           let seconds = Double(tsStr), seconds > 0 {
            dateTaken = Date(timeIntervalSince1970: seconds)
        }

        let geo = pickValidGeo(sidecar.geoDataExif) ?? pickValidGeo(sidecar.geoData)
        if dateTaken == nil && geo == nil {
            return nil
        }
        return EXIFSupplement(
            dateTaken: dateTaken,
            latitude: geo?.latitude,
            longitude: geo?.longitude,
            altitude: geo?.altitude
        )
    }

    /// Matches media file to Google Takeout JSON sidecars across `.json`, `.supplemental-metadata.json`, and 46-char truncated variants.
    static func findMatchingSidecar(for mediaURL: URL, jsonFilesByDir: [URL: [URL]]) -> URL? {
        let dir = mediaURL.deletingLastPathComponent()
        guard let candidates = jsonFilesByDir[dir], !candidates.isEmpty else {
            return nil
        }
        let mediaName = mediaURL.lastPathComponent
        let mediaBase = mediaURL.deletingPathExtension().lastPathComponent

        let exactCandidates = [
            "\(mediaName).json",
            "\(mediaName).supplemental-metadata.json",
            "\(mediaName).supplemental-metadat.json",
            "\(mediaBase).json"
        ]
        for target in exactCandidates {
            if let hit = candidates.first(where: { $0.lastPathComponent.caseInsensitiveCompare(target) == .orderedSame }) {
                return hit
            }
        }

        // Google Takeout truncates filename + suffix at 46-51 chars in long names
        let prefix = String(mediaName.prefix(36)).lowercased()
        if prefix.count >= 8 {
            return candidates.first {
                let candidateName = $0.lastPathComponent.lowercased()
                return candidateName.hasPrefix(prefix) && candidateName.hasSuffix(".json")
            }
        }
        return nil
    }

    private static func pickValidGeo(_ geo: TakeoutSidecar.GeoData?) -> TakeoutSidecar.GeoData? {
        guard let geo, let lat = geo.latitude, let lon = geo.longitude else { return nil }
        if lat == 0 && lon == 0 { return nil }
        guard (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else { return nil }
        return geo
    }
}
