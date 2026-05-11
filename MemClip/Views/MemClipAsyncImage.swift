import SwiftUI
#if canImport(UIKit)
import ImageIO
import UIKit
#endif

struct MemoryAsyncImage: View {
    let url: URL?
    let maxPixelSize: CGFloat
    var placeholderFont: Font = .largeTitle

    @State private var localImage: PlatformImage?
    @State private var localLoadFailed = false
    @State private var loadedLocalCacheKey: String?

    var body: some View {
        Group {
            if let url {
                if url.isFileURL {
                    localImageContent(url: url)
                } else {
                    remoteImageContent(url: url)
                }
            } else {
                placeholder
            }
        }
    }

    @ViewBuilder
    private func localImageContent(url: URL) -> some View {
        #if canImport(UIKit)
        let cacheKey = localCacheKey(for: url)
        if loadedLocalCacheKey == cacheKey, let localImage {
            Image(uiImage: localImage)
                .resizable()
                .scaledToFit()
        } else if loadedLocalCacheKey == cacheKey, localLoadFailed {
            placeholder
        } else {
            ProgressView()
                .tint(.white)
                .task(id: cacheKey) {
                    await loadLocalImage(from: url, cacheKey: cacheKey)
                }
        }
        #else
        remoteImageContent(url: url)
        #endif
    }

    @ViewBuilder
    private func remoteImageContent(url: URL) -> some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
            case .failure:
                placeholder
            case .empty:
                ProgressView()
                    .tint(.white)
            @unknown default:
                placeholder
            }
        }
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.white.opacity(0.08))
            .overlay {
                Image(systemName: "photo")
                    .font(placeholderFont)
                    .foregroundStyle(Color.white.opacity(0.42))
            }
    }

    private func localCacheKey(for url: URL) -> String {
        "\(url.path)#\(Int(maxPixelSize))"
    }

    #if canImport(UIKit)
    private func loadLocalImage(from url: URL, cacheKey: String) async {
        localImage = nil
        localLoadFailed = false
        loadedLocalCacheKey = nil

        let image = await MemoryImageLoader.shared.image(
            at: url,
            maxPixelSize: maxPixelSize
        )

        guard !Task.isCancelled else { return }
        loadedLocalCacheKey = cacheKey
        if let image {
            localImage = image
        } else {
            localLoadFailed = true
        }
    }
    #endif
}

#if canImport(UIKit)
private typealias PlatformImage = UIImage

private final class MemoryImageLoader {
    static let shared = MemoryImageLoader()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 80
        cache.totalCostLimit = 80 * 1_024 * 1_024
    }

    func image(at url: URL, maxPixelSize: CGFloat) async -> UIImage? {
        let key = cacheKey(for: url, maxPixelSize: maxPixelSize)
        if let cachedImage = cache.object(forKey: key) {
            return cachedImage
        }

        return await Task.detached(priority: .userInitiated) { [cache] in
            guard let image = Self.downsampledImage(at: url, maxPixelSize: maxPixelSize) else {
                return nil
            }

            let cost = Self.estimatedCost(for: image)
            cache.setObject(image, forKey: key, cost: cost)
            return image
        }.value
    }

    private func cacheKey(for url: URL, maxPixelSize: CGFloat) -> NSString {
        "\(url.path)#\(Int(maxPixelSize))" as NSString
    }

    nonisolated private static func downsampledImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else {
            return nil
        }

        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixelSize))
        ] as CFDictionary

        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else {
            return nil
        }

        return UIImage(cgImage: image)
    }

    nonisolated private static func estimatedCost(for image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }
}
#else
private typealias PlatformImage = Never
#endif
