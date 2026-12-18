import SwiftUI
import LuneKit
import LuneUI

// MARK: - Layout Metrics

/// Phone / tablet sizes for cards and grids. Posters and backdrops grow on iPad (regular width).
struct LuneLayout {
    let isRegular: Bool

    init(_ sizeClass: UserInterfaceSizeClass?) {
        isRegular = sizeClass == .regular
    }

    var posterWidth: CGFloat { isRegular ? 150 : 116 }
    var posterHeight: CGFloat { posterWidth * 1.5 }
    var backdropWidth: CGFloat { isRegular ? 340 : 270 }
    var backdropHeight: CGFloat { backdropWidth * 9 / 16 }
    var horizontalInset: CGFloat { isRegular ? 28 : 16 }
    var shelfSpacing: CGFloat { isRegular ? 16 : 12 }
    var sectionSpacing: CGFloat { isRegular ? 34 : 26 }
    var gridMinimum: CGFloat { isRegular ? 140 : 100 }
    var gridSpacing: CGFloat { isRegular ? 18 : 12 }

    var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: gridMinimum, maximum: gridMinimum * 1.45), spacing: gridSpacing, alignment: .top)]
    }
}

// MARK: - Primary CTA

/// Monochrome primary CTA (Play / Resume / Connect): Pure White capsule with Obsidian ink for AAA
/// contrast, as on tvOS and lune-web. Lunar Blue is never used for CTAs.
struct LunePrimaryCTAStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        // The white pill on artwork and on the dark canvas; on the light canvas it is the accent
        // pill in Daylight Ink (lune-brand v3), so it never sits white-on-white. Artwork bands
        // resolve Dark (`luneCinemaBand`), so heroes keep the white pill in both themes.
        let isDark = colorScheme == .dark
        let ink = isDark ? LuneColor.onAccent : LuneColor.onInkStrong
        let fill = isDark
            ? (configuration.isPressed ? LuneColor.pillHover : LuneColor.accent)
            : LuneColor.inkStrong
        configuration.label
            .font(.headline)
            .foregroundStyle(ink)
            // A spinner in the pill ("Saving…", "Signing in…") takes the label colour, not the
            // app tint, which is the pill's own fill.
            .tint(ink)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(Capsule().fill(fill))
            .opacity(isEnabled ? (!isDark && configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Poster Card

/// 2:3 poster with opt-in badges (top-left), the watched check (top-right, same height and
/// centre line as the badges), a progress bar, and the title / subtitle under the artwork.
struct PosterCard: View {
    let title: String
    var subtitle: String?
    let artworkPath: String?
    var badges: [LunePosterBadgeItem] = []
    var isWatched = false
    var progress: Double?
    var width: CGFloat

    private var clampedProgress: Double? {
        guard let progress, progress > 0, progress < 1 else { return nil }
        return progress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottom) {
                LuneArtworkImage(
                    path: artworkPath,
                    alignment: .top,
                    fallbackMonogram: title,
                    fallbackMarkSize: width * 0.28,
                    knownSize: CGSize(width: width, height: width * 1.5)
                )
                .frame(width: width, height: width * 1.5)

                VStack {
                    HStack(alignment: .center, spacing: 4) {
                        LunePosterBadgeRow(badges: badges)
                        Spacer(minLength: 0)
                        if isWatched { LunePosterWatchedBadge() }
                    }
                    .frame(height: LunePosterBadge.height)
                    .padding(LunePosterBadge.inset)
                    Spacer(minLength: 0)
                }

                if let clampedProgress {
                    CardProgressBar(value: clampedProgress)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 7)
                }
            }
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                    .strokeBorder(LuneColor.tone.opacity(0.08), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Grid variant: fills the column width the adaptive grid gives it.
struct FlexiblePosterCard: View {
    let title: String
    var subtitle: String?
    let artworkPath: String?
    var badges: [LunePosterBadgeItem] = []
    /// Top-right badges (Discover's rating), before the watched / in-library check.
    var trailingBadges: [LunePosterBadgeItem] = []
    var isWatched = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    LuneArtworkImage(path: artworkPath, alignment: .top, fallbackMonogram: title, fallbackMarkSize: 32)
                }
                .overlay(alignment: .top) {
                    HStack(alignment: .center, spacing: 4) {
                        LunePosterBadgeRow(badges: badges)
                        Spacer(minLength: 0)
                        if !trailingBadges.isEmpty { LunePosterBadgeRow(badges: trailingBadges) }
                        if isWatched { LunePosterWatchedBadge() }
                    }
                    .frame(height: LunePosterBadge.height)
                    .padding(LunePosterBadge.inset)
                }
                .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                        .strokeBorder(LuneColor.tone.opacity(0.08), lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Backdrop Card (Continue Watching / Next Up / episodes)

struct BackdropCard: View {
    let title: String
    var subtitle: String?
    var eyebrow: String?
    let artworkPath: String?
    var progress: Double?
    /// "42m left", "Up next" or a runtime, on the artwork's bottom-right.
    var trailingBadge: String?
    var isWatched = false
    var width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                LuneArtworkImage(
                    path: artworkPath,
                    alignment: .top,
                    fallbackMonogram: title,
                    fallbackMarkSize: 36,
                    knownSize: CGSize(width: width, height: width * 9 / 16)
                )
                .frame(width: width, height: width * 9 / 16)

                LinearGradient(colors: [.clear, LuneColor.scrimInk.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 6) {
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        if let eyebrow {
                            Text(eyebrow)
                                .font(.caption2.weight(.bold))
                                .tracking(0.6)
                                .foregroundStyle(LuneColor.onMedia)
                                .luneTabular()
                        }
                        Spacer(minLength: 4)
                        if let trailingBadge {
                            Text(trailingBadge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LuneColor.onMedia)
                                .luneTabular()
                                .padding(.horizontal, 6)
                                .frame(height: LunePosterBadge.height)
                                .background(LuneColor.scrimInk.opacity(0.58), in: Capsule())
                                // A film's "1h left" is also its subtitle; VoiceOver says it once.
                                .accessibilityHidden(trailingBadge == subtitle)
                        }
                    }
                    if let progress, progress > 0, progress < 1 {
                        CardProgressBar(value: progress)
                    }
                }
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                if isWatched {
                    LunePosterWatchedBadge().padding(LunePosterBadge.inset)
                }
            }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                    .strokeBorder(LuneColor.tone.opacity(0.08), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct CardProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3))
                Capsule()
                    .fill(LuneColor.accent)
                    .frame(width: max(proxy.size.width * min(max(value, 0), 1), 4))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

// MARK: - Shelf

/// Titled horizontal row ("Continue Watching", "Recently Added in Movies") with an optional
/// "See all" that pushes the full grid.
struct MediaShelf<Content: View>: View {
    let title: String
    var seeAllAction: (() -> Void)?
    @ViewBuilder let content: () -> Content

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let layout = LuneLayout(sizeClass)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let seeAllAction {
                    Button(action: seeAllAction) {
                        HStack(spacing: 4) {
                            Text(title)
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LuneColor.inkSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows all")
                } else {
                    Text(title)
                }
                Spacer()
            }
            .font(LuneFont.sectionTitle)
            .tracking(LuneFont.Tracking.sectionTitle)
            .foregroundStyle(LuneColor.ink)
            .padding(.horizontal, layout.horizontalInset)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: layout.shelfSpacing) {
                    content()
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, layout.horizontalInset, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }
}

// MARK: - Profile Avatar

/// The profile's uploaded avatar, else its bundled Lune celestial icon (never text initials).
struct ProfileAvatarView: View {
    let avatarURL: String?
    let avatarIcon: String?
    var size: CGFloat

    var body: some View {
        Group {
            if let avatarURL, !avatarURL.isEmpty {
                LuneArtworkImage(path: avatarURL, alignment: .center, fallbackMarkSize: size * 0.4, knownSize: CGSize(width: size, height: size))
            } else {
                Image(ProfileIcon.assetName(for: avatarIcon))
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.18), lineWidth: 0.75))
        .accessibilityHidden(true)
    }
}

// MARK: - Status Views

struct LoadingStateView: View {
    var message: String = "Loading…"

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .tint(LuneColor.inkSecondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(LuneColor.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MessageStateView: View {
    let title: String
    let message: String
    var systemImage: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(LuneColor.inkSecondary)
            } else {
                LuneHorizonMark(size: 44)
            }
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(LuneColor.ink)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(LuneColor.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.glass)
                    .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Flow Layout

/// Wraps pills / badges onto as many lines as they need (metadata rows, genre pills).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        var line: [(LayoutSubviews.Element, CGSize, CGFloat)] = []

        func flushLine() {
            for (subview, size, originX) in line {
                subview.place(
                    at: CGPoint(x: originX, y: y + (lineHeight - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
            }
            line.removeAll()
        }

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                flushLine()
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            line.append((subview, size, x))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        flushLine()
    }
}
