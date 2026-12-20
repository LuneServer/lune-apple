import SwiftUI

/// 2:3 Poster Card (`250×375pt` default) for movies, series, watchlist, and library grids.
///
/// Uses native tvOS `.buttonStyle(.card)` parallax on the artwork container while keeping
/// title and subtitle cleanly outside the poster frame, brightening on `@FocusState`.
public struct LunePosterCard: View {
    public let title: String
    public let subtitle: String?
    public let artworkPath: String?
    public let badges: [LunePosterBadgeItem]
    public let trailingBadges: [LunePosterBadgeItem]
    public let progress: Double?
    public let isWatched: Bool
    public let width: CGFloat
    public let height: CGFloat
    public let action: () -> Void

    @FocusState private var isFocused: Bool

    public init(
        title: String,
        subtitle: String? = nil,
        artworkPath: String?,
        badges: [LunePosterBadgeItem] = [],
        trailingBadges: [LunePosterBadgeItem] = [],
        progress: Double? = nil,
        isWatched: Bool = false,
        width: CGFloat = 250,
        height: CGFloat = 375,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.artworkPath = artworkPath
        self.badges = badges
        self.trailingBadges = trailingBadges
        self.progress = progress
        self.isWatched = isWatched
        self.width = width
        self.height = height
        self.action = action
    }

    private var clampedProgress: Double? {
        guard let progress, progress > 0, progress < 1 else { return nil }
        return min(max(progress, 0), 1)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            cardButton

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(LuneFont.cardTitle)
                    .tracking(LuneFont.Tracking.cardTitle)
                    .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .opacity(isFocused ? 1.0 : 0.65)
                        .luneTabular()
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        // Lights the room while focused, on screens whose wash follows focus.
        .luneAmbientFocusSource(artworkPath, isFocused: isFocused)
    }

    @ViewBuilder
    private var cardButton: some View {
        let button = Button(action: action) {
            ZStack(alignment: .bottom) {
                LuneArtworkImage(
                    path: artworkPath,
                    alignment: .top,
                    fallbackMarkSize: 52,
                    knownSize: CGSize(width: width, height: height)
                )
                    .frame(width: width, height: height)

                // Top overlay: opt-in badges & watched indicator
                VStack {
                    // Badges and the watched check share one inset, one height and one
                    // vertical centre (`LunePosterBadge.height` / `.inset`).
                    HStack(alignment: .center, spacing: 6) {
                        LunePosterBadgeRow(badges: badges)
                        Spacer(minLength: 0)
                        LunePosterBadgeRow(badges: trailingBadges)
                        if isWatched {
                            LunePosterWatchedBadge()
                        }
                    }
                    .frame(height: LunePosterBadge.height)
                    .padding(LunePosterBadge.inset)
                    Spacer(minLength: 0)
                }

                // Subtle bottom scrim for progress bar contrast
                if clampedProgress != nil {
                    LinearGradient(
                        colors: [.clear, LuneColor.scrimInk.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 52)
                    .allowsHitTesting(false)
                }

                // Bottom inset capsule progress bar when in progress
                if let clampedProgress {
                    progressBar(clampedProgress)
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
        .focused($isFocused)
        // The title and subtitle sit under the artwork, outside the button: name it here, or
        // VoiceOver reads only the overlay badges.
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text([subtitle, isWatched ? "Watched" : nil]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: ", ")))

        #if os(tvOS)
        button
            .buttonStyle(.card)
            .buttonBorderShape(.roundedRectangle(radius: LuneRadius.md))
        #else
        button
            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
            .buttonStyle(.plain)
        #endif
    }

    private func progressBar(_ value: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                Capsule()
                    .fill(LuneColor.accent)
                    .frame(width: max(proxy.size.width * value, 6))
            }
        }
        .frame(height: 5)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }
}

/// Circular Liquid Glass watched checkmark sized to `LunePosterBadge.height` for top-right poster overlays.
public struct LunePosterWatchedBadge: View {
    public init() {}

    public var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: LunePosterBadge.checkSize, weight: .bold))
            .foregroundStyle(LuneColor.onMedia)
            .frame(width: LunePosterBadge.height, height: LunePosterBadge.height)
            .background(LuneColor.scrimInk.opacity(0.62), in: Circle())
            .glassEffect(.clear, in: Circle())
            .overlay(
                Circle()
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
            )
            .accessibilityLabel("Watched")
    }
}
