import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Synchronization

#if canImport(UIKit)
import UIKit
#endif

/// Two-tier (RAM `NSCache` of decoded bitmaps + disk `Caches/LuneArtwork` of encoded bytes)
/// authenticated artwork loader.
/// - Attaches `Authorization: Bearer <token>` (and `X-Lune-Airlock-Token`, when this
///   device is paired with the server's Airlock) ONLY for same-origin Lune server URLs.
/// - Never sends auth headers to external CDN URLs (e.g., TMDB artwork in Media Requests).
/// - Retries transient `503`/`504` responses (person headshot cache fills) with exponential backoff.
/// - Decodes off the main thread via ImageIO, downsampled to the pixel size the view draws at,
///   so the render loop never inflates full-resolution JPEGs lazily on the main thread.
/// - Disk reads/writes, network fetches and decodes run off the actor (it only guards the
///   in-flight maps), so concurrent shelf/grid loads proceed in parallel.
public actor ArtworkLoader {
    private final class CachedImageBox: NSObject, @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let client: LuneClient
    private let session: URLSession
    /// `NSCache` is internally thread-safe; read synchronously from any thread for instant hits.
    private nonisolated(unsafe) let memoryCache: NSCache<NSString, CachedImageBox>
    private let diskDirectory: URL
    private let maxDiskBytes: Int
    private let diskWritesSincePrune = Mutex(0)
    private var inFlightData: [URL: Task<Data, Error>] = [:]
    private var inFlightImages: [String: Task<CGImage, Error>] = [:]

    /// Disk prune runs at most once per this many cache writes (enumerating the directory is O(n)).
    private static let pruneEveryNWrites = 48

    public init(
        client: LuneClient,
        memoryCostLimitBytes: Int = 160 * 1024 * 1024,
        maxDiskBytes: Int = 256 * 1024 * 1024,
        diskDirectory: URL? = nil,
        sessionConfiguration: URLSessionConfiguration = .default
    ) {
        self.client = client
        self.maxDiskBytes = maxDiskBytes
        self.memoryCache = NSCache<NSString, CachedImageBox>()
        self.memoryCache.totalCostLimit = memoryCostLimitBytes

        let config = sessionConfiguration
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        // Artwork has its own disk cache; skip URLCache's second copy of every JPEG.
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(
            configuration: config,
            delegate: OriginScopedRedirectDelegate(),
            delegateQueue: nil
        )

        if let diskDirectory {
            self.diskDirectory = diskDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.diskDirectory = caches.appendingPathComponent("LuneArtwork", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.diskDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Decoded, Display-Sized Images

    /// Memory-cache key for a path drawn at `pixelSize`. Decode dimensions are bucketed to 64 px
    /// while the server width bucket (`#w<bucket>`) is always included so a smaller card or
    /// ambient download is never reused for a larger card or hero.
    public nonisolated static func cacheKey(for pathOrURL: String, pixelSize: CGSize, fill: Bool) -> String {
        let w = Int((pixelSize.width / 64).rounded(.up)) * 64
        let h = Int((pixelSize.height / 64).rounded(.up)) * 64
        let bucketTag = ArtworkSizing.bucketWidth(forPixelWidth: pixelSize.width).map { "#w\($0)" } ?? ""
        return "\(pathOrURL)\(bucketTag)#\(w)x\(h)\(fill ? "f" : "t")"
    }

    /// Synchronous RAM-cache lookup, so revisited screens render artwork on their first frame.
    public nonisolated func cachedImage(for pathOrURL: String, pixelSize: CGSize, fill: Bool) -> CGImage? {
        let key = Self.cacheKey(for: pathOrURL, pixelSize: pixelSize, fill: fill)
        return memoryCache.object(forKey: key as NSString)?.image
    }

    /// Loads and decodes artwork downsampled to cover (`fill`) or fit `pixelSize` device pixels.
    /// Never upscales beyond the source. Concurrent requests for the same key share one decode.
    public func loadImage(for pathOrURL: String, pixelSize: CGSize, fill: Bool) async throws -> CGImage {
        let key = Self.cacheKey(for: pathOrURL, pixelSize: pixelSize, fill: fill)
        if let cached = memoryCache.object(forKey: key as NSString) {
            return cached.image
        }
        if let existing = inFlightImages[key] {
            return try await existing.value
        }
        guard let resolvedURL = await client.resolveURL(pathOrURL) else {
            throw LuneAPIError.invalidServerURL(pathOrURL)
        }
        let url: URL
        if await client.isSameOrigin(resolvedURL) {
            url = ArtworkSizing.sizedURL(resolvedURL, pixelWidth: pixelSize.width)
        } else {
            url = resolvedURL
        }

        // Detached: a card scrolling away cancels its view task, but the decode still lands
        // in the RAM cache for when it scrolls back.
        let task = Task.detached(priority: .userInitiated) { [self] () throws -> CGImage in
            let data = try await self.loadData(for: url)
            guard let image = Self.downsample(data: data, targetPixelSize: pixelSize, fill: fill) else {
                throw LuneAPIError.invalidResponse
            }
            self.memoryCache.setObject(CachedImageBox(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
            return image
        }
        inFlightImages[key] = task
        defer { inFlightImages[key] = nil }
        return try await task.value
    }

    /// Loads and downsamples an image so its longest side is at most `maxPixelDimension`.
    public func loadCGImage(for pathOrURL: String, maxPixelDimension: Int = 600) async throws -> CGImage {
        let side = CGFloat(maxPixelDimension)
        return try await loadImage(for: pathOrURL, pixelSize: CGSize(width: side, height: side), fill: false)
    }

    #if canImport(UIKit)
    public func loadUIImage(for pathOrURL: String, maxPixelDimension: Int = 600) async throws -> UIImage {
        let cgImage = try await loadCGImage(for: pathOrURL, maxPixelDimension: maxPixelDimension)
        return UIImage(cgImage: cgImage)
    }
    #endif

    // MARK: - Encoded Bytes

    /// Loads raw image bytes for a relative server path or external URL.
    public func loadData(for pathOrURL: String) async throws -> Data {
        guard let url = await client.resolveURL(pathOrURL) else {
            throw LuneAPIError.invalidServerURL(pathOrURL)
        }
        return try await loadData(for: url)
    }

    /// Loads image bytes sized for `pixelWidth` when `pathOrURL` resolves to a same-origin
    /// resizable Lune artwork endpoint; falls back to the unmodified URL otherwise.
    public func loadData(for pathOrURL: String, pixelWidth: CGFloat) async throws -> Data {
        guard let resolvedURL = await client.resolveURL(pathOrURL) else {
            throw LuneAPIError.invalidServerURL(pathOrURL)
        }
        let url: URL
        if await client.isSameOrigin(resolvedURL) {
            url = ArtworkSizing.sizedURL(resolvedURL, pixelWidth: pixelWidth)
        } else {
            url = resolvedURL
        }
        return try await loadData(for: url)
    }

    /// Loads raw image bytes for a resolved URL with disk caching and in-flight deduplication.
    public func loadData(for url: URL) async throws -> Data {
        if let existing = inFlightData[url] {
            return try await existing.value
        }
        let task = Task.detached(priority: .userInitiated) { [self] () throws -> Data in
            if let diskData = self.readDiskCache(for: url) {
                return diskData
            }
            let data = try await self.fetchImageBytes(url: url)
            self.writeDiskCache(data, for: url)
            return data
        }
        inFlightData[url] = task
        defer { inFlightData[url] = nil }
        return try await task.value
    }

    public nonisolated func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    public nonisolated func clearDiskCache() {
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Network Fetch with Origin-Scoped Auth & 503/504 Retry

    private nonisolated func fetchImageBytes(url: URL) async throws -> Data {
        let sameOrigin = await client.isSameOrigin(url)
        let isPersonPhoto = sameOrigin && url.path.contains("/api/v1/artwork/people/")
        let maxRetries = isPersonPhoto ? 2 : 0
        var didRetryUnauthorized = false
        let airlockToken = sameOrigin ? await client.airlockToken(for: url) : nil

        var attempt = 0
        while true {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("image/webp, image/jpeg, image/png, */*;q=0.8", forHTTPHeaderField: "Accept")
            if sameOrigin, let token = try? await client.validAccessToken(forceRefresh: didRetryUnauthorized) {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            if let airlockToken {
                request.setValue(airlockToken, forHTTPHeaderField: AirlockHeader.token)
            }

            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await session.data(for: request)
            } catch where error.isCancellation {
                throw CancellationError()
            } catch {
                throw LuneAPIError.networkError(error.plainMessage ?? PlainMessages.cannotReachServer)
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                throw LuneAPIError.invalidResponse
            }

            if (200..<300).contains(httpResponse.statusCode) {
                return data
            }

            if LuneAPIError.isAirlockDeviceRevoked(httpResponse, data: data) {
                // The device was removed from the server's Airlock: re-pair, don't retry.
                await client.noteAirlockDeviceRevoked(token: airlockToken)
                throw LuneAPIError.airlockDeviceRevoked
            }

            if sameOrigin, httpResponse.statusCode == 401, !didRetryUnauthorized {
                didRetryUnauthorized = true
                continue
            }

            if (httpResponse.statusCode == 503 || httpResponse.statusCode == 504), attempt < maxRetries {
                attempt += 1
                let delaySec = pow(2.0, Double(attempt - 1)) * 0.5
                try await Task.sleep(for: .seconds(delaySec))
                continue
            }

            throw LuneAPIError.from(response: httpResponse, data: data)
        }
    }

    // MARK: - ImageIO Downsampling

    /// Decodes `data` scaled so the image covers (`fill`) or fits `targetPixelSize`, reading the
    /// source dimensions from the header first. Never upscales. Decodes eagerly
    /// (`ShouldCacheImmediately`) so the bitmap is ready before it reaches the render loop.
    public nonisolated static func downsample(data: Data, targetPixelSize: CGSize, fill: Bool) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        var maxPixel = max(targetPixelSize.width, targetPixelSize.height)
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let sw = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let sh = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           sw > 0, sh > 0, targetPixelSize.width > 0, targetPixelSize.height > 0 {
            let sx = targetPixelSize.width / sw
            let sy = targetPixelSize.height / sh
            let scale = min(1, fill ? max(sx, sy) : min(sx, sy))
            maxPixel = (max(sw, sh) * scale).rounded(.up)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(32, Int(maxPixel))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - SHA-256 Disk Cache

    private nonisolated func diskFileURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(hex)
    }

    private nonisolated func readDiskCache(for url: URL) -> Data? {
        let fileURL = diskFileURL(for: url)
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            return nil
        }
        // Touch modification date for LRU eviction ordering.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
        return data
    }

    private nonisolated func writeDiskCache(_ data: Data, for url: URL) {
        let fileURL = diskFileURL(for: url)
        try? data.write(to: fileURL, options: .atomic)
        let shouldPrune = diskWritesSincePrune.withLock { count -> Bool in
            count += 1
            guard count >= Self.pruneEveryNWrites else { return false }
            count = 0
            return true
        }
        if shouldPrune {
            pruneDiskCacheIfNeeded()
        }
    }

    private nonisolated func pruneDiskCacheIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int, modified: Date)] = []
        var totalSize = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let size = values.fileSize else { continue }
            totalSize += size
            entries.append((file, size, values.contentModificationDate ?? .distantPast))
        }

        guard totalSize > maxDiskBytes else { return }
        entries.sort { $0.modified < $1.modified }
        let targetBytes = Int(Double(maxDiskBytes) * 0.8)
        for entry in entries where totalSize > targetBytes {
            try? fm.removeItem(at: entry.url)
            totalSize -= entry.size
        }
    }
}
