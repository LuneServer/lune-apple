import SwiftUI

/// 16:9 Backdrop / Episode Still Card (`460×259pt` default) for Continue Watching,
/// Next Up, and Season episode shelves.
///
/// Renders a bottom `4pt` white progress bar when in-progress, an optional watched
/// checkmark pill, and external title + tabular episode subtitle that brightens on focus.
public struct LuneBackdropCard: View {
    public let title: String
    public let subtitle: String?
    public let episodeCode: String?
    public let artworkPath: String?
    public let progress: Double?
    public let isWatched: Bool
    public let trailingBadge: String?
    public let width: CGFloat
    public let height: CGFloat
    public let onFocusChange: ((Bool) -> Void)?
    public let action: () -> Void

    @FocusState private var isFocused: Bool

    public init(
        title: String,
        subtitle: String? = nil,
        episodeCode: String? = nil,
        artworkPath: String?,
        progress: Double? = nil,
        isWatched: Bool = false,
        trailingBadge: String? = nil,
        width: CGFloat = 460,
        height: CGFloat = 259,
        onFocusChange: ((Bool) -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.episodeCode = episodeCode
        self.artworkPath = artworkPath
        self.progress = progress
        self.isWatched = isWatched
        self.trailingBadge = trailingBadge
        self.width = width
        self.height = height
        self.onFocusChange = onFocusChange
        self.action = action
    }

    private var clampedProgress: Double? {
        guard let progress, progress > 0, progress < 1 else { return nil }
        return min(max(progress, 0), 1)
    }

    private var combinedSubtitle: String? {
        switch (episodeCode, subtitle) {
        case let (code?, sub?) where !code.isEmpty && !sub.isEmpty:
            return "\(code) · \(sub)"
        case let (code?, _) where !code.isEmpty:
            return code
        case let (_, sub?) where !sub.isEmpty:
            return sub
        default:
            return nil
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            cardButton

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(LuneFont.cardTitle)
                    .tracking(LuneFont.Tracking.cardTitle)
                    .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                    .lineLimit(1)

                if let combinedSubtitle {
                    Text(combinedSubtitle)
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
                    fallbackMarkSize: 56,
                    knownSize: CGSize(width: width, height: height)
                )
                    .frame(width: width, height: height)

                // Subtle bottom scrim for progress bar contrast
                if clampedProgress != nil {
                    LinearGradient(
                        colors: [.clear, LuneColor.scrimInk.opacity(0.58)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 72)
                    .allowsHitTesting(false)
                }

                // Top-right watched checkmark / trailing duration pill
                VStack {
                    HStack(alignment: .center, spacing: 8) {
                        Spacer(minLength: 0)
                        if let trailingBadge, !trailingBadge.isEmpty {
                            LunePosterBadge(trailingBadge)
                        }
                        if isWatched {
                            watchedPill
                        }
                    }
                    .padding(14)
                    Spacer(minLength: 0)
                }

                // Bottom inset capsule progress bar
                if let clampedProgress {
                    progressBar(clampedProgress)
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
        .focused($isFocused)
        .onChange(of: isFocused) { _, focused in
            onFocusChange?(focused)
        }
        // The title and subtitle sit under the artwork, outside the button: name it here, or
        // VoiceOver reads only the overlay badges.
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(accessibilityValueText))

        #if os(tvOS)
        button
            .buttonStyle(.card)
            .buttonBorderShape(.roundedRectangle(radius: LuneRadius.lg))
        #else
        button
            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous))
            .buttonStyle(.plain)
        #endif
    }

    private var accessibilityValueText: String {
        [trailingBadge, combinedSubtitle, isWatched ? "Watched" : nil]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: ", ")
    }

    private var watchedPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
            Text("Watched")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(LuneColor.onMedia)
        .padding(.horizontal, 10)
        .frame(height: LunePosterBadge.height)
        .background(LuneColor.scrimInk.opacity(0.62), in: Capsule())
        .glassEffect(.clear, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
        )
    }

    private func progressBar(_ value: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                Capsule()
                    .fill(LuneColor.accent)
                    .frame(width: max(proxy.size.width * value, 8))
            }
        }
        .frame(height: 5)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }
}
