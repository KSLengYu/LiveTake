import Foundation
import CryptoKit
import UIKit

@MainActor
final class CustomDeviceImageStore: ObservableObject {
    static let shared = CustomDeviceImageStore()

    @Published private(set) var revision: Int = 0
    private var memoryCache: [String: UIImage] = [:]

    private var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LiveTake", isDirectory: true)
            .appendingPathComponent("DevicePhotos", isDirectory: true)
    }

    private init() {}

    func image(for deviceName: String) -> UIImage? {
        if let hit = memoryCache[deviceName] {
            return hit
        }
        let url = fileURL(for: deviceName)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let img = UIImage(data: data) else {
            return nil
        }
        memoryCache[deviceName] = img
        return img
    }

    func hasCustomImage(for deviceName: String) -> Bool {
        if memoryCache[deviceName] != nil { return true }
        return FileManager.default.fileExists(atPath: fileURL(for: deviceName).path)
    }

    func setImage(_ image: UIImage, for deviceName: String) {
        let resized = downscaled(image: image, maxDimension: 256)
        guard let pngData = resized.pngData() else { return }
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try pngData.write(to: fileURL(for: deviceName), options: .atomic)
            memoryCache[deviceName] = resized
            revision += 1
        } catch {
            // Ignore write errors gracefully
        }
    }

    func removeImage(for deviceName: String) {
        memoryCache.removeValue(forKey: deviceName)
        try? FileManager.default.removeItem(at: fileURL(for: deviceName))
        revision += 1
    }

    func customDeviceNamesWithImages() -> [String] {
        guard let items = try? FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return []
        }
        return items.compactMap { url in
            guard url.pathExtension == "meta",
                  let str = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return str
        }
    }

    private func fileURL(for deviceName: String) -> URL {
        let hash = SHA256.hash(data: Data(deviceName.utf8)).map { String(format: "%02x", $0) }.joined()
        return directoryURL.appendingPathComponent("\(hash).png")
    }

    private func downscaled(image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let ratio = maxDimension / longest
        let target = CGSize(width: size.width * ratio, height: size.height * ratio)
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
