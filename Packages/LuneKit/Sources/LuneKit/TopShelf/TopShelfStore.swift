import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if os(tvOS)
import TVServices
#endif

public enum TopShelfConstants {
    public static let appGroupIdentifier = "group.dev.luneserver.lune.tv"
    public static let urlScheme = "lune"
    public static let maxItemsPerSection = 12
    public static let stylePreferenceKey = "lune_tv_top_shelf_style"
}

/// Display style for the Apple TV Home Screen Top Shelf.
public enum TopShelfStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Horizontal row of 16:9 cards with native playback progress bars and one-click resume.
    case shelf
    /// Full-bleed hero backdrop with Play / More Info actions, synopsis, and 4K/HDR badges.
    case carousel

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .shelf: return "Continue Watching Shelf"
        case .carousel: return "Full-Bleed Carousel"
        }
    }

    public static var current: TopShelfStyle {
        get {
            TopShelfStore(notifySystemOnChange: false).loadStyle()
        }
        set {
            TopShelfStore(notifySystemOnChange: true).saveStyle(newValue)
        }
    }
}

/// Deep-link actions opened by the tvOS Top Shelf extension (`lune://...`).
public enum TopShelfDeepLink: Hashable, Sendable {
    case item(id: String)
    case play(id: String)

    public var url: URL {
        var components = URLComponents()
        components.scheme = TopShelfConstants.urlScheme
        switch self {
        case let .item(id):
            components.host = "item"
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        case let .play(id):
            components.host = "play"
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        }
        return components.url!
    }

    public init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == TopShelfConstants.urlScheme,
              let host = components.host?.lowercased(),
              let rawID = components.queryItems?.first(where: { $0.name == "id" })?.value
        else {
            return nil
        }
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        switch host {
        case "item":
            self = .item(id: trimmed)
        case "play":
            self = .play(id: trimmed)
        default:
            return nil
        }
    }
}

public struct TopShelfEntry: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let itemID: String
    /// Concise card title for sectioned shelves (e.g. `"Andor · S01E02"` or `"Blade Runner"`).
    public let title: String
    /// Primary display title for full-bleed carousel (e.g. series name or movie title).
    public let carouselTitle: String?
    /// Context line above the carousel title, reason first in sentence case (e.g. `"Continue watching · 42m left"`).
    public let contextTitle: String?
    /// Synopsis shown in full-bleed carousel details.
    public let summary: String?
    /// Primary genre for carousel metadata.
    public let genre: String?
    /// Runtime in seconds for carousel metadata.
    public let durationSeconds: Double?
    /// Release year for carousel metadata.
    public let year: Int?
    public let videoWidth: Int?
    public let videoHeight: Int?
    public let videoHDR: String?
    public let playbackProgress: Double
    public let imageFilename: String?
    /// Optional pre-composited 16:9 card image (with scrim, title & badge) for the sectioned shelf.
    public let cardImageFilename: String?
    /// Secondary subtitle line for sectioned shelf cards (e.g. `"S02E04 · Signal Drift"`).
    public let cardSubtitle: String?
    /// Top-right pill text for sectioned shelf cards (e.g. `"31m left"` or `"NEXT UP"`).
    public let cardBadge: String?

    public init(
        id: String,
        itemID: String,
        title: String,
        carouselTitle: String? = nil,
        contextTitle: String? = nil,
        summary: String? = nil,
        genre: String? = nil,
        durationSeconds: Double? = nil,
        year: Int? = nil,
        videoWidth: Int? = nil,
        videoHeight: Int? = nil,
        videoHDR: String? = nil,
        playbackProgress: Double,
        imageFilename: String?,
        cardImageFilename: String? = nil,
        cardSubtitle: String? = nil,
        cardBadge: String? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.carouselTitle = carouselTitle
        self.contextTitle = contextTitle
        self.summary = summary
        self.genre = genre
        self.durationSeconds = durationSeconds
        self.year = year
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.videoHDR = videoHDR
        self.playbackProgress = min(max(playbackProgress, 0), 1)
        self.imageFilename = imageFilename
        self.cardImageFilename = cardImageFilename
        self.cardSubtitle = cardSubtitle
        self.cardBadge = cardBadge
    }
}

public struct TopShelfSection: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let items: [TopShelfEntry]

    public init(id: String, title: String, items: [TopShelfEntry]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

public struct TopShelfSnapshot: Codable, Hashable, Sendable {
    public let updatedAt: Date
    public let sections: [TopShelfSection]

    public var isEmpty: Bool {
        sections.allSatisfy(\.items.isEmpty)
    }

    public init(updatedAt: Date = Date(), sections: [TopShelfSection]) {
        self.updatedAt = updatedAt
        self.sections = sections
    }
}

/// Shared App Group storage for the tvOS Top Shelf extension.
///
/// The main `LuneTV` app writes a Continue Watching / Next Up snapshot plus pre-fetched
/// 16:9 JPEG images into `Library/Caches/TopShelf` inside the shared App Group container.
/// The `LuneTopShelf` extension reads those local files directly without touching Keychain
/// or competing with the main app's rotating refresh tokens.
public struct TopShelfStore: Sendable {
    public let baseDirectory: URL?
    private let notifySystemOnChange: Bool

    public init(
        appGroupIdentifier: String = TopShelfConstants.appGroupIdentifier,
        notifySystemOnChange: Bool = true
    ) {
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            self.baseDirectory = container
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Caches", isDirectory: true)
                .appendingPathComponent("TopShelf", isDirectory: true)
        } else {
            self.baseDirectory = nil
        }
        self.notifySystemOnChange = notifySystemOnChange
    }

    /// Initializer for unit tests using a custom temporary directory.
    public init(directory: URL, notifySystemOnChange: Bool = false) {
        self.baseDirectory = directory
        self.notifySystemOnChange = notifySystemOnChange
    }

    private var snapshotFileURL: URL? {
        baseDirectory?.appendingPathComponent("snapshot.json")
    }

    private var styleFileURL: URL? {
        baseDirectory?.appendingPathComponent("style.txt")
    }

    private var imagesDirectoryURL: URL? {
        baseDirectory?.appendingPathComponent("Images", isDirectory: true)
    }

    public func loadStyle() -> TopShelfStyle {
        guard let url = styleFileURL,
              let raw = try? String(contentsOf: url, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              let style = TopShelfStyle(rawValue: raw)
        else {
            return .shelf
        }
        return style
    }

    public func saveStyle(_ style: TopShelfStyle) {
        guard let baseDirectory, let url = styleFileURL else { return }
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? Data(style.rawValue.utf8).write(to: url, options: .atomic)
        if notifySystemOnChange {
            Self.notifySystem()
        }
    }

    public func loadSnapshot() -> TopShelfSnapshot? {
        guard let url = snapshotFileURL,
              let data = try? Data(contentsOf: url)
        else {
            return nil
        }
        return try? LuneDateCoding.makeDecoder().decode(TopShelfSnapshot.self, from: data)
    }

    public func hasCachedImage(filename: String) -> Bool {
        imageURL(for: filename) != nil
    }

    /// Returns the local `file://` URL for a cached Top Shelf image if it exists on disk.
    public func imageURL(for filename: String) -> URL? {
        guard let imagesDir = imagesDirectoryURL else { return nil }
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        guard !safeName.isEmpty, safeName != ".", safeName != ".." else { return nil }
        let fileURL = imagesDir.appendingPathComponent(safeName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return fileURL
    }

    /// Saves a snapshot and any newly fetched images, pruning images no longer referenced.
    public func save(snapshot: TopShelfSnapshot, newImages: [String: Data] = [:]) throws {
        guard let baseDirectory, let snapshotFileURL, let imagesDirectoryURL else { return }

        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)

        for (filename, data) in newImages {
            let safeName = URL(fileURLWithPath: filename).lastPathComponent
            guard !safeName.isEmpty else { continue }
            let target = imagesDirectoryURL.appendingPathComponent(safeName)
            try data.write(to: target, options: .atomic)
        }

        let referencedFilenames = Set(
            snapshot.sections.flatMap(\.items).flatMap { entry in
                [entry.imageFilename, entry.cardImageFilename].compactMap { $0 }
            }
        )
        if let existing = try? fm.contentsOfDirectory(
            at: imagesDirectoryURL,
            includingPropertiesForKeys: nil
        ) {
            for fileURL in existing where !referencedFilenames.contains(fileURL.lastPathComponent) {
                try? fm.removeItem(at: fileURL)
            }
        }

        let encoded = try LuneDateCoding.makeEncoder().encode(snapshot)
        try encoded.write(to: snapshotFileURL, options: .atomic)

        if notifySystemOnChange {
            Self.notifySystem()
        }
    }

    /// Removes the stored snapshot and all cached Top Shelf images (e.g. on sign-out or profile switch).
    public func clear() {
        guard let baseDirectory else { return }
        let fm = FileManager.default
        if let snapshotFileURL {
            try? fm.removeItem(at: snapshotFileURL)
        }
        if let imagesDirectoryURL {
            try? fm.removeItem(at: imagesDirectoryURL)
        }
        _ = baseDirectory
        if notifySystemOnChange {
            Self.notifySystem()
        }
    }

    public static func notifySystem() {
        #if os(tvOS)
        TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
    }

    /// Deterministic filename for a server artwork path so unchanged artwork is reused across syncs.
    public static func imageFilename(for artworkPath: String) -> String {
        let digest = SHA256.hash(data: Data(artworkPath.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "\(hex).jpg"
    }

    /// Deterministic filename for a composited 16:9 shelf card keyed on artwork + overlay text so
    /// remaining-time changes re-render cleanly while unchanged cards hit the cache.
    public static func cardImageFilename(
        artworkPath: String,
        title: String,
        subtitle: String?,
        badge: String?
    ) -> String {
        let key = "\(artworkPath)|\(title)|\(subtitle ?? "")|\(badge ?? "")"
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "\(hex)_card.jpg"
    }

    /// Formats a concise card title for the sectioned tvOS Top Shelf.
    public static func buildTitle(for item: MediaItemSummaryDTO) -> String {
        if item.kind == "episode" {
            let series = item.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let code = episodeCode(
                season: item.seasonNumber,
                episode: item.episodeNumber,
                absolute: item.absoluteEpisodeNumber
            )
            if !series.isEmpty, let code {
                return "\(series) · \(code)"
            }
            if !series.isEmpty {
                return series
            }
            if let code {
                return "\(code) · \(item.title)"
            }
        }
        return item.title
    }

    /// Formats the context line above the title in the full-bleed carousel: the reason first, in
    /// sentence case like Home's hero (`"Next up · S01E02 · The Arrival"`, `"Continue watching · 42m left"`).
    public static func buildContextTitle(for upNext: HomeUpNextItem) -> String {
        let item = upNext.item
        var parts: [String] = [upNext.isNextUp ? "Next up" : "Continue watching"]

        if item.kind == "episode" {
            if let code = episodeCode(
                season: item.seasonNumber,
                episode: item.episodeNumber,
                absolute: item.absoluteEpisodeNumber
            ) {
                parts.append(code)
            }
            let epTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !epTitle.isEmpty, epTitle.uppercased() != parts.last?.uppercased() {
                parts.append(epTitle)
            }
        }

        if !upNext.isNextUp, let remaining = formatRemaining(progress: upNext.progress, itemDurationMS: item.durationMS) {
            parts.append(remaining)
        }

        return parts.joined(separator: " · ")
    }

    /// Builds Top Shelf sections matching `HomeView`'s Continue Watching / Next Up layout,
    /// along with a map of `imageFilename -> artworkPath` for images that need to be cached.
    public static func buildSnapshotPayload(
        continueItems: [ContinueWatchingItemDTO],
        nextUpItems: [NextUpItemDTO],
        combineNextUp: Bool,
        maxItemsPerSection: Int = TopShelfConstants.maxItemsPerSection,
        updatedAt: Date = Date()
    ) -> (snapshot: TopShelfSnapshot, artworkPathsByFilename: [String: String]) {
        var sections: [TopShelfSection] = []
        var artworkPaths: [String: String] = [:]

        func mapEntry(_ upNext: HomeUpNextItem, prefix: String) -> TopShelfEntry {
            let item = upNext.item
            let artworkPath = item.backdropURL ?? item.posterURL
            let filename: String?
            if let artworkPath, !artworkPath.isEmpty {
                let name = imageFilename(for: artworkPath)
                artworkPaths[name] = artworkPath
                filename = name
            } else {
                filename = nil
            }
            let progress = upNext.isNextUp ? 0.0 : (upNext.progress?.fractionCompleted ?? 0.0)
            let series = item.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let carouselTitle = (item.kind == "episode" && !(series ?? "").isEmpty) ? series! : item.title
            let trimmedOverview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines)

            let cardSubtitle: String?
            if item.kind == "episode" {
                let code = episodeCode(
                    season: item.seasonNumber,
                    episode: item.episodeNumber,
                    absolute: item.absoluteEpisodeNumber
                )
                let epTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if let code, !epTitle.isEmpty, epTitle.uppercased() != code.uppercased() {
                    cardSubtitle = "\(code) · \(epTitle)"
                } else {
                    cardSubtitle = code ?? (epTitle.isEmpty ? nil : epTitle)
                }
            } else if let year = item.year, year > 0 {
                cardSubtitle = String(year)
            } else {
                cardSubtitle = nil
            }

            let cardBadge: String? = upNext.isNextUp
                ? "NEXT UP"
                : formatRemaining(progress: upNext.progress, itemDurationMS: item.durationMS)

            let cardFilename: String?
            if let artworkPath, !artworkPath.isEmpty {
                cardFilename = cardImageFilename(
                    artworkPath: artworkPath,
                    title: carouselTitle,
                    subtitle: cardSubtitle,
                    badge: cardBadge
                )
            } else {
                cardFilename = nil
            }

            return TopShelfEntry(
                id: "\(prefix):\(item.id)",
                itemID: item.id,
                title: buildTitle(for: item),
                carouselTitle: carouselTitle,
                contextTitle: buildContextTitle(for: upNext),
                summary: (trimmedOverview?.isEmpty == false) ? trimmedOverview : nil,
                genre: item.genres?.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                durationSeconds: item.durationMS > 0 ? Double(item.durationMS) / 1000.0 : nil,
                year: (item.year ?? 0) > 0 ? item.year : nil,
                videoWidth: item.videoWidth,
                videoHeight: item.videoHeight,
                videoHDR: item.videoHDR,
                playbackProgress: progress,
                imageFilename: filename,
                cardImageFilename: cardFilename,
                cardSubtitle: cardSubtitle,
                cardBadge: cardBadge
            )
        }

        if combineNextUp {
            let combined = Array(
                LuneClient.combineContinueWatching(continueItems, nextUp: nextUpItems)
                    .prefix(maxItemsPerSection)
            )
            if !combined.isEmpty {
                let entries = combined.map {
                    mapEntry($0, prefix: $0.isNextUp ? "next" : "resume")
                }
                sections.append(TopShelfSection(
                    id: "continue_watching",
                    title: "Continue Watching",
                    items: entries
                ))
            }
        } else {
            let resume = continueItems.prefix(maxItemsPerSection).map { entry in
                HomeUpNextItem(
                    item: entry.item,
                    progress: entry.progress,
                    lastPlayedAt: entry.progress.lastPlayedAt ?? entry.item.createdAt,
                    isNextUp: false
                )
            }
            if !resume.isEmpty {
                sections.append(TopShelfSection(
                    id: "continue_watching",
                    title: "Continue Watching",
                    items: resume.map { mapEntry($0, prefix: "resume") }
                ))
            }

            let nextUp = nextUpItems.prefix(maxItemsPerSection).map { entry in
                HomeUpNextItem(
                    item: entry.item,
                    progress: nil,
                    lastPlayedAt: entry.lastPlayedAt,
                    isNextUp: true
                )
            }
            if !nextUp.isEmpty {
                sections.append(TopShelfSection(
                    id: "next_up",
                    title: "Next Up",
                    items: nextUp.map { mapEntry($0, prefix: "next") }
                ))
            }
        }

        return (TopShelfSnapshot(updatedAt: updatedAt, sections: sections), artworkPaths)
    }

    private static func episodeCode(season: Int?, episode: Int?, absolute: Int?) -> String? {
        if let season, let episode {
            return String(format: "S%02dE%02d", season, episode)
        }
        if let episode {
            return String(format: "E%02d", episode)
        }
        if let absolute {
            return String(format: "EP %02d", absolute)
        }
        return nil
    }

    private static func formatRemaining(progress: ProgressDTO?, itemDurationMS: Int64) -> String? {
        guard let progress, progress.positionMS > 0, !progress.completed else { return nil }
        let total = progress.durationMS > 0 ? progress.durationMS : itemDurationMS
        guard total > progress.positionMS else { return nil }
        let remainingMS = total - progress.positionMS
        let totalMinutes = Int(remainingMS / 60_000)
        if totalMinutes < 1 {
            let seconds = max(1, Int(remainingMS / 1_000))
            return "\(seconds)s left"
        }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m left" : "\(hours)h left"
        }
        return "\(minutes)m left"
    }
}

/// Prepares 16:9 JPEG artwork sized for tvOS Top Shelf (both 1080p full-bleed carousel and `.hdtv` cards)
/// off the main actor.
public enum TopShelfImageProcessor {
    /// Scales and aspect-fill crops image bytes into a 16:9 JPEG (at most `maxWidth` × `maxHeight`,
    /// never upscaling beyond the source width). Portrait poster fallbacks anchor toward the top
    /// so heads are preserved.
    public static func prepareHDTVJPEG(
        from data: Data,
        maxWidth: Int = 1920,
        maxHeight: Int = 1080,
        compressionQuality: CGFloat = 0.86
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let maxPixel = max(maxWidth, maxHeight)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        guard srcW > 0, srcH > 0 else { return nil }

        let targetAspect = CGFloat(maxWidth) / CGFloat(maxHeight)
        let srcAspect = srcW / srcH

        let cropRect: CGRect
        if abs(srcAspect - targetAspect) < 0.02 {
            cropRect = CGRect(x: 0, y: 0, width: srcW, height: srcH)
        } else if srcAspect > targetAspect {
            let cropW = srcH * targetAspect
            cropRect = CGRect(x: (srcW - cropW) / 2, y: 0, width: cropW, height: srcH)
        } else {
            let cropH = srcW / targetAspect
            // Bias slightly toward the top (20% from top) for portrait posters so faces stay framed.
            let yOffset = (srcH - cropH) * 0.2
            cropRect = CGRect(x: 0, y: yOffset, width: srcW, height: cropH)
        }

        let cropped = cgImage.cropping(to: cropRect.integral) ?? cgImage
        let outW = min(maxWidth, cropped.width)
        let outH = max(1, Int((CGFloat(outW) / targetAspect).rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: outW,
                  height: outH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        guard let outputImage = context.makeImage() else { return nil }

        return encodeJPEG(outputImage, quality: compressionQuality)
    }

    /// Renders a polished 1280×720 16:9 card JPEG for the sectioned Top Shelf, compositing
    /// a cinema-dark bottom scrim, SF Pro title & subtitle above tvOS's progress bar, and a
    /// frosted top-right badge (`31m left` / `NEXT UP`).
    public static func prepareShelfCardJPEG(
        from data: Data,
        title: String,
        subtitle: String? = nil,
        badge: String? = nil,
        hasProgress: Bool = false,
        width: Int = 1280,
        height: Int = 720,
        compressionQuality: CGFloat = 0.86
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        guard srcW > 0, srcH > 0 else { return nil }

        let targetW = CGFloat(width)
        let targetH = CGFloat(height)
        let targetAspect = targetW / targetH
        let srcAspect = srcW / srcH

        let cropRect: CGRect
        if abs(srcAspect - targetAspect) < 0.02 {
            cropRect = CGRect(x: 0, y: 0, width: srcW, height: srcH)
        } else if srcAspect > targetAspect {
            let cropW = srcH * targetAspect
            cropRect = CGRect(x: (srcW - cropW) / 2, y: 0, width: cropW, height: srcH)
        } else {
            let cropH = srcW / targetAspect
            let yOffset = (srcH - cropH) * 0.2
            cropRect = CGRect(x: 0, y: yOffset, width: srcW, height: cropH)
        }

        let cropped = cgImage.cropping(to: cropRect.integral) ?? cgImage

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else {
            return nil
        }

        // 1. Backdrop artwork
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))

        // 2. Cinema-dark bottom scrim (Obsidian #09090B) so text and tvOS progress bar stay crisp
        let scrimColors = [
            CGColor(colorSpace: colorSpace, components: [0.035, 0.035, 0.043, 0.88])!,
            CGColor(colorSpace: colorSpace, components: [0.035, 0.035, 0.043, 0.54])!,
            CGColor(colorSpace: colorSpace, components: [0.035, 0.035, 0.043, 0.0])!
        ] as CFArray
        if let scrim = CGGradient(colorsSpace: colorSpace, colors: scrimColors, locations: [0.0, 0.48, 1.0]) {
            ctx.drawLinearGradient(
                scrim,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: targetH * 0.56),
                options: []
            )
        }

        // 3. Top-right frosted pill badge (e.g. "31m left" or "NEXT UP")
        if let rawBadge = badge?.trimmingCharacters(in: .whitespacesAndNewlines), !rawBadge.isEmpty {
            let badgeFont = systemFont(size: 24, weight: .semibold)
            let badgeTextColor = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.94])!
            let badgeLine = makeTruncatedLine(rawBadge, font: badgeFont, color: badgeTextColor, maxWidth: 360)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let textW = CGFloat(CTLineGetTypographicBounds(badgeLine, &ascent, &descent, nil))
            let textH = ascent + descent

            let padX: CGFloat = 20
            let padY: CGFloat = 10
            let pillW = textW + padX * 2
            let pillH = textH + padY * 2
            let inset: CGFloat = 34
            let pillRect = CGRect(
                x: targetW - inset - pillW,
                y: targetH - inset - pillH,
                width: pillW,
                height: pillH
            )
            let pillPath = CGPath(
                roundedRect: pillRect,
                cornerWidth: pillH / 2,
                cornerHeight: pillH / 2,
                transform: nil
            )

            ctx.saveGState()
            ctx.addPath(pillPath)
            ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.04, 0.04, 0.05, 0.72])!)
            ctx.fillPath()

            ctx.addPath(pillPath)
            ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.18])!)
            ctx.setLineWidth(1.5)
            ctx.strokePath()

            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY + descent)
            CTLineDraw(badgeLine, ctx)
            ctx.restoreGState()
        }

        // 4. Title & subtitle anchored above tvOS's native bottom progress bar
        let leftX: CGFloat = 44
        let maxTextW = targetW - leftX * 2
        var baselineY: CGFloat = hasProgress ? 82 : 54

        if let rawSub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSub.isEmpty {
            let subFont = systemFont(size: 27, weight: .medium)
            let subColor = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.78])!
            let subLine = makeTruncatedLine(rawSub, font: subFont, color: subColor, maxWidth: maxTextW)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -2),
                blur: 6,
                color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.45])!
            )
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: leftX, y: baselineY)
            CTLineDraw(subLine, ctx)
            ctx.restoreGState()
            baselineY += 42
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            let titleFont = systemFont(size: 44, weight: .bold)
            let titleColor = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!
            let titleLine = makeTruncatedLine(trimmedTitle, font: titleFont, color: titleColor, maxWidth: maxTextW)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -2),
                blur: 8,
                color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.5])!
            )
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: leftX, y: baselineY)
            CTLineDraw(titleLine, ctx)
            ctx.restoreGState()
        }

        guard let outputImage = ctx.makeImage() else { return nil }
        return encodeJPEG(outputImage, quality: compressionQuality)
    }

    private enum FontWeight {
        case medium, semibold, bold

        var traitValue: CGFloat {
            switch self {
            case .medium: return 0.23
            case .semibold: return 0.30
            case .bold: return 0.40
            }
        }
    }

    private static func systemFont(size: CGFloat, weight: FontWeight) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        let traits: [CFString: Any] = [kCTFontWeightTrait: weight.traitValue]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            CTFontCopyFontDescriptor(base),
            [kCTFontTraitsAttribute: traits] as CFDictionary
        )
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    private static func makeTruncatedLine(
        _ text: String,
        font: CTFont,
        color: CGColor,
        maxWidth: CGFloat
    ) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let fullLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let width = CGFloat(CTLineGetTypographicBounds(fullLine, nil, nil, nil))
        guard width > maxWidth else { return fullLine }
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
        return CTLineCreateTruncatedLine(fullLine, Double(maxWidth), .end, ellipsis) ?? fullLine
    }

    private static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let destProps: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, image, destProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }
}
