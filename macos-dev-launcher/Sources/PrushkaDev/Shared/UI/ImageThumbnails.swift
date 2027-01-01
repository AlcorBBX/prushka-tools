import Foundation
import ImageIO

/// Downsampled images from local files, decoded off the main thread and cached.
/// Decoding full-size covers inside a view body blocks scrolling and typing.
enum ImageThumbnails {
    private final class Box {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    // NSCache is thread-safe; it is only missing the Sendable annotation.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 96 * 1_024 * 1_024
        return cache
    }()

    /// Cached thumbnail only; never touches the disk, so it is safe in a view body.
    static func cached(path: String, version: Double, pixels: Int) -> CGImage? {
        cache.object(forKey: key(path, version, pixels))?.image
    }

    /// `version` identifies the file contents, usually the modification time.
    static func load(path: String, version: Double, pixels: Int) async -> CGImage? {
        if let hit = cached(path: path, version: version, pixels: pixels) { return hit }
        return await Task.detached(priority: .userInitiated) {
            decode(path: path, version: version, pixels: pixels)
        }.value
    }

    /// Same, with the modification time read from the file.
    static func load(url: URL, pixels: Int) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            let version = modified?.timeIntervalSince1970 ?? 0
            return cached(path: url.path, version: version, pixels: pixels)
                ?? decode(path: url.path, version: version, pixels: pixels)
        }.value
    }

    private static func decode(path: String, version: Double, pixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        cache.setObject(Box(image), forKey: key(path, version, pixels), cost: image.bytesPerRow * image.height)
        return image
    }

    private static func key(_ path: String, _ version: Double, _ pixels: Int) -> NSString {
        "\(path)@\(version)#\(pixels)" as NSString
    }
}
