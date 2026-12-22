import Foundation

/// The saved quality limit (`max_bitrate`).
public enum QualityLimit {
    /// Whether the server must convert to stay under `limit`. An original known to be under it plays
    /// as it is when the device can play it; an unknown bitrate is converted, to be safe.
    public static func needsConversion(limit: Int64?, sourceBitrate: Int64?) -> Bool {
        guard let limit else { return false }
        guard let sourceBitrate, sourceBitrate > 0 else { return true }
        return sourceBitrate > limit
    }
}
