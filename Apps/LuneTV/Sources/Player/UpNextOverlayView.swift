import SwiftUI
import LuneKit
import LuneUI

/// Bottom-right Liquid Glass "Up Next" auto-advance card presented during the final
/// seconds or outro chapter of an episode.
///
/// The host owns `focus` and moves it to `.playNow` when the card appears, so the remote lands
/// on the card. Menu while the card is focused cancels it (keeps watching) instead of leaving
/// the player.
public struct UpNextOverlayView: View {
    public enum Focus: Hashable {
        case playNow
        case cancel
    }

    public let nextEpisode: MediaItemSummaryDTO
    public let countdownSeconds: Int?
    public let focus: FocusState<Focus?>.Binding
    public let onPlayNow: () -> Void
    public let onCancel: () -> Void

    @Namespace private var upNextNamespace

    public init(
        nextEpisode: MediaItemSummaryDTO,
        countdownSeconds: Int?,
        focus: FocusState<Focus?>.Binding,
        onPlayNow: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.nextEpisode = nextEpisode
        self.countdownSeconds = countdownSeconds
        self.focus = focus
        self.onPlayNow = onPlayNow
        self.onCancel = onCancel
    }

    private var eyebrowLabel: String {
        if let code = DetailFormatting.episodeCode(
            season: nextEpisode.seasonNumber,
            episode: nextEpisode.episodeNumber,
            absolute: nextEpisode.absoluteEpisodeNumber
        ) {
            return "UP NEXT · \(code)"
        }
        return "UP NEXT"
    }

    public var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)

                LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 24) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top, spacing: 20) {
                            LuneArtworkImage(
                                path: nextEpisode.backdropURL ?? nextEpisode.posterURL,
                                contentMode: .fill,
                                fallbackMarkSize: 36
                            )
                            .frame(width: 240, height: 135)
                            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Text(eyebrowLabel)
                                        .font(LuneFont.pill)
                                        .tracking(1.0)
                                        .foregroundStyle(LuneColor.telemetry)
                                        .luneTabular()

                                    Spacer(minLength: 0)

                                    if let countdownSeconds {
                                        Text("\(countdownSeconds)s")
                                            .font(LuneFont.pill)
                                            .foregroundStyle(LuneColor.ink)
                                            .luneTabular()
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 4)
                                            .glassEffect(.clear, in: Capsule())
                                    }
                                }

                                Text(nextEpisode.title)
                                    .font(LuneFont.cardTitle)
                                    .foregroundStyle(LuneColor.ink)
                                    .lineLimit(2)

                                if let seriesTitle = nextEpisode.seriesTitle, !seriesTitle.isEmpty {
                                    Text(seriesTitle)
                                        .font(LuneFont.cardSubtitle)
                                        .foregroundStyle(LuneColor.inkSecondary)
                                        .lineLimit(1)
                                } else if let dur = DetailFormatting.durationLabel(ms: nextEpisode.durationMS) {
                                    Text(dur)
                                        .font(LuneFont.cardSubtitle)
                                        .foregroundStyle(LuneColor.inkSecondary)
                                        .luneTabular()
                                }
                            }
                            .frame(width: 300, alignment: .leading)
                        }

                        GlassEffectContainer(spacing: 14) {
                            HStack(spacing: 14) {
                                LunePrimaryButton("Play Now", systemImage: "play.fill", action: onPlayNow)
                                    .focused(focus, equals: .playNow)
                                    .glassEffectID("upnext-play", in: upNextNamespace)

                                LuneSecondaryGlassButton("Cancel", action: onCancel)
                                    .focused(focus, equals: .cancel)
                                    .glassEffectID("upnext-cancel", in: upNextNamespace)
                            }
                        }
                        .onExitCommand(perform: onCancel)
                    }
                }
                .padding(.trailing, 72)
                .padding(.bottom, 128)
            }
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }
}
