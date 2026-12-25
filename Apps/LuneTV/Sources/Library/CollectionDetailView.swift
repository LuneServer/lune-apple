import SwiftUI
import LuneKit
import LuneUI

/// Collection Detail screen with atmospheric hero backdrop, overview, and 6-column items grid.
struct CollectionDetailView: View {
    let collectionID: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var detail: CollectionDetailDTO?
    @State private var isLoading = true
    @State private var errorMessage: String?

    @FocusState private var isErrorBackFocused: Bool

    /// Height of the header (title, count, overview) and how far the page has scrolled: the dark
    /// artwork band is sized to the header and moves with it, so the grid below never scrolls
    /// over it (in Light mode its titles are dark ink).
    @State private var headerHeight: CGFloat = 0
    @State private var scroll = PageScroll()

    /// tvOS safe-area top inset: the header starts this far below the band's top edge.
    private let safeAreaTop: CGFloat = 60

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if let detail {
                contentView(detail)
            } else if isLoading {
                VStack(spacing: 20) {
                    ProgressView()
                        .tint(LuneColor.ink)
                    Text("Loading collection…")
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else {
                VStack(spacing: 24) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't load collection")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    if let errorMessage {
                        Text(errorMessage)
                            .font(LuneFont.body)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    GlassEffectContainer(spacing: 20) {
                        HStack(spacing: 20) {
                            LuneSecondaryGlassButton("Try again", systemImage: "arrow.clockwise") {
                                Task { await loadCollection() }
                            }
                            LuneSecondaryGlassButton("Go back", systemImage: "chevron.left") {
                                dismiss()
                            }
                            .focused($isErrorBackFocused)
                        }
                    }
                    .padding(.top, 8)
                }
                .padding(60)
                .onAppear {
                    isErrorBackFocused = true
                }
            }
        }
        .luneAmbientSource(detail.flatMap { $0.backdropURL ?? $0.items.first?.backdropURL ?? $0.posterURL })
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        .onExitCommand {
            dismiss()
        }
        .task(id: "\(collectionID)::\(router.libraryRefreshEpoch)") {
            await loadCollection()
        }
    }

    private func contentView(_ detail: CollectionDetailDTO) -> some View {
        // With no wide picture the header stands on the room its poster lights; the poster is
        // already beside the text.
        let backdropPath = detail.backdropURL ?? detail.items.first?.backdropURL

        return ZStack(alignment: .top) {
            // Full-bleed atmospheric backdrop behind the safe-area ScrollView so the
            // 6-column poster grid stays strictly inside the 1760pt safe area.
            if let backdropPath {
                LuneArtworkImage(
                    path: backdropPath,
                    contentMode: .fill,
                    alignment: .top,
                    fallbackMarkSize: 80
                )
                .frame(maxWidth: .infinity)
                .frame(height: max(headerHeight + safeAreaTop + 16, 1))
                .clipped()
                .overlay(LuneHeroScrim(leftScrim: .soft, includeTopVignette: true))
                .luneFadesIntoRoom()
                .luneCinemaBand(opensIntoRoom: true)
                .modifier(FollowsPageScroll(scroll: scroll))
                .ignoresSafeArea()
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 48) {
                    heroHeader(detail)
                        // On the artwork band, so it stays dark in Light mode too.
                        .environment(\.colorScheme, backdropPath == nil ? colorScheme : .dark)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }

                    if detail.items.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: LuneShellFormat.collectionsIcon)
                                .font(.system(size: 48, weight: .light))
                                .foregroundStyle(LuneColor.inkMuted)
                            Text("This collection has no titles yet.")
                                .font(LuneFont.body)
                                .foregroundStyle(LuneColor.inkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        LazyVGrid(columns: columns, spacing: 56) {
                            ForEach(detail.items) { item in
                                DetailPosterNavCard(
                                    destination: .item(id: item.id),
                                    title: item.title,
                                    subtitle: LuneShellFormat.cardSubtitle(for: item),
                                    artworkPath: item.posterURL,
                                    badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources)
                                )
                            }
                        }
                        // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
                        .padding(.horizontal, LuneSpacing.tabRootGridInset)
                    }
                }
                .padding(.bottom, 96)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                scroll.offset = max(0, offset)
            }
        }
    }

    private func heroHeader(_ detail: CollectionDetailDTO) -> some View {
        let count = detail.items.isEmpty ? detail.itemCount : detail.items.count
        let countLabel = count == 1 ? "1 title" : "\(count) titles"

        return HStack(alignment: .bottom, spacing: 44) {
            if let posterPath = detail.posterURL ?? detail.items.first?.posterURL {
                LuneArtworkImage(path: posterPath, alignment: .top, fallbackMarkSize: 56)
                    .frame(width: 240, height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
            }

            VStack(alignment: .leading, spacing: 18) {
                Text(detail.name)
                    .font(LuneFont.heroTitle)
                    .tracking(LuneFont.Tracking.heroTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(2)

                HStack(spacing: 12) {
                    LuneGlassPill(countLabel)
                }

                if let overview = detail.overview?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !overview.isEmpty {
                    ExpandableSynopsisButton(text: overview)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, LuneSpacing.tabRootGridInset)
        .padding(.top, 96)
        .padding(.bottom, 12)
        .focusSection()
    }

    private func loadCollection() async {
        if detail == nil {
            isLoading = true
        }
        errorMessage = nil

        do {
            let loaded = try await session.client.getCollection(id: collectionID)
            guard !Task.isCancelled else { return }
            detail = loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.plainMessage
        }

        isLoading = false
    }
}

/// How far a page has scrolled. Only `FollowsPageScroll` reads it, so a scroll moves the header's
/// picture without redrawing the grid on every frame.
@MainActor
@Observable
private final class PageScroll {
    var offset: CGFloat = 0
}

private struct FollowsPageScroll: ViewModifier {
    let scroll: PageScroll

    func body(content: Content) -> some View {
        content.offset(y: -scroll.offset)
    }
}
