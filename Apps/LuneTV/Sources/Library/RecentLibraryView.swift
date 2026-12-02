import SwiftUI
import LuneKit
import LuneUI

private enum RecentEntry: Identifiable, Sendable, Hashable {
    case series(SeriesSummaryDTO)
    case item(MediaItemSummaryDTO)

    var id: String {
        switch self {
        case let .series(s): return "series:\(s.id)"
        case let .item(i): return "item:\(i.id)"
        }
    }

    var addedAt: Date {
        switch self {
        case let .series(s): return s.latestAddedAt
        case let .item(i): return i.createdAt
        }
    }
}

/// Focused "Recently Added in <Library>" 6-column poster grid (capped at latest 30 additions).
struct RecentLibraryView: View {
    let libraryID: String
    let libraryName: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router

    @State private var entries: [RecentEntry] = []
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
                                case let .series(series):
                                    DetailPosterNavCard(
                                        destination: .series(libraryID: series.libraryID, title: series.title),
                                        title: series.title,
                                        subtitle: LuneShellFormat.cardSubtitle(for: series),
                                        artworkPath: series.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges)
                                    )

                                case let .item(item):
                                    DetailPosterNavCard(
                                        destination: .item(id: item.id),
                                        title: item.title,
                                        subtitle: LuneShellFormat.cardSubtitle(for: item),
                                        artworkPath: item.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges)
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
            let libraries = try await client.libraries()
            let kind = libraries.first(where: { $0.id == libraryID })?.kind.lowercased() ?? "movies"

            switch kind {
            case "shows":
                let series = try await client.series(
                    query: SeriesListQuery(libraryID: libraryID, sort: "recent")
                )
                entries = Array(series.prefix(30)).map { .series($0) }

            case "anime":
                async let seriesTask = client.series(
                    query: SeriesListQuery(libraryID: libraryID, sort: "recent")
                )
                async let itemsTask = client.items(
                    query: MediaListQuery(libraryID: libraryID, sort: "recent", limit: 30)
                )
                let (series, itemsResp) = try await (seriesTask, itemsTask)
                let merged = series.map { RecentEntry.series($0) }
                    + itemsResp.items.filter { $0.kind != "episode" }.map { RecentEntry.item($0) }
                entries = Array(merged.sorted { $0.addedAt > $1.addedAt }.prefix(30))

            default:
                let itemsResp = try await client.items(
                    query: MediaListQuery(libraryID: libraryID, sort: "recent", limit: 30)
                )
                entries = itemsResp.items
                    .filter { $0.kind != "episode" }
                    .map { .item($0) }
            }
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }

        isLoading = false
    }
}
