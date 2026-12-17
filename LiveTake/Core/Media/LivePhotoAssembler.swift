import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum LivePhotoAssemblyError: LocalizedError {
    case invalidImageSource
    case imageMetadataWriteFailed
    case videoHasNoTrack
    case videoExportFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidImageSource:
            return "无法识别静态图片格式"
        case .imageMetadataWriteFailed:
            return "写入照片 EXIF 与实况标识符失败"
        case .videoHasNoTrack:
            return "实况视频不包含有效视频轨道"
        case .videoExportFailed(let reason):
            return "实况视频封装失败：\(reason)"
        }
    }
}

struct AssembledLivePhoto: Sendable {
    let photoURL: URL
    let videoURL: URL
    let assetIdentifier: String
    let didPassthroughDirectly: Bool
    let preservedEXIF: Bool
    let preservedGPS: Bool
    let exifSummary: EXIFSummary
}

enum LivePhotoAssembler {
    /// Assembles a still image + motion video into a valid Apple Live Photo pair while keeping original EXIF/GPS intact.
    static func assemble(
        stillImageData: Data,
        stillFilenameExtension: String?,
        videoData: Data,
        presentationTimestampUs: Int64?,
        supplement: EXIFSupplement?,
        workingDirectory: URL
    ) async throws -> AssembledLivePhoto {
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)

        let ext = normalizedImageExtension(from: stillImageData, fallback: stillFilenameExtension)
        let rawPhotoURL = workingDirectory.appendingPathComponent("raw_still_\(UUID().uuidString).\(ext)")
        let rawVideoURL = workingDirectory.appendingPathComponent("raw_motion_\(UUID().uuidString).mov")
        try stillImageData.write(to: rawPhotoURL, options: .atomic)
        try videoData.write(to: rawVideoURL, options: .atomic)

        defer {
            // Only remove raw temp files if we created newly assembled files
        }

        let initialSummary = EXIFInspector.inspect(data: stillImageData)
        let needsSupplement = supplementNeedsApplication(summary: initialSummary, supplement: supplement)

        // Fast zero-reencode path for native Apple Live Photos whose IDs and metadata are already valid
        if !needsSupplement,
           let existingPhotoID = initialSummary.makerAppleContentID,
           !existingPhotoID.isEmpty,
           await isNativeLiveVideoValid(videoURL: rawVideoURL, expectedAssetID: existingPhotoID) {
            return AssembledLivePhoto(
                photoURL: rawPhotoURL,
                videoURL: rawVideoURL,
                assetIdentifier: existingPhotoID,
                didPassthroughDirectly: true,
                preservedEXIF: initialSummary.hasCameraExposureInfo || initialSummary.dateTaken != nil,
                preservedGPS: initialSummary.coordinate != nil,
                exifSummary: initialSummary
            )
        }

        let assetID = UUID().uuidString
        let finalPhotoURL = workingDirectory.appendingPathComponent("live_still_\(UUID().uuidString).\(ext)")
        let finalVideoURL = workingDirectory.appendingPathComponent("live_video_\(UUID().uuidString).mov")

        try writeImagePreservingEXIF(
            sourceData: stillImageData,
            outputURL: finalPhotoURL,
            assetIdentifier: assetID,
            supplement: supplement
        )

        try await writeQuickTimeLiveVideo(
            inputURL: rawVideoURL,
            outputURL: finalVideoURL,
            assetIdentifier: assetID,
            presentationTimestampUs: presentationTimestampUs
        )

        try? FileManager.default.removeItem(at: rawPhotoURL)
        try? FileManager.default.removeItem(at: rawVideoURL)

        let finalSummary = EXIFInspector.inspect(url: finalPhotoURL)
        return AssembledLivePhoto(
            photoURL: finalPhotoURL,
            videoURL: finalVideoURL,
            assetIdentifier: assetID,
            didPassthroughDirectly: false,
            preservedEXIF: finalSummary.hasCameraExposureInfo || finalSummary.dateTaken != nil,
            preservedGPS: finalSummary.coordinate != nil,
            exifSummary: finalSummary
        )
    }

    /// Writes a still photo (non-Live) merging any EXIFSupplement (e.g. Takeout JSON) while keeping existing EXIF/GPS.
    static func prepareStillPhoto(
        stillImageData: Data,
        stillFilenameExtension: String?,
        supplement: EXIFSupplement?,
        workingDirectory: URL
    ) throws -> (photoURL: URL, exifSummary: EXIFSummary) {
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let ext = normalizedImageExtension(from: stillImageData, fallback: stillFilenameExtension)
        let summary = EXIFInspector.inspect(data: stillImageData)

        // Preserve animated multi-frame images (GIF / WebP / APNG) untouched instead of flattening to frame 0
        if let source = CGImageSourceCreateWithData(stillImageData as CFData, nil),
           CGImageSourceGetCount(source) > 1 {
            let outURL = workingDirectory.appendingPathComponent("animated_\(UUID().uuidString).\(ext)")
            try stillImageData.write(to: outURL, options: .atomic)
            return (outURL, summary)
        }

        if !supplementNeedsApplication(summary: summary, supplement: supplement) {
            let outURL = workingDirectory.appendingPathComponent("still_\(UUID().uuidString).\(ext)")
            try stillImageData.write(to: outURL, options: .atomic)
            return (outURL, summary)
        }

        let outURL = workingDirectory.appendingPathComponent("still_merged_\(UUID().uuidString).\(ext)")
        try writeImagePreservingEXIF(
            sourceData: stillImageData,
            outputURL: outURL,
            assetIdentifier: nil,
            supplement: supplement
        )
        return (outURL, EXIFInspector.inspect(url: outURL))
    }

    // MARK: - Image Metadata Merging

    static func writeImagePreservingEXIF(
        sourceData: Data,
        outputURL: URL,
        assetIdentifier: String?,
        supplement: EXIFSupplement?
    ) throws {
        guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil),
              let sourceType = CGImageSourceGetType(source) else {
            throw LivePhotoAssemblyError.invalidImageSource
        }

        let existingProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        var mergedProps: [String: Any] = [:]

        var tiff = existingProps[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        var exif = existingProps[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        var gps = existingProps[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
        var makerApple = existingProps[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any] ?? [:]

        if let assetIdentifier {
            makerApple["17"] = assetIdentifier
            mergedProps[kCGImagePropertyMakerAppleDictionary as String] = makerApple
        }

        if let supplement {
            if exif[kCGImagePropertyExifDateTimeOriginal as String] == nil,
               let dateTaken = supplement.dateTaken {
                let formatted = EXIFInspector.formatExifDate(dateTaken)
                exif[kCGImagePropertyExifDateTimeOriginal as String] = formatted.dateString
                exif[kCGImagePropertyExifDateTimeDigitized as String] = formatted.dateString
                exif[kCGImagePropertyExifOffsetTimeOriginal as String] = formatted.offsetString
                if tiff[kCGImagePropertyTIFFDateTime as String] == nil {
                    tiff[kCGImagePropertyTIFFDateTime as String] = formatted.dateString
                }
            }
            if tiff[kCGImagePropertyTIFFMake as String] == nil, let make = supplement.make, !make.isEmpty {
                tiff[kCGImagePropertyTIFFMake as String] = make
            }
            if tiff[kCGImagePropertyTIFFModel as String] == nil, let model = supplement.model, !model.isEmpty {
                tiff[kCGImagePropertyTIFFModel as String] = model
            }
            if exif[kCGImagePropertyExifFocalLength as String] == nil, let focal = supplement.focalLength, focal > 0 {
                exif[kCGImagePropertyExifFocalLength as String] = focal
            }
            if exif[kCGImagePropertyExifFNumber as String] == nil, let fNum = supplement.fNumber, fNum > 0 {
                exif[kCGImagePropertyExifFNumber as String] = fNum
            }
            if exif[kCGImagePropertyExifISOSpeedRatings as String] == nil, let iso = supplement.iso, iso > 0 {
                exif[kCGImagePropertyExifISOSpeedRatings as String] = [iso]
            }
            if exif[kCGImagePropertyExifExposureTime as String] == nil, let exp = supplement.exposureTime, exp > 0 {
                exif[kCGImagePropertyExifExposureTime as String] = exp
            }
            if gps[kCGImagePropertyGPSLatitude as String] == nil,
               let lat = supplement.latitude,
               let lon = supplement.longitude,
               !(lat == 0 && lon == 0),
               (-90.0...90.0).contains(lat),
               (-180.0...180.0).contains(lon) {
                gps[kCGImagePropertyGPSLatitude as String] = abs(lat)
                gps[kCGImagePropertyGPSLatitudeRef as String] = lat >= 0 ? "N" : "S"
                gps[kCGImagePropertyGPSLongitude as String] = abs(lon)
                gps[kCGImagePropertyGPSLongitudeRef as String] = lon >= 0 ? "E" : "W"
                if let alt = supplement.altitude {
                    gps[kCGImagePropertyGPSAltitude as String] = abs(alt)
                    gps[kCGImagePropertyGPSAltitudeRef as String] = alt < 0 ? 1 : 0
                }
            }
        }

        if !tiff.isEmpty { mergedProps[kCGImagePropertyTIFFDictionary as String] = tiff }
        if !exif.isEmpty { mergedProps[kCGImagePropertyExifDictionary as String] = exif }
        if !gps.isEmpty { mergedProps[kCGImagePropertyGPSDictionary as String] = gps }

        mergedProps[kCGImageDestinationMergeMetadata as String] = true
        mergedProps[kCGImageDestinationLossyCompressionQuality as String] = 0.98

        guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, sourceType, 1, nil) else {
            throw LivePhotoAssemblyError.imageMetadataWriteFailed
        }

        CGImageDestinationAddImageFromSource(destination, source, 0, mergedProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw LivePhotoAssemblyError.imageMetadataWriteFailed
        }
    }

    // MARK: - QuickTime Live Video Packaging

    static func writeQuickTimeLiveVideo(
        inputURL: URL,
        outputURL: URL,
        assetIdentifier: String,
        presentationTimestampUs: Int64?
    ) async throws {
        // Attempt passthrough first (zero video/audio re-encoding); fallback to H.264/AAC if container refuses passthrough.
        do {
            try await transcodeOrPassthroughQuickTime(
                inputURL: inputURL,
                outputURL: outputURL,
                assetIdentifier: assetIdentifier,
                presentationTimestampUs: presentationTimestampUs,
                passthrough: true
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            try await transcodeOrPassthroughQuickTime(
                inputURL: inputURL,
                outputURL: outputURL,
                assetIdentifier: assetIdentifier,
                presentationTimestampUs: presentationTimestampUs,
                passthrough: false
            )
        }
    }

    private static func transcodeOrPassthroughQuickTime(
        inputURL: URL,
        outputURL: URL,
        assetIdentifier: String,
        presentationTimestampUs: Int64?,
        passthrough: Bool
    ) async throws {
        let asset = AVURLAsset(url: inputURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let sourceVideoTrack = videoTracks.first else {
            throw LivePhotoAssemblyError.videoHasNoTrack
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        let preferredTransform = try await sourceVideoTrack.load(.preferredTransform)
        let naturalSize = try await sourceVideoTrack.load(.naturalSize)
        let videoFormats = try await sourceVideoTrack.load(.formatDescriptions)

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

        // Top-level QuickTime content identifier linking video to still image
        let contentIDItem = AVMutableMetadataItem()
        contentIDItem.keySpace = .quickTimeMetadata
        contentIDItem.key = "com.apple.quicktime.content.identifier" as NSString
        contentIDItem.value = assetIdentifier as NSString
        contentIDItem.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [contentIDItem]

        // Video reader + writer
        let readerVideoOutput: AVAssetReaderTrackOutput
        let writerVideoInput: AVAssetWriterInput

        if passthrough {
            readerVideoOutput = AVAssetReaderTrackOutput(track: sourceVideoTrack, outputSettings: nil)
            writerVideoInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: nil,
                sourceFormatHint: videoFormats.first
            )
        } else {
            let videoReadSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
            readerVideoOutput = AVAssetReaderTrackOutput(track: sourceVideoTrack, outputSettings: videoReadSettings)
            let width = max(2, Int(abs(naturalSize.width)))
            let height = max(2, Int(abs(naturalSize.height)))
            let bitRate = max(6_000_000, width * height * 8)
            let videoWriteSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitRate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
            writerVideoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriteSettings)
        }

        readerVideoOutput.alwaysCopiesSampleData = false
        writerVideoInput.expectsMediaDataInRealTime = false
        writerVideoInput.transform = preferredTransform

        guard reader.canAdd(readerVideoOutput), writer.canAdd(writerVideoInput) else {
            throw LivePhotoAssemblyError.videoExportFailed("无法配置视频轨道")
        }
        reader.add(readerVideoOutput)
        writer.add(writerVideoInput)

        // Optional audio reader + writer
        var readerAudioOutput: AVAssetReaderTrackOutput?
        var writerAudioInput: AVAssetWriterInput?

        if let sourceAudioTrack = audioTracks.first {
            let audioFormats = try await sourceAudioTrack.load(.formatDescriptions)
            if passthrough {
                let aOut = AVAssetReaderTrackOutput(track: sourceAudioTrack, outputSettings: nil)
                let aIn = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: nil,
                    sourceFormatHint: audioFormats.first
                )
                aOut.alwaysCopiesSampleData = false
                aIn.expectsMediaDataInRealTime = false
                if reader.canAdd(aOut), writer.canAdd(aIn) {
                    reader.add(aOut)
                    writer.add(aIn)
                    readerAudioOutput = aOut
                    writerAudioInput = aIn
                }
            } else {
                let aOut = AVAssetReaderTrackOutput(
                    track: sourceAudioTrack,
                    outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM]
                )
                let aIn = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVNumberOfChannelsKey: 2,
                        AVSampleRateKey: 44100,
                        AVEncoderBitRateKey: 128_000
                    ]
                )
                aOut.alwaysCopiesSampleData = false
                aIn.expectsMediaDataInRealTime = false
                if reader.canAdd(aOut), writer.canAdd(aIn) {
                    reader.add(aOut)
                    writer.add(aIn)
                    readerAudioOutput = aOut
                    writerAudioInput = aIn
                }
            }
        }

        // Timed metadata track: com.apple.quicktime.still-image-time
        let spec: NSDictionary = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier: "mdta/com.apple.quicktime.still-image-time",
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType: kCMMetadataBaseDataType_SInt8
        ]
        var metaDesc: CMFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray,
            formatDescriptionOut: &metaDesc
        )
        guard status == noErr, let formatDescription = metaDesc else {
            throw LivePhotoAssemblyError.videoExportFailed("无法创建 still-image-time 元数据格式")
        }

        let metadataInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: formatDescription)
        let metadataAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadataInput)
        guard writer.canAdd(metadataInput) else {
            throw LivePhotoAssemblyError.videoExportFailed("无法添加实况时间轨道")
        }
        writer.add(metadataInput)

        guard writer.startWriting() else {
            throw LivePhotoAssemblyError.videoExportFailed(writer.error?.localizedDescription ?? "Writer 启动失败")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw LivePhotoAssemblyError.videoExportFailed(reader.error?.localizedDescription ?? "Reader 启动失败")
        }

        writer.startSession(atSourceTime: .zero)

        // Write still-image-time sample
        let stillPTS = resolveStillImageTime(presentationTimestampUs: presentationTimestampUs, duration: duration)
        let stillItem = AVMutableMetadataItem()
        stillItem.key = "com.apple.quicktime.still-image-time" as NSString
        stillItem.keySpace = .quickTimeMetadata
        stillItem.dataType = kCMMetadataBaseDataType_SInt8 as String
        stillItem.value = 0 as NSNumber
        let sampleDuration = CMTime(value: 1, timescale: 600)
        let group = AVTimedMetadataGroup(items: [stillItem], timeRange: CMTimeRange(start: stillPTS, duration: sampleDuration))
        if metadataInput.isReadyForMoreMediaData {
            metadataAdaptor.append(group)
        }
        metadataInput.markAsFinished()

        // Pump video and audio tracks concurrently using serial queues
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let pumpGroup = DispatchGroup()

            pumpGroup.enter()
            let videoQueue = DispatchQueue(label: "com.kslengyu.livetake.assembler.video")
            writerVideoInput.requestMediaDataWhenReady(on: videoQueue) {
                while writerVideoInput.isReadyForMoreMediaData {
                    if let sample = readerVideoOutput.copyNextSampleBuffer() {
                        if !writerVideoInput.append(sample) {
                            reader.cancelReading()
                            break
                        }
                    } else {
                        writerVideoInput.markAsFinished()
                        pumpGroup.leave()
                        break
                    }
                }
            }

            if let aOut = readerAudioOutput, let aIn = writerAudioInput {
                pumpGroup.enter()
                let audioQueue = DispatchQueue(label: "com.kslengyu.livetake.assembler.audio")
                aIn.requestMediaDataWhenReady(on: audioQueue) {
                    while aIn.isReadyForMoreMediaData {
                        if let sample = aOut.copyNextSampleBuffer() {
                            if !aIn.append(sample) {
                                break
                            }
                        } else {
                            aIn.markAsFinished()
                            pumpGroup.leave()
                            break
                        }
                    }
                }
            }

            pumpGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                continuation.resume()
            }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw LivePhotoAssemblyError.videoExportFailed(reader.error?.localizedDescription ?? "读取源视频失败")
        }

        await writer.finishWriting()
        if writer.status != .completed {
            throw LivePhotoAssemblyError.videoExportFailed(writer.error?.localizedDescription ?? "封装完成状态异常")
        }
    }

    // MARK: - Helpers

    private static func isNativeLiveVideoValid(videoURL: URL, expectedAssetID: String) async -> Bool {
        let asset = AVURLAsset(url: videoURL)
        guard let metadata = try? await asset.load(.metadata) else { return false }
        let matchedID = metadata.contains { item in
            let keyStr = (item.key as? String) ?? item.commonKey?.rawValue ?? ""
            return keyStr == "com.apple.quicktime.content.identifier"
                && (item.stringValue == expectedAssetID)
        }
        guard matchedID else { return false }
        guard let metadataTracks = try? await asset.loadTracks(withMediaType: .metadata),
              !metadataTracks.isEmpty else {
            return false
        }
        for track in metadataTracks {
            if let formats = try? await track.load(.formatDescriptions) {
                for desc in formats {
                    if let identifiers = CMMetadataFormatDescriptionGetIdentifiers(desc) as? [String],
                       identifiers.contains("mdta/com.apple.quicktime.still-image-time") {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func supplementNeedsApplication(summary: EXIFSummary, supplement: EXIFSupplement?) -> Bool {
        guard let supplement else { return false }
        if summary.dateTaken == nil && supplement.dateTaken != nil { return true }
        if summary.coordinate == nil && supplement.latitude != nil && supplement.longitude != nil { return true }
        if summary.make == nil && supplement.make != nil { return true }
        if summary.model == nil && supplement.model != nil { return true }
        if summary.fNumber == nil && supplement.fNumber != nil { return true }
        if summary.focalLength == nil && supplement.focalLength != nil { return true }
        if summary.iso == nil && supplement.iso != nil { return true }
        if summary.exposureTime == nil && supplement.exposureTime != nil { return true }
        return false
    }

    private static func resolveStillImageTime(presentationTimestampUs: Int64?, duration: CMTime) -> CMTime {
        guard duration.isValid && duration.isNumeric && duration.seconds > 0 else {
            return .zero
        }
        if let us = presentationTimestampUs, us >= 0 {
            let candidate = CMTime(value: us, timescale: 1_000_000)
            if candidate < duration {
                return candidate
            }
        }
        return CMTimeMultiplyByFloat64(duration, multiplier: 0.5)
    }

    private static func normalizedImageExtension(from data: Data, fallback: String?) -> String {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let uti = CGImageSourceGetType(source) as String?,
           let utType = UTType(uti),
           let ext = utType.preferredFilenameExtension {
            return ext.lowercased()
        }
        let cleaned = fallback?.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        return (cleaned?.isEmpty == false) ? cleaned! : "jpg"
    }
}
