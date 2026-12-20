import CoreGraphics
import Foundation

/// Maps rendered artwork dimensions onto the Lune server's fixed width buckets (`?w=`).
///
/// The server's `NormalizeArtworkWidth` supports `160`, `360`, `720`, and `1280` today, with
/// `1920` and `2560` added for HiDPI heroes. Older servers without `?w=` support ignore unknown
/// query parameters cleanly, and servers without `1920`/`2560` fall back to serving the stored
/// file untouched.
public enum ArtworkSizing: Sendable {
    /// Server-supported width buckets in ascending order.
    public static let buckets: [Int] = [160, 360, 720, 1280, 1920, 2560]

    /// Maximum width bucket ever requested from the server.
    public static let maxBucketWidth: Int = 2560

    /// Returns the smallest server width bucket >= `pixelWidth`, capped at `maxBucketWidth`.
    /// Returns `nil` when `pixelWidth` is non-positive or not finite.
    public static func bucketWidth(forPixelWidth pixelWidth: CGFloat) -> Int? {
        guard pixelWidth.isFinite, pixelWidth > 0 else { return nil }
        let needed = Int(pixelWidth.rounded(.up))
        for bucket in buckets where bucket >= needed {
            return bucket
        }
        return maxBucketWidth
    }

    /// Returns the smallest server width bucket >= `pointWidth * max(displayScale, 1)`,
    /// capped at `maxBucketWidth`.
    public static func bucketWidth(forPointWidth pointWidth: CGFloat, displayScale: CGFloat) -> Int? {
        guard pointWidth.isFinite, pointWidth > 0, displayScale.isFinite else { return nil }
        return bucketWidth(forPixelWidth: pointWidth * max(displayScale, 1))
    }

    /// Whether `path` is a Lune server artwork endpoint that supports `?w=` resizing.
    ///
    /// Only item, series, and collection poster/backdrop routes call `ResolveArtworkSized` on the
    /// server. Chapter stills (`/api/v1/items/{id}/artwork/chapters/{index}`), cast/crew photos
    /// (`/api/v1/artwork/people/{file}`), user avatars (`/api/v1/users/{id}/avatar`), and trickplay
    /// sprite sheets do not accept `?w=`.
    public static func isResizableServerArtworkPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 6,
              parts[0] == "api",
              parts[1] == "v1"
        else {
            return false
        }
        let kind = parts[5]
        guard kind == "poster" || kind == "backdrop" else {
            return false
        }
        switch (parts[2], parts[3], parts[4]) {
        case ("items", let id, "artwork") where !id.isEmpty:
            return true
        case ("collections", let id, "artwork") where !id.isEmpty:
            return true
        case ("series", "artwork", let id) where !id.isEmpty:
            return true
        default:
            return false
        }
    }

    /// Appends `?w=<bucket>` (or `&w=<bucket>`) to a server-relative resizable artwork path.
    ///
    /// External URLs, unsupported endpoints (chapters, people, avatars, trickplay), invalid
    /// widths, and paths that already include a `w` query parameter are returned unchanged.
    public static func sizedPath(_ pathOrURL: String, pixelWidth: CGFloat) -> String {
        guard let width = bucketWidth(forPixelWidth: pixelWidth) else { return pathOrURL }
        return sizedPath(pathOrURL, bucketWidth: width)
    }

    /// Appends `?w=<bucket>` (or `&w=<bucket>`) to a server-relative resizable artwork path
    /// for a view rendered at `pointWidth` points and `displayScale`.
    public static func sizedPath(_ pathOrURL: String, pointWidth: CGFloat, displayScale: CGFloat) -> String {
        guard let width = bucketWidth(forPointWidth: pointWidth, displayScale: displayScale) else {
            return pathOrURL
        }
        return sizedPath(pathOrURL, bucketWidth: width)
    }

    /// Appends `?w=<bucket>` (or `&w=<bucket>`) to a resolved same-origin Lune artwork URL.
    /// Callers must check same-origin first so external CDN URLs are never rewritten.
    public static func sizedURL(_ url: URL, pixelWidth: CGFloat) -> URL {
        guard let width = bucketWidth(forPixelWidth: pixelWidth) else { return url }
        guard isResizableServerArtworkPath(url.path),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return url
        }
        var items = components.queryItems ?? []
        if items.contains(where: { $0.name == "w" }) {
            return url
        }
        items.append(URLQueryItem(name: "w", value: String(width)))
        components.queryItems = items
        return components.url ?? url
    }

    private static func sizedPath(_ pathOrURL: String, bucketWidth width: Int) -> String {
        guard var components = URLComponents(string: pathOrURL),
              components.scheme == nil,
              components.host == nil,
              isResizableServerArtworkPath(components.path)
        else {
            return pathOrURL
        }
        var items = components.queryItems ?? []
        if items.contains(where: { $0.name == "w" }) {
            return pathOrURL
        }
        items.append(URLQueryItem(name: "w", value: String(width)))
        components.queryItems = items
        return components.string ?? pathOrURL
    }
}
