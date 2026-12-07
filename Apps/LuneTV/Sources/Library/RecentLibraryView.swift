import SwiftUI
import LuneKit
import LuneUI

/// Focused "Recently Added in <Library>" 6-column poster grid of the latest 30 cards from
/// `GET /api/v1/libraries/{id}/recent` (a lone new episode as that episode, a batch as its series).
struct RecentLibraryView: View {
    let libraryID: String
    let libraryName: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router

    @State private var entries: [RecentlyAddedEntryDTO] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if isLoading && entries.isEmpty {
                ProgressView()
                    .tint(LuneColor.inkSecondary)
            } else if let errorMessage, entries.isEmpty {
                VStack(spacing: 20) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't Load Recent Additions")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                    LuneSecondaryGlassButton("Try Again", systemImage: "arrow.clockwise") {
                        Task { await loadRecent() }
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 32) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("RECENTLY ADDED")
                                .font(.system(size: 16, weight: .semibold))
                                .tracking(1.4)
                                .foregroundStyle(LuneColor.inkSecondary)

                            Text(libraryName)
                                .font(LuneFont.heroTitle)
                                .tracking(LuneFont.Tracking.heroTitle)
                                .foregroundStyle(LuneColor.ink)
                        }
                        .padding(.horizontal, LuneSpacing.tabRootGridInset)
                        .padding(.top, 48)

                        LazyVGrid(columns: columns, spacing: 56) {
                            ForEach(entries) { entry in
                                switch entry {
                                case let .series(series, newEpisodeCount, _, _, watched):
                                    DetailPosterNavCard(
                                        destination: .series(libraryID: series.libraryID, title: series.title),
                                        title: series.title,
                                        subtitle: LuneShellFormat.newEpisodesSubtitle(count: newEpisodeCount),
                                        artworkPath: series.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges, sources: session.activeRatingSources),
                                        isWatched: watched
                                    )

                                case let .item(item, _, watched):
                                    DetailPosterNavCard(
                                        destination: .item(id: item.id),
                                        title: LuneShellFormat.cardTitle(for: item),
                                        subtitle: LuneShellFormat.recentCardSubtitle(for: item),
                                        artworkPath: item.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources),
                                        isWatched: watched
                                    )
                                }
                            }
                        }
                        // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
                        .padding(.horizontal, LuneSpacing.tabRootGridInset)
                    }
                    .padding(.bottom, 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(libraryID)|\(router.libraryRefreshEpoch)") {
            await loadRecent()
        }
    }

    private func loadRecent() async {
        isLoading = true
        errorMessage = nil

        let client = session.client
        do {
            entries = try await client.recentlyAdded(libraryID: libraryID, limit: 30)
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }

        isLoading = false
    }
}
