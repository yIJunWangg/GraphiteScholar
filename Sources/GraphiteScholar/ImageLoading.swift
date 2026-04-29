import AppKit
import ImageIO
import SwiftUI

@MainActor
enum ImageBitmapLoader {
    static func thumbnail(url: URL, maxPixelSize: CGFloat) -> NSImage? {
        let cacheKey = "\(url.path)-\(Int(maxPixelSize))" as NSString
        if let cached = ThumbnailCache.shared.object(forKey: cacheKey) {
            return cached
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSImage(contentsOf: url)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        let image = NSImage(cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
        ThumbnailCache.shared.setObject(image, forKey: cacheKey)
        return image
    }
}

@MainActor
private enum ThumbnailCache {
    static let shared: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 96
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
}

struct ThumbnailImage: View {
    var url: URL
    var maxPixelSize: CGFloat = 520
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Rectangle()
                    .fill(.gray.opacity(0.12))
                    .overlay(Image(systemName: "photo"))
            }
        }
        .task(id: url) {
            image = ImageBitmapLoader.thumbnail(url: url, maxPixelSize: maxPixelSize)
        }
    }
}
