import Foundation

struct ExtractedMotionPhoto: Sendable {
    let stillImageData: Data
    let videoData: Data
    let presentationTimestampUs: Int64?
    let format: MotionFormatDetected
}

enum AndroidMotionPhotoParser {
    private static let nonVideoBrands: Set<String> = [
        "heic", "heix", "hevc", "hevx", "mif1", "msf1", "avif", "avis", "jp2 ", "jpx "
    ]

    static func extract(from data: Data) -> ExtractedMotionPhoto? {
        guard data.count > 64 else { return nil }

        // 1. XMP Motion Photo v2 (Google / Pixel / Android 11+) & MicroVideo v1
        if let xmpExtracted = extractFromXMP(data: data) {
            return xmpExtracted
        }

        // 2. Samsung MotionPhoto_Data marker
        if let samsungExtracted = extractFromSamsungMarker(data: data) {
            return samsungExtracted
        }

        // 3. Strict JPEG segment parser -> true main-image EOI (0xFF 0xD9) -> trailing MP4
        if isJPEG(data), let jpegEOIExtracted = extractFromTrailingJPEGVideo(data: data) {
            return jpegEOIExtracted
        }

        // 4. HEIC / ISO BMFF trailing or secondary appended MP4 container
        if isHEICOrISOBMFF(data), let heicExtracted = extractFromTrailingISOBMFF(data: data) {
            return heicExtracted
        }

        // 5. Deep fallback scan for third-party apps with non-standard gaps or JPEG headers
        if let deepExtracted = extractByDeepMP4Scan(data: data) {
            return deepExtracted
        }

        return nil
    }

    // MARK: - 1. XMP Container Directory / MicroVideoOffset

    private static func extractFromXMP(data: Data) -> ExtractedMotionPhoto? {
        let searchLimit = min(data.count, 512 * 1024)
        let headSlice = data.subdata(in: 0..<searchLimit)
        guard let xmpStartRange = headSlice.range(of: Data("<x:xmpmeta".utf8))
            ?? headSlice.range(of: Data("<rdf:RDF".utf8)) else {
            return nil
        }

        let tailLimit = min(data.count, xmpStartRange.lowerBound + 256 * 1024)
        let xmpWindow = data.subdata(in: xmpStartRange.lowerBound..<tailLimit)
        let endRange = xmpWindow.range(of: Data("</x:xmpmeta>".utf8))
            ?? xmpWindow.range(of: Data("</rdf:RDF>".utf8))
        let xmpData = endRange.map { xmpWindow.subdata(in: 0..<$0.upperBound) } ?? xmpWindow
        guard let xmpString = String(data: xmpData, encoding: .utf8) ?? String(data: xmpData, encoding: .isoLatin1) else {
            return nil
        }

        let presentationUs = extractInt64AttrOrTag(in: xmpString, names: [
            "GCamera:MotionPhotoPresentationTimestampUs",
            "GCamera:MicroVideoPresentationTimestampUs"
        ])

        // 1a. Motion Photo v2: Container:Directory
        if xmpString.contains("MotionPhoto") || xmpString.contains("Container:Directory") {
            let items = parseContainerItems(from: xmpString)
            if let videoItem = items.first(where: {
                ($0.semantic?.lowercased() == "motionphoto" || ($0.mime?.lowercased().hasPrefix("video/") == true))
                && ($0.length ?? 0) > 256
            }), let videoLen = videoItem.length {
                let padding = videoItem.padding ?? 0
                let videoEnd = data.count - padding
                let videoStart = videoEnd - videoLen
                if videoStart > 0 && videoEnd <= data.count && isValidMP4Header(data, at: videoStart) {
                    let rawVideo = data.subdata(in: videoStart..<videoEnd)
                    let trimmedVideo = trimToValidMP4Bounds(rawVideo) ?? rawVideo
                    let still = cleanStillData(data.subdata(in: 0..<videoStart))
                    return ExtractedMotionPhoto(
                        stillImageData: still,
                        videoData: trimmedVideo,
                        presentationTimestampUs: presentationUs,
                        format: .androidMotionPhotoV2
                    )
                }
            }
        }

        // 1b. MicroVideo v1: GCamera:MicroVideoOffset
        if let microOffset = extractInt64AttrOrTag(in: xmpString, names: ["GCamera:MicroVideoOffset"]),
           microOffset > 256 && Int(microOffset) < data.count {
            let videoStart = data.count - Int(microOffset)
            if isValidMP4Header(data, at: videoStart) {
                let rawVideo = data.subdata(in: videoStart..<data.count)
                let trimmedVideo = trimToValidMP4Bounds(rawVideo) ?? rawVideo
                let still = cleanStillData(data.subdata(in: 0..<videoStart))
                return ExtractedMotionPhoto(
                    stillImageData: still,
                    videoData: trimmedVideo,
                    presentationTimestampUs: presentationUs,
                    format: .androidMicroVideoV1
                )
            }
        }

        return nil
    }

    private struct ContainerItem {
        var mime: String?
        var semantic: String?
        var length: Int?
        var padding: Int?
    }

    private static func parseContainerItems(from xmp: String) -> [ContainerItem] {
        var results: [ContainerItem] = []
        let pattern = "<(?:Container:Item|rdf:li)[^>]*>(?:.*?</rdf:li>)?"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return results
        }
        let ns = xmp as NSString
        for match in regex.matches(in: xmp, range: NSRange(location: 0, length: ns.length)) {
            let block = ns.substring(with: match.range)
            var item = ContainerItem()
            item.mime = extractAttr(in: block, name: "Item:Mime")
            item.semantic = extractAttr(in: block, name: "Item:Semantic")
            if let lenStr = extractAttr(in: block, name: "Item:Length"), let len = Int(lenStr) {
                item.length = len
            }
            if let padStr = extractAttr(in: block, name: "Item:Padding"), let pad = Int(padStr) {
                item.padding = pad
            }
            if item.mime != nil || item.semantic != nil || item.length != nil {
                results.append(item)
            }
        }
        return results
    }

    private static func extractAttr(in text: String, name: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        let patterns = [
            "\(escaped)\\s*=\\s*\"([^\"]+)\"",
            "<\(escaped)>([^<]+)</\(escaped)>"
        ]
        for p in patterns {
            if let regex = try? NSRegularExpression(pattern: p),
               let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
               m.numberOfRanges > 1 {
                return (text as NSString).substring(with: m.range(at: 1))
            }
        }
        return nil
    }

    private static func extractInt64AttrOrTag(in text: String, names: [String]) -> Int64? {
        for name in names {
            if let str = extractAttr(in: text, name: name),
               let val = Int64(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return val
            }
        }
        return nil
    }

    // MARK: - 2. Samsung MotionPhoto_Data

    private static func extractFromSamsungMarker(data: Data) -> ExtractedMotionPhoto? {
        let marker = Data("MotionPhoto_Data".utf8)
        guard let markerRange = data.range(of: marker) else { return nil }
        let searchStart = markerRange.upperBound
        let searchEnd = min(data.count, searchStart + 64)
        var mp4Start: Int?
        var cursor = searchStart
        while cursor + 12 <= searchEnd {
            if isValidMP4Header(data, at: cursor) {
                mp4Start = cursor
                break
            }
            cursor += 1
        }
        guard let validStart = mp4Start else { return nil }

        let candidateVideo = data.subdata(in: validStart..<data.count)
        let trimmedVideo = trimToValidMP4Bounds(candidateVideo) ?? candidateVideo
        guard trimmedVideo.count > 256 else { return nil }

        let still = cleanStillData(data.subdata(in: 0..<markerRange.lowerBound))
        return ExtractedMotionPhoto(
            stillImageData: still,
            videoData: trimmedVideo,
            presentationTimestampUs: nil,
            format: .samsungMotionPhoto
        )
    }

    // MARK: - 3. Strict JPEG Main Image EOI Parser

    private static func extractFromTrailingJPEGVideo(data: Data) -> ExtractedMotionPhoto? {
        guard let eoiEnd = findMainJPEGEndOfImage(in: data),
              eoiEnd < data.count - 12 else {
            return nil
        }

        var pos = eoiEnd
        let limit = data.count - 12
        while pos <= limit {
            if isValidMP4Header(data, at: pos) {
                let candidate = data.subdata(in: pos..<data.count)
                if let trimmed = trimToValidMP4Bounds(candidate), trimmed.count > 256 {
                    let still = data.subdata(in: 0..<eoiEnd)
                    return ExtractedMotionPhoto(
                        stillImageData: still,
                        videoData: trimmed,
                        presentationTimestampUs: nil,
                        format: .androidAppendedMP4
                    )
                }
            }
            pos += 1
        }
        return nil
    }

    /// Walks top-level JPEG markers so APP1 EXIF thumbnails containing 0xFFD9 are skipped properly.
    static func findMainJPEGEndOfImage(in data: Data) -> Int? {
        guard data.count >= 4, data[0] == 0xFF, data[1] == 0xD8 else { return nil }
        var offset = 2
        let count = data.count

        while offset + 1 < count {
            if data[offset] != 0xFF {
                offset += 1
                continue
            }
            while offset < count && data[offset] == 0xFF {
                offset += 1
            }
            guard offset < count else { return nil }
            let marker = data[offset]
            offset += 1

            // Standalone markers without length
            if marker == 0x00 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) || marker == 0xD8 {
                continue
            }
            if marker == 0xD9 {
                return offset
            }

            guard offset + 1 < count else { return nil }
            let segLen = (Int(data[offset]) << 8) | Int(data[offset + 1])
            guard segLen >= 2, offset + segLen <= count else { return nil }
            offset += segLen

            // Start of Scan (0xDA): scan entropy-coded stream until unstuffed 0xFFD9
            if marker == 0xDA {
                while offset + 1 < count {
                    if data[offset] == 0xFF {
                        let next = data[offset + 1]
                        if next == 0x00 {
                            offset += 2
                            continue
                        }
                        if next >= 0xD0 && next <= 0xD7 {
                            offset += 2
                            continue
                        }
                        if next == 0xFF {
                            offset += 1
                            continue
                        }
                        if next == 0xD9 {
                            return offset + 2
                        }
                        // Other marker (e.g. DNL / second scan)
                        offset += 2
                        if offset + 1 < count {
                            let nextSeg = (Int(data[offset]) << 8) | Int(data[offset + 1])
                            if nextSeg >= 2 && offset + nextSeg <= count {
                                offset += nextSeg
                                continue
                            }
                        }
                    }
                    offset += 1
                }
                return nil
            }
        }
        return nil
    }

    // MARK: - 4. Trailing MP4 after HEIC / ISO BMFF container

    private static func extractFromTrailingISOBMFF(data: Data) -> ExtractedMotionPhoto? {
        guard let firstContainerEnd = isoBMFFContainerEnd(data: data),
              firstContainerEnd < data.count - 16 else {
            return nil
        }

        let scanEnd = min(data.count - 12, firstContainerEnd + 1024)
        var pos = firstContainerEnd
        while pos <= scanEnd {
            if isValidMP4Header(data, at: pos) {
                let candidate = data.subdata(in: pos..<data.count)
                let trimmed = trimToValidMP4Bounds(candidate) ?? candidate
                if trimmed.count > 256 {
                    return ExtractedMotionPhoto(
                        stillImageData: data.subdata(in: 0..<firstContainerEnd),
                        videoData: trimmed,
                        presentationTimestampUs: nil,
                        format: .androidAppendedMP4
                    )
                }
            }
            pos += 1
        }
        return nil
    }

    private static func extractByDeepMP4Scan(data: Data) -> ExtractedMotionPhoto? {
        guard data.count > 512 else { return nil }
        let ftypTag = Data("ftyp".utf8)
        var searchStart = 256
        while let match = data.range(of: ftypTag, options: [], in: searchStart..<data.count) {
            let boxStart = match.lowerBound - 4
            if boxStart > 128 && isValidMP4Header(data, at: boxStart) {
                let candidate = data.subdata(in: boxStart..<data.count)
                if let trimmed = trimToValidMP4Bounds(candidate), trimmed.count > 256 {
                    let still = cleanStillData(data.subdata(in: 0..<boxStart))
                    return ExtractedMotionPhoto(
                        stillImageData: still,
                        videoData: trimmed,
                        presentationTimestampUs: nil,
                        format: .androidAppendedMP4
                    )
                }
            }
            searchStart = match.upperBound
        }
        return nil
    }

    // MARK: - ISO BMFF Helpers

    private static func isJPEG(_ data: Data) -> Bool {
        data.count >= 2 && data[0] == 0xFF && data[1] == 0xD8
    }

    private static func isHEICOrISOBMFF(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let tag = String(data: data.subdata(in: 4..<8), encoding: .ascii)
        return tag == "ftyp"
    }

    private static func isValidMP4Header(_ data: Data, at offset: Int) -> Bool {
        guard offset >= 0, offset + 12 <= data.count else { return false }
        let size = readUInt32BE(data, at: offset)
        guard size >= 16 && size <= 512 else { return false }
        guard data.subdata(in: (offset + 4)..<(offset + 8)) == Data("ftyp".utf8) else { return false }
        let brand = String(data: data.subdata(in: (offset + 8)..<(offset + 12)), encoding: .ascii) ?? ""
        guard isPrintableFourCC(brand) else { return false }
        return !nonVideoBrands.contains(brand.lowercased())
    }

    /// Walks top-level MP4 boxes to strip trailing Samsung SEFT or padding data.
    static func trimToValidMP4Bounds(_ data: Data) -> Data? {
        guard isValidMP4Header(data, at: 0) else { return nil }
        var offset = 0
        var seenMoovOrMoof = false
        var seenMdat = false

        while offset + 8 <= data.count {
            let size32 = readUInt32BE(data, at: offset)
            let boxType = String(data: data.subdata(in: (offset + 4)..<(offset + 8)), encoding: .ascii) ?? ""

            // Stop immediately if we hit Samsung SEFT or unknown non-ISO BMFF trailer
            if boxType == "SEFT" || !isPrintableFourCC(boxType) {
                break
            }

            var boxSize: Int
            if size32 == 1 {
                guard offset + 16 <= data.count else { break }
                let size64 = readUInt64BE(data, at: offset + 8)
                guard size64 >= 16 && size64 <= UInt64(data.count - offset) else { break }
                boxSize = Int(size64)
            } else if size32 == 0 {
                boxSize = data.count - offset
            } else {
                guard size32 >= 8 && Int(size32) <= data.count - offset else { break }
                boxSize = Int(size32)
            }

            if boxType == "moov" || boxType == "moof" { seenMoovOrMoof = true }
            if boxType == "mdat" { seenMdat = true }

            offset += boxSize
            if size32 == 0 { break }
        }

        guard seenMoovOrMoof && seenMdat && offset > 0 else { return nil }
        return offset == data.count ? data : data.subdata(in: 0..<offset)
    }

    private static func isoBMFFContainerEnd(data: Data) -> Int? {
        guard isHEICOrISOBMFF(data) else { return nil }
        var offset = 0
        while offset + 8 <= data.count {
            let size32 = readUInt32BE(data, at: offset)
            let boxType = String(data: data.subdata(in: (offset + 4)..<(offset + 8)), encoding: .ascii) ?? ""
            if boxType == "ftyp" && offset > 0 {
                return offset
            }
            if !isPrintableFourCC(boxType) {
                break
            }
            var boxSize: Int
            if size32 == 1 {
                guard offset + 16 <= data.count else { break }
                let size64 = readUInt64BE(data, at: offset + 8)
                guard size64 >= 16 && size64 <= UInt64(data.count - offset) else { break }
                boxSize = Int(size64)
            } else if size32 == 0 {
                return data.count
            } else {
                guard size32 >= 8 && Int(size32) <= data.count - offset else { break }
                boxSize = Int(size32)
            }
            offset += boxSize
        }
        return offset > 0 ? offset : nil
    }

    private static func cleanStillData(_ raw: Data) -> Data {
        if isJPEG(raw), let eoiEnd = findMainJPEGEndOfImage(in: raw) {
            return raw.subdata(in: 0..<eoiEnd)
        }
        return raw
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
        | (UInt32(data[offset + 1]) << 16)
        | (UInt32(data[offset + 2]) << 8)
        | UInt32(data[offset + 3])
    }

    private static func readUInt64BE(_ data: Data, at offset: Int) -> UInt64 {
        (UInt64(readUInt32BE(data, at: offset)) << 32) | UInt64(readUInt32BE(data, at: offset + 4))
    }

    private static func isPrintableFourCC(_ s: String) -> Bool {
        s.count == 4 && s.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value <= 0x7E }
    }
}
