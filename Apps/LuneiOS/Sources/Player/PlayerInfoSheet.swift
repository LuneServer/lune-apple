import SwiftUI
import LuneKit
import LuneUI

/// The player's Info panel, like the Apple TV player's: Info (poster, title, rating, overview),
/// Chapters (tap to jump) and Media Info (with the live Playback Session). Playback carries on
/// behind the sheet.
struct PlayerInfoSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case info
        case chapters
        case mediaInfo

        var id: String { rawValue }

        var title: String {
            switch self {
            case .info: return "Info"
            case .chapters: return "Chapters"
            case .mediaInfo: return "Media Info"
            }
        }
    }

    let item: MediaItemDetailDTO
    let plan: PlaybackPlan?
    let chapters: [ChapterInfo]
    /// Playhead in seconds, to mark the chapter playing now.
    let currentTime: Double
    let onSelectChapter: (ChapterInfo) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .info

    private var tabs: [Tab] {
        chapters.isEmpty ? [.info, .mediaInfo] : Tab.allCases
    }

    var body: some View {
        NavigationStack {
            Group {
                switch tab {
                case .info:
                    infoTab
                case .chapters:
                    chaptersTab
                case .mediaInfo:
                    List {
                        MediaInfoSections(item: item, playbackPlan: plan)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $tab) {
                        ForEach(tabs) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private var infoTab: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                LuneArtworkImage(path: item.posterURL ?? item.backdropURL, contentMode: .fill, fallbackMarkSize: 28)
                    .frame(width: 96, height: 144)
                    .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )

                VStack(alignment: .leading, spacing: 8) {
                    if item.kind == "episode", let seriesTitle = item.seriesTitle, !seriesTitle.isEmpty {
                        let code = DetailFormatting.episodeCode(
                            season: item.seasonNumber,
                            episode: item.episodeNumber,
                            absolute: item.absoluteEpisodeNumber
                        )
                        Text([code, seriesTitle].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LuneColor.inkSecondary)
                            .luneTabular()
                    }
                    Text(item.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(LuneColor.ink)
                    HStack(spacing: 8) {
                        if let rating = item.contentRating, !rating.isEmpty {
                            LuneGlassPill(rating)
                        }
                        if let year = item.year {
                            Text(String(year)).luneTabular()
                        }
                        if let duration = DetailFormatting.durationLabel(ms: item.durationMS) {
                            Text(duration).luneTabular()
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(LuneColor.inkSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(20)

            if let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
            }
        }
    }

    private var chaptersTab: some View {
        List(chapters) { chapter in
            let start = Double(chapter.startMS) / 1000.0
            let end = Double(chapter.endMS) / 1000.0
            let isCurrent = currentTime >= start && currentTime < end
            let title = chapter.title?.isEmpty == false ? chapter.title! : "Chapter \(chapter.index + 1)"
            Button {
                onSelectChapter(chapter)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    LuneArtworkImage(path: chapter.thumbnailURL, contentMode: .fill, fallbackMarkSize: 16)
                        .frame(width: 96, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(LuneColor.ink)
                        Text(DetailFormatting.timecode(ms: chapter.startMS))
                            .font(.caption)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .luneTabular()
                    }
                    Spacer(minLength: 0)
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.caption)
                            .foregroundStyle(LuneColor.accent)
                            .accessibilityLabel("Playing")
                    }
                }
            }
        }
    }
}
