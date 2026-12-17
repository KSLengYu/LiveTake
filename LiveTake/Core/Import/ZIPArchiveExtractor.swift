import Foundation
import Compression

enum ZIPExtractorError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case unsafePath(String)
    case decompressionFailed

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "ZIP 文件结构无效或已损坏"
        case .unsupportedCompression(let method):
            return "不支持的 ZIP 压缩算法（method \(method)）"
        case .unsafePath(let path):
            return "检测到不安全的归档路径：\(path)"
        case .decompressionFailed:
            return "ZIP 数据解压失败"
        }
    }
}

/// Pure Swift ZIP extractor built on Apple's Compression framework (supports STORE, DEFLATE, and ZIP64).
enum ZIPArchiveExtractor {
    private static let endOfCentralDirSignature: UInt32 = 0x06054B50
    private static let zip64EOCDSignature: UInt32 = 0x06064B50
    private static let zip64LocatorSignature: UInt32 = 0x07064B50
    private static let centralDirFileSignature: UInt32 = 0x02014B50
    private static let localFileHeaderSignature: UInt32 = 0x04034B50

    static func extract(archiveURL: URL, to destinationDirectory: URL) throws -> [URL] {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        return try extract(data: data, to: destinationDirectory)
    }

    static func extract(data: Data, to destinationDirectory: URL) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let canonicalDest = destinationDirectory.standardizedFileURL.resolvingSymlinksInPath()

        guard let eocdOffset = findEndOfCentralDirectory(in: data) else {
            throw ZIPExtractorError.invalidArchive
        }

        var totalEntries = Int(readUInt16LE(data, at: eocdOffset + 10))
        var centralDirOffset = Int(readUInt32LE(data, at: eocdOffset + 16))

        if totalEntries == 0xFFFF || centralDirOffset == Int(UInt32.max) {
            if let zip64 = resolveZIP64EOCD(in: data, eocdOffset: eocdOffset) {
                totalEntries = zip64.totalEntries
                centralDirOffset = zip64.centralDirOffset
            }
        }

        guard centralDirOffset >= 0, centralDirOffset < data.count else {
            throw ZIPExtractorError.invalidArchive
        }

        var cursor = centralDirOffset
        var extractedURLs: [URL] = []

        for _ in 0..<totalEntries {
            guard cursor + 46 <= data.count,
                  readUInt32LE(data, at: cursor) == centralDirFileSignature else {
                throw ZIPExtractorError.invalidArchive
            }

            let compressionMethod = readUInt16LE(data, at: cursor + 10)
            var compressedSize = Int(readUInt32LE(data, at: cursor + 20))
            var uncompressedSize = Int(readUInt32LE(data, at: cursor + 24))
            let fileNameLen = Int(readUInt16LE(data, at: cursor + 28))
            let extraLen = Int(readUInt16LE(data, at: cursor + 30))
            let commentLen = Int(readUInt16LE(data, at: cursor + 32))
            var localHeaderOffset = Int(readUInt32LE(data, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLen
            let extraEnd = nameEnd + extraLen
            guard extraEnd + commentLen <= data.count else { throw ZIPExtractorError.invalidArchive }
            let rawName = String(data: data.subdata(in: nameStart..<nameEnd), encoding: .utf8)
                ?? String(data: data.subdata(in: nameStart..<nameEnd), encoding: .isoLatin1)
                ?? ""

            if compressedSize == Int(UInt32.max) || uncompressedSize == Int(UInt32.max) || localHeaderOffset == Int(UInt32.max) {
                let extraData = data.subdata(in: nameEnd..<extraEnd)
                let resolved = parseZIP64ExtraField(
                    extraData,
                    needsUncompressed: uncompressedSize == Int(UInt32.max),
                    needsCompressed: compressedSize == Int(UInt32.max),
                    needsOffset: localHeaderOffset == Int(UInt32.max)
                )
                if let u = resolved.uncompressedSize { uncompressedSize = u }
                if let c = resolved.compressedSize { compressedSize = c }
                if let o = resolved.localHeaderOffset { localHeaderOffset = o }
            }

            cursor = extraEnd + commentLen

            // Skip directory entries and macOS AppleDouble resource forks
            if rawName.isEmpty || rawName.hasSuffix("/") || rawName.contains("__MACOSX/") {
                continue
            }

            let targetURL = try safeDestinationURL(for: rawName, baseDirectory: canonicalDest)

            // Locate compressed payload via local header
            guard localHeaderOffset + 30 <= data.count,
                  readUInt32LE(data, at: localHeaderOffset) == localFileHeaderSignature else {
                throw ZIPExtractorError.invalidArchive
            }
            let localNameLen = Int(readUInt16LE(data, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(data, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= data.count else {
                throw ZIPExtractorError.invalidArchive
            }

            let payload = data.subdata(in: payloadStart..<payloadEnd)
            let outputData: Data

            switch compressionMethod {
            case 0: // STORE
                outputData = payload
            case 8: // DEFLATE (raw deflate stream)
                outputData = try inflateRawDeflate(payload, expectedSize: uncompressedSize)
            default:
                throw ZIPExtractorError.unsupportedCompression(compressionMethod)
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try outputData.write(to: targetURL, options: .atomic)
            extractedURLs.append(targetURL)
        }

        return extractedURLs
    }

    private static func safeDestinationURL(for relativePath: String, baseDirectory: URL) throws -> URL {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        if normalized.hasPrefix("/") {
            throw ZIPExtractorError.unsafePath(relativePath)
        }
        let components = normalized.split(separator: "/").map(String.init)
        if components.contains("..") || components.contains(".") && components.count == 1 {
            throw ZIPExtractorError.unsafePath(relativePath)
        }
        var candidate = baseDirectory
        for comp in components where !comp.isEmpty {
            candidate.appendPathComponent(comp, isDirectory: false)
        }
        let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
        let basePrefix = baseDirectory.path.hasSuffix("/") ? baseDirectory.path : baseDirectory.path + "/"
        guard resolved.path.hasPrefix(basePrefix) else {
            throw ZIPExtractorError.unsafePath(relativePath)
        }
        return resolved
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        let minOffset = max(0, data.count - 65557)
        var offset = data.count - 22
        while offset >= minOffset {
            if readUInt32LE(data, at: offset) == endOfCentralDirSignature {
                return offset
            }
            offset -= 1
        }
        return nil
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        if compressed.isEmpty && expectedSize == 0 {
            return Data()
        }
        let bufferSize = max(65536, min(expectedSize > 0 ? expectedSize : 65536, 4 * 1024 * 1024))
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { dstBuffer.deallocate() }

        var stream = compression_stream(
            dst_ptr: dstBuffer,
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw ZIPExtractorError.decompressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        var output = Data()
        if expectedSize > 0 {
            output.reserveCapacity(expectedSize)
        }

        try compressed.withUnsafeBytes { rawBuf in
            guard let basePtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                throw ZIPExtractorError.decompressionFailed
            }
            stream.src_ptr = basePtr
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = bufferSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = bufferSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    break
                }
                if status == COMPRESSION_STATUS_ERROR {
                    throw ZIPExtractorError.decompressionFailed
                }
                if produced == 0 && stream.src_size == 0 {
                    break
                }
            }
        }
        return output
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        UInt64(readUInt32LE(data, at: offset)) | (UInt64(readUInt32LE(data, at: offset + 4)) << 32)
    }

    private static func resolveZIP64EOCD(in data: Data, eocdOffset: Int) -> (totalEntries: Int, centralDirOffset: Int)? {
        let locatorOffset = eocdOffset - 20
        guard locatorOffset >= 0, readUInt32LE(data, at: locatorOffset) == zip64LocatorSignature else {
            return nil
        }
        let zip64EOCDOffset = Int(readUInt64LE(data, at: locatorOffset + 8))
        guard zip64EOCDOffset >= 0,
              zip64EOCDOffset + 56 <= data.count,
              readUInt32LE(data, at: zip64EOCDOffset) == zip64EOCDSignature else {
            return nil
        }
        let total = Int(readUInt64LE(data, at: zip64EOCDOffset + 32))
        let cdOffset = Int(readUInt64LE(data, at: zip64EOCDOffset + 48))
        return (total, cdOffset)
    }

    private static func parseZIP64ExtraField(
        _ extra: Data,
        needsUncompressed: Bool,
        needsCompressed: Bool,
        needsOffset: Bool
    ) -> (uncompressedSize: Int?, compressedSize: Int?, localHeaderOffset: Int?) {
        var pos = 0
        while pos + 4 <= extra.count {
            let headerID = readUInt16LE(extra, at: pos)
            let dataSize = Int(readUInt16LE(extra, at: pos + 2))
            let bodyStart = pos + 4
            let bodyEnd = bodyStart + dataSize
            guard bodyEnd <= extra.count else { break }

            if headerID == 0x0001 {
                var fieldPos = bodyStart
                var uSize: Int?
                var cSize: Int?
                var offset: Int?
                if needsUncompressed && fieldPos + 8 <= bodyEnd {
                    uSize = Int(readUInt64LE(extra, at: fieldPos))
                    fieldPos += 8
                }
                if needsCompressed && fieldPos + 8 <= bodyEnd {
                    cSize = Int(readUInt64LE(extra, at: fieldPos))
                    fieldPos += 8
                }
                if needsOffset && fieldPos + 8 <= bodyEnd {
                    offset = Int(readUInt64LE(extra, at: fieldPos))
                }
                return (uSize, cSize, offset)
            }
            pos = bodyEnd
        }
        return (nil, nil, nil)
    }
}
