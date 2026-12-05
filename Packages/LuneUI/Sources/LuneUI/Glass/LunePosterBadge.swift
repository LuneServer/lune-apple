import SwiftUI

/// Poster overlay badge categories matching `UserPreferences.poster_badges`.
/// Default on Lune is **none** (opt-in only).
public enum LunePosterBadgeKind: String, Sendable, CaseIterable, Hashable {
    case resolution = "resolution"
    case hdr = "hdr"
    case dualAudio = "dual_audio"
    case seasons = "seasons"
    case rating = "rating"
}

/// Visual tone for a rendered poster badge.
public enum LunePosterBadgeStyle: Sendable, Hashable {
    case standard
    case telemetry
    case rating
}

/// Lightweight, `LuneKit`-independent badge payload rendered on `LunePosterCard`.
public struct LunePosterBadgeItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let text: String
    public let style: LunePosterBadgeStyle
    public let systemImage: String?

    public init(
        id: String? = nil,
        text: String,
        style: LunePosterBadgeStyle = .standard,
        systemImage: String? = nil
    ) {
        self.id = id ?? text
        self.text = text
        self.style = style
        self.systemImage = systemImage
    }

    /// Convenience builder honoring the user's opt-in `enabledBadges` preference list
    /// (empty list produces no badges, matching Lune's default-clean poster design).
    public static func build(
        enabledBadges: some Collection<String>,
        resolution: String? = nil,
        hdrFormat: String? = nil,
        isDualAudio: Bool = false,
        seasonCount: Int? = nil,
        ratingText: String? = nil,
        ratingSystemImage: String? = nil
    ) -> [LunePosterBadgeItem] {
        guard !enabledBadges.isEmpty else { return [] }
        let enabled = Set(enabledBadges)
        var result: [LunePosterBadgeItem] = []

        if enabled.contains(LunePosterBadgeKind.resolution.rawValue),
           let resolution, !resolution.isEmpty {
            result.append(LunePosterBadgeItem(id: "res-\(resolution)", text: resolution, style: .standard))
        }

        if enabled.contains(LunePosterBadgeKind.hdr.rawValue),
           let hdrFormat, !hdrFormat.isEmpty {
            result.append(LunePosterBadgeItem(id: "hdr-\(hdrFormat)", text: hdrFormat, style: .standard))
        }

        if enabled.contains(LunePosterBadgeKind.dualAudio.rawValue), isDualAudio {
            result.append(LunePosterBadgeItem(id: "dual", text: "DUAL", style: .telemetry))
        }

        if enabled.contains(LunePosterBadgeKind.seasons.rawValue),
           let seasonCount, seasonCount > 0 {
            let label = seasonCount == 1 ? "1S" : "\(seasonCount)S"
            result.append(LunePosterBadgeItem(id: "seasons-\(seasonCount)", text: label, style: .standard))
        }

        if enabled.contains(LunePosterBadgeKind.rating.rawValue),
           let ratingText, !ratingText.isEmpty {
            result.append(
                LunePosterBadgeItem(
                    id: "rating-\(ratingText)",
                    text: ratingText,
                    style: .rating,
                    systemImage: ratingSystemImage
                )
            )
        }

        return result
    }
}

/// Single opt-in poster overlay badge (`4K`, `HDR`, `DV`, `DUAL`, seasons, rating).
/// Rendered with `.glassEffect(.clear, in: Capsule())` over a dark translucent backing
/// for reliable legibility over bright poster artwork.
public struct LunePosterBadge: View {
    public let item: LunePosterBadgeItem

    public init(_ item: LunePosterBadgeItem) {
        self.item = item
    }

    public init(
        _ text: String,
        style: LunePosterBadgeStyle = .standard,
        systemImage: String? = nil
    ) {
        self.item = LunePosterBadgeItem(text: text, style: style, systemImage: systemImage)
    }

    private var foregroundColor: Color {
        switch item.style {
        case .standard:
            return LuneColor.onMedia
        case .telemetry:
            return LuneColor.onMediaTelemetry
        case .rating:
            return LuneColor.onMediaWarning
        }
    }

    private var borderColor: Color {
        switch item.style {
        case .standard:
            return Color.white.opacity(0.18)
        case .telemetry:
            return LuneColor.onMediaTelemetry.opacity(0.45)
        case .rating:
            return LuneColor.onMediaWarning.opacity(0.38)
        }
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let systemImage = item.systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(item.text)
                .font(.system(size: 14, weight: .semibold))
                .tracking(0.4)
                .luneTabular()
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.58), in: Capsule())
        .glassEffect(.clear, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(borderColor, lineWidth: 0.75)
        )
    }
}

/// Compact horizontal overlay row of opt-in poster badges.
public struct LunePosterBadgeRow: View {
    public let badges: [LunePosterBadgeItem]

    public init(badges: [LunePosterBadgeItem]) {
        self.badges = badges
    }

    public var body: some View {
        if !badges.isEmpty {
            HStack(spacing: 6) {
                ForEach(badges) { badge in
                    LunePosterBadge(badge)
                }
            }
        }
    }
}
