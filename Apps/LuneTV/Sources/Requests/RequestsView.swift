import SwiftUI
import LuneKit
import LuneUI

private enum RequestsSectionTab: String, CaseIterable, Identifiable, Hashable {
    case trending
    case movies
    case tv
    case anime
    case myRequests
    case allRequests

    var id: String { rawValue }

    var label: String {
        switch self {
        case .trending: return "Trending"
        case .movies: return "Movies"
        case .tv: return "TV Shows"
        case .anime: return "Anime"
        case .myRequests: return "My Requests"
        case .allRequests: return "All Requests"
        }
    }

    var isDiscover: Bool {
        switch self {
        case .trending, .movies, .tv, .anime: return true
        case .myRequests, .allRequests: return false
        }
    }
}

/// Native Apple TV Media Requests & TMDB Discover screen.
/// Shown only when `systemInfo.requests_enabled == true` and the user has request permissions.
struct RequestsView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate

    @State private var activeTab: RequestsSectionTab = .trending
    @State private var hideInLibrary: Bool = false
    @State private var showSearchSheet: Bool = false

    @State private var discoverItems: [AnnotatedDiscoverItem] = []
    /// The Discover page to request next (the server's `next_page`, which can skip pages it
    /// already read into one response) and whether it exists.
    @State private var nextDiscoverPage: Int = 2
    @State private var serverHasMorePages: Bool = false
    @State private var isLoadingDiscover: Bool = false
    @State private var isLoadingMore: Bool = false
    /// Bumped on every tab reload so an in-flight `loadNextDiscoverPageIfNeeded()`
    /// from a previous tab can't append stale results to the fresh grid.
    @State private var loadGeneration: Int = 0

    /// Start fetching the next page once a card within this many entries of the
    /// end scrolls into view (two rows of the 6-column grid).
    private let prefetchThreshold = 12

    /// Most Discover pages one `loadNextDiscoverPageIfNeeded()` call fetches while looking
    /// for a visible card (empty or fully filtered pages).
    private let maxPagesPerLoad = 10

    private var hasMoreDiscoverPages: Bool {
        serverHasMorePages
    }

    @State private var requestsList: [MediaRequestDTO] = []
    @State private var pendingCount: Int = 0
    @State private var isLoadingRequests: Bool = false

    @State private var errorMessage: String?
    @State private var selectedDiscoverItem: AnnotatedDiscoverItem?
    @State private var selectedRequest: MediaRequestDTO?

    private var isAdmin: Bool {
        session.currentUser?.role == "admin"
    }

    private var availableTabs: [RequestsSectionTab] {
        var tabs: [RequestsSectionTab] = [.trending, .movies, .tv, .anime, .myRequests]
        if isAdmin {
            tabs.append(.allRequests)
        }
        return tabs
    }

    private var visibleDiscoverItems: [AnnotatedDiscoverItem] {
        guard hideInLibrary else { return discoverItems }
        return discoverItems.filter { !$0.inLibrary }
    }

    private let gridColumns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 36) {
                    headerAndControls

                    if let errorMessage, discoverItems.isEmpty && requestsList.isEmpty {
                        errorState(errorMessage)
                    } else if activeTab.isDiscover {
                        discoverGridContent
                    } else {
                        requestsGridContent
                    }
                }
                .padding(.top, 28)
                .padding(.bottom, 80)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
        .task(id: activeTab.rawValue) {
            await loadCurrentTab()
        }
        .onChange(of: hideInLibrary) { _, isHiding in
            if isHiding && activeTab.isDiscover && visibleDiscoverItems.isEmpty && hasMoreDiscoverPages {
                Task { await loadNextDiscoverPageIfNeeded() }
            }
        }
        .sheet(isPresented: $showSearchSheet) {
            RequestSearchSheet(
                onSelect: { item in
                    showSearchSheet = false
                    selectedDiscoverItem = item
                }
            )
        }
        .sheet(item: $selectedDiscoverItem) { item in
            RequestDiscoverSheet(
                item: item,
                onOpenInLibrary: { destination in
                    selectedDiscoverItem = nil
                    navigate(destination)
                },
                onRequestCreated: { created in
                    applyCreatedRequest(created)
                },
                onRequestCancelled: { requestID in
                    applyCancelledRequest(requestID: requestID)
                }
            )
        }
        .sheet(item: $selectedRequest) { req in
            ExistingRequestSheet(
                request: req,
                canDelete: req.status == "pending" || isAdmin,
                onDeleted: { deletedID in
                    selectedRequest = nil
                    applyCancelledRequest(requestID: deletedID)
                }
            )
        }
    }

    // MARK: - Header & Filter Bar

    private var headerAndControls: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("Requests")
                    .font(LuneFont.sectionTitle)
                    .tracking(LuneFont.Tracking.sectionTitle)
                    .foregroundStyle(LuneColor.ink)

                if pendingCount > 0 {
                    LuneTelemetryPill("\(pendingCount) Pending")
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 14) {
                    HStack(spacing: 14) {
                        ForEach(availableTabs) { tab in
                            let isSelected = activeTab == tab
                            LuneSecondaryGlassButton(tab.label, isActive: isSelected) {
                                activeTab = tab
                            }
                        }

                        if activeTab.isDiscover {
                            LuneSecondaryGlassButton(
                                "Not in Library",
                                systemImage: hideInLibrary ? "checkmark.circle.fill" : "line.3.horizontal.decrease.circle",
                                isActive: hideInLibrary
                            ) {
                                hideInLibrary.toggle()
                            }
                            .padding(.leading, 12)
                        }

                        LuneSecondaryGlassButton("Search", systemImage: "magnifyingglass") {
                            showSearchSheet = true
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 10)
                }
            }
            .scrollClipDisabled()
            .focusSection()
        }
    }

    // MARK: - Discover Grid

    @ViewBuilder
    private var discoverGridContent: some View {
        if (isLoadingDiscover || isLoadingMore) && visibleDiscoverItems.isEmpty {
            loadingState("Discovering titles…")
        } else if visibleDiscoverItems.isEmpty {
            emptyState(
                title: hideInLibrary ? "Everything Here is in Your Library" : "No Titles Found",
                message: hideInLibrary
                    ? "Turn off \"Not in Library\" to see all matching titles."
                    : "Try another category or search for a different title."
            )
        } else {
            VStack(alignment: .leading, spacing: 24) {
                let prefetchIDs = Set(visibleDiscoverItems.suffix(prefetchThreshold).map(\.id))
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 56) {
                    ForEach(visibleDiscoverItems) { item in
                        LunePosterCard(
                            title: item.title,
                            subtitle: discoverSubtitle(for: item),
                            artworkPath: item.posterURL,
                            badges: discoverBadges(for: item),
                            isWatched: item.inLibrary
                        ) {
                            selectedDiscoverItem = item
                        }
                        .onAppear {
                            if prefetchIDs.contains(item.id) {
                                Task { await loadNextDiscoverPageIfNeeded() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 80)
                .focusSection()

                // Non-focusable footer matching LibraryBrowseView so focus never drops.
                if hasMoreDiscoverPages {
                    HStack {
                        Spacer()
                        ProgressView()
                            .tint(LuneColor.inkSecondary)
                            .opacity(isLoadingMore ? 1 : 0)
                        Spacer()
                    }
                    .frame(height: 60)
                    .padding(.top, 12)
                }
            }
        }
    }

    // MARK: - My / All Requests Grid

    @ViewBuilder
    private var requestsGridContent: some View {
        if isLoadingRequests && requestsList.isEmpty {
            loadingState("Loading requests…")
        } else if requestsList.isEmpty {
            emptyState(
                title: activeTab == .allRequests ? "No Requests Yet" : "You Haven't Requested Anything Yet",
                message: "Browse Trending, Movies, TV Shows, or Anime above to request titles for your server."
            )
        } else {
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 56) {
                ForEach(requestsList) { req in
                    LunePosterCard(
                        title: req.title,
                        subtitle: requestSubtitle(for: req),
                        artworkPath: req.posterURL,
                        badges: [statusBadge(for: req.status)]
                    ) {
                        selectedRequest = req
                    }
                }
            }
            .padding(.horizontal, 80)
            .focusSection()
        }
    }

    // MARK: - States & Formatters

    private func loadingState(_ message: String) -> some View {
        VStack(spacing: 20) {
            ProgressView()
                .tint(LuneColor.inkSecondary)
            Text(message)
                .font(LuneFont.cardSubtitle)
                .foregroundStyle(LuneColor.inkSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 120)
    }

    private func emptyState(title: String, message: String) -> some View {
        VStack(spacing: 20) {
            LuneHorizonMark(size: 56)
            Text(title)
                .font(LuneFont.sectionTitle)
                .foregroundStyle(LuneColor.ink)
            Text(message)
                .font(LuneFont.body)
                .foregroundStyle(LuneColor.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 720)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 100)
    }

    private func errorState(_ message: String) -> some View {
        LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 40) {
            VStack(spacing: 20) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(LuneColor.warning)
                Text(message)
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.ink)
                    .multilineTextAlignment(.center)
                LunePrimaryButton("Try Again", systemImage: "arrow.clockwise") {
                    Task { await loadCurrentTab() }
                }
            }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
    }

    private func discoverSubtitle(for item: AnnotatedDiscoverItem) -> String? {
        var parts: [String] = []
        if let year = item.year, year > 0 {
            parts.append(String(year))
        }
        if item.isAnime {
            parts.append("Anime")
        } else {
            parts.append(item.mediaType == "tv" ? "Series" : "Movie")
        }
        // Same effective rating rule as library posters: the user's selected sources first,
        // else TMDB when it has enough votes; always labelled with its source.
        if let score = LuneShellFormat.posterRating(
            rating: item.rating,
            ratingVotes: item.ratingVotes,
            externalRatings: item.externalRatings,
            activeSources: session.activeRatingSources,
            isEpisode: false
        ) {
            parts.append(score.plainText)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func discoverBadges(for item: AnnotatedDiscoverItem) -> [LunePosterBadgeItem] {
        if item.inLibrary {
            return [LunePosterBadgeItem(text: "IN LIBRARY", style: .standard)]
        }
        if let status = item.requestStatus, !status.isEmpty {
            return [statusBadge(for: status)]
        }
        return []
    }

    private func requestSubtitle(for req: MediaRequestDTO) -> String? {
        var parts: [String] = []
        if let year = req.year, year > 0 {
            parts.append(String(year))
        }
        if activeTab == .allRequests && !req.displayName.isEmpty {
            parts.append(req.displayName)
        } else {
            parts.append(req.isAnime ? "Anime" : (req.mediaType == "tv" ? "Series" : "Movie"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func statusBadge(for status: String) -> LunePosterBadgeItem {
        switch status.lowercased() {
        case "available":
            return LunePosterBadgeItem(text: "AVAILABLE", style: .standard)
        case "approved", "processing":
            return LunePosterBadgeItem(text: "APPROVED", style: .telemetry)
        case "declined":
            return LunePosterBadgeItem(text: "DECLINED", style: .standard)
        default:
            return LunePosterBadgeItem(text: "REQUESTED", style: .telemetry)
        }
    }

    // MARK: - Data Loading

    private func loadCurrentTab() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoadingMore = false
        errorMessage = nil
        if activeTab.isDiscover {
            isLoadingDiscover = true
            let query = DiscoverQuery(
                tab: activeTab.rawValue,
                page: 1
            )
            do {
                let result = try await session.client.discoverRequests(query: query)
                guard generation == loadGeneration else { return }
                discoverItems = result.results
                nextDiscoverPage = result.resolvedNextPage(requested: 1)
                serverHasMorePages = result.resolvedHasMore
            } catch is CancellationError {
                return
            } catch {
                guard generation == loadGeneration else { return }
                errorMessage = error.localizedDescription
            }
            if generation == loadGeneration {
                isLoadingDiscover = false
                // A short or empty first page (or one that is all in-library under
                // "Not in Library") must not end the list while more pages exist.
                if visibleDiscoverItems.isEmpty && hasMoreDiscoverPages {
                    await loadNextDiscoverPageIfNeeded()
                }
            }
        } else {
            isLoadingRequests = true
            defer {
                if generation == loadGeneration {
                    isLoadingRequests = false
                }
            }
            let scope = activeTab == .allRequests ? "all" : "mine"
            do {
                let response = try await session.client.listRequests(scope: scope, limit: 100)
                guard generation == loadGeneration else { return }
                requestsList = response.requests
                pendingCount = response.pendingCount
            } catch is CancellationError {
                return
            } catch {
                guard generation == loadGeneration else { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadNextDiscoverPageIfNeeded() async {
        guard hasMoreDiscoverPages, !isLoadingMore, !isLoadingDiscover else { return }
        isLoadingMore = true
        let generation = loadGeneration
        let tab = activeTab.rawValue

        do {
            // Keep paging while the server has more (`has_more`, else `page < total_pages`) until at least one visible card
            // is appended, so short or empty pages (the server can drop titles from a
            // TMDB page), already-in-library pages under "Not in Library", or
            // duplicates don't stall infinite scroll. Capped per call so a long run
            // of empty pages can't spin; the next card that scrolls into view continues.
            var fetched = 0
            while hasMoreDiscoverPages && fetched < maxPagesPerLoad {
                fetched += 1
                let requested = nextDiscoverPage
                let query = DiscoverQuery(
                    tab: tab,
                    page: requested
                )
                let result = try await session.client.discoverRequests(query: query)
                guard generation == loadGeneration else { return }
                // Follow the server's next_page; never step backwards or stall.
                nextDiscoverPage = result.resolvedNextPage(requested: requested)
                serverHasMorePages = result.resolvedHasMore
                let existingIDs = Set(discoverItems.map(\.id))
                let appended = result.results.filter { !existingIDs.contains($0.id) }
                discoverItems.append(contentsOf: appended)
                let visibleAdded = hideInLibrary ? appended.filter { !$0.inLibrary } : appended
                if !visibleAdded.isEmpty { break }
            }
        } catch {
            // Keep existing items on pagination failure; the next card that
            // scrolls into view retries.
        }

        if generation == loadGeneration {
            isLoadingMore = false
        }
    }

    private func applyCreatedRequest(_ created: MediaRequestDTO) {
        discoverItems = discoverItems.map { item in
            guard item.tmdbID == created.tmdbID && item.mediaType == created.mediaType else {
                return item
            }
            return AnnotatedDiscoverItem(
                mediaType: item.mediaType,
                tmdbID: item.tmdbID,
                title: item.title,
                originalTitle: item.originalTitle,
                year: item.year,
                overview: item.overview,
                posterURL: item.posterURL,
                backdropURL: item.backdropURL,
                rating: item.rating,
                ratingVotes: item.ratingVotes,
                externalRatings: item.externalRatings,
                isAnime: item.isAnime,
                inLibrary: item.inLibrary,
                libraryItemID: item.libraryItemID,
                libraryID: item.libraryID,
                librarySeriesTitle: item.librarySeriesTitle,
                requestID: created.id,
                requestStatus: created.status
            )
        }
        if created.status == "pending" {
            pendingCount += 1
        }
        if let selected = selectedDiscoverItem,
           selected.tmdbID == created.tmdbID && selected.mediaType == created.mediaType {
            selectedDiscoverItem = discoverItems.first(where: { $0.id == selected.id })
        }
    }

    private func applyCancelledRequest(requestID: String) {
        discoverItems = discoverItems.map { item in
            guard item.requestID == requestID else { return item }
            return AnnotatedDiscoverItem(
                mediaType: item.mediaType,
                tmdbID: item.tmdbID,
                title: item.title,
                originalTitle: item.originalTitle,
                year: item.year,
                overview: item.overview,
                posterURL: item.posterURL,
                backdropURL: item.backdropURL,
                rating: item.rating,
                ratingVotes: item.ratingVotes,
                externalRatings: item.externalRatings,
                isAnime: item.isAnime,
                inLibrary: item.inLibrary,
                libraryItemID: item.libraryItemID,
                libraryID: item.libraryID,
                librarySeriesTitle: item.librarySeriesTitle,
                requestID: nil,
                requestStatus: nil
            )
        }
        requestsList.removeAll { $0.id == requestID }
        pendingCount = max(0, pendingCount - 1)
    }
}

// MARK: - Request Confirmation Sheet

private struct RequestDiscoverSheet: View {
    let item: AnnotatedDiscoverItem
    let onOpenInLibrary: (AppDestination) -> Void
    let onRequestCreated: (MediaRequestDTO) -> Void
    let onRequestCancelled: (String) -> Void

    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var currentStatus: String?
    @State private var currentRequestID: String?

    private enum SheetFocus: Hashable { case primary }
    @FocusState private var defaultFocus: SheetFocus?

    init(
        item: AnnotatedDiscoverItem,
        onOpenInLibrary: @escaping (AppDestination) -> Void,
        onRequestCreated: @escaping (MediaRequestDTO) -> Void,
        onRequestCancelled: @escaping (String) -> Void
    ) {
        self.item = item
        self.onOpenInLibrary = onOpenInLibrary
        self.onRequestCreated = onRequestCreated
        self.onRequestCancelled = onRequestCancelled
        _currentStatus = State(initialValue: item.requestStatus)
        _currentRequestID = State(initialValue: item.requestID)
    }

    private var libraryDestination: AppDestination? {
        if let libID = item.libraryID, let seriesTitle = item.librarySeriesTitle, !seriesTitle.isEmpty {
            return .series(libraryID: libID, title: seriesTitle)
        }
        if let itemID = item.libraryItemID, !itemID.isEmpty {
            return .item(id: itemID)
        }
        return nil
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if let backdrop = item.backdropURL ?? item.posterURL {
                LuneArtworkImage(path: backdrop, contentMode: .fill, fallbackMarkSize: 72)
                    .ignoresSafeArea()
                    .opacity(0.35)
                    .overlay(LuneHeroScrim(includeLeftScrim: true, includeTopVignette: true).ignoresSafeArea())
            }

            // Layout: the poster and the header (type, title, original title, meta row) size to
            // their content and are never compressed; the overview is shown in full and takes only
            // the height left over, scrolling (focusable, Siri Remote swipes) only when it would
            // not fit, so the header and the Request/Close buttons always stay on screen.
            HStack(alignment: .center, spacing: 56) {
                LuneArtworkImage(path: item.posterURL, fallbackMarkSize: 56)
                    .frame(width: 300, height: 450)
                    .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                    .shadow(color: .black.opacity(0.6), radius: 28, y: 14)
                    .fixedSize()

                VStack(alignment: .leading, spacing: 28) {
                    header
                        .fixedSize(horizontal: false, vertical: true)

                    if let overview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !overview.isEmpty {
                        ScrollingOverviewText(text: overview)
                            .frame(maxWidth: 820, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 20) {
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(LuneColor.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        actionButtons
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 860, alignment: .leading)
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 60)
        }
        .defaultFocus($defaultFocus, .primary)
        .onAppear {
            defaultFocus = .primary
        }
    }

    private var showsOriginalTitle: Bool {
        guard let original = item.originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !original.isEmpty else { return false }
        return original.localizedCaseInsensitiveCompare(item.title) != .orderedSame
    }

    /// Type eyebrow, title, original title and the year / ratings / status row.
    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(item.isAnime ? "ANIME" : (item.mediaType == "tv" ? "TV SERIES" : "MOVIE"))
                .font(LuneFont.pill)
                .tracking(1.6)
                .foregroundStyle(LuneColor.inkSecondary)

            VStack(alignment: .leading, spacing: 6) {
                Text(item.title)
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(2)

                if showsOriginalTitle, let original = item.originalTitle {
                    Text(original)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .center, spacing: 14) {
                if let year = item.year, year > 0 {
                    Text(String(year))
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                }
                let ratingBadges = LuneShellFormat.ratingBadges(
                    rating: item.rating,
                    ratingVotes: item.ratingVotes,
                    externalRatings: item.externalRatings,
                    activeSources: session.activeRatingSources,
                    isEpisode: false
                )
                if !ratingBadges.isEmpty {
                    LuneRatingBadgesView(items: ratingBadges)
                }
                if item.inLibrary {
                    LuneGlassPill("In Library", systemImage: "checkmark.circle.fill", foregroundColor: LuneColor.healthy)
                } else if let status = currentStatus, !status.isEmpty {
                    LuneTelemetryPill(status.capitalized)
                }
            }
            .fixedSize()
        }
    }

    private var actionButtons: some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 20) {
                if item.inLibrary, let dest = libraryDestination {
                    LunePrimaryButton("Open in Library", systemImage: "play.fill") {
                        onOpenInLibrary(dest)
                    }
                    .focused($defaultFocus, equals: .primary)
                } else if currentStatus == nil {
                    LunePrimaryButton(
                        isSubmitting ? "Requesting…" : "Request Title",
                        systemImage: "plus"
                    ) {
                        Task { await submitRequest() }
                    }
                    .disabled(isSubmitting)
                    .focused($defaultFocus, equals: .primary)
                } else if currentStatus == "pending", let reqID = currentRequestID {
                    LuneSecondaryGlassButton(
                        isSubmitting ? "Cancelling…" : "Cancel Request",
                        systemImage: "xmark.circle"
                    ) {
                        Task { await cancelRequest(id: reqID) }
                    }
                    .disabled(isSubmitting)
                    .focused($defaultFocus, equals: .primary)
                }

                LuneSecondaryGlassButton("Close") {
                    dismiss()
                }
            }
        }
        .focusSection()
    }

    private func submitRequest() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            let created = try await session.client.createRequest(
                mediaType: item.mediaType,
                tmdbID: item.tmdbID,
                isAnime: item.isAnime
            )
            currentStatus = created.status
            currentRequestID = created.id
            onRequestCreated(created)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func cancelRequest(id: String) async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            try await session.client.deleteRequest(id: id)
            currentStatus = nil
            currentRequestID = nil
            onRequestCancelled(id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Existing Request Detail Sheet

private struct ExistingRequestSheet: View {
    let request: MediaRequestDTO
    let canDelete: Bool
    let onDeleted: (String) -> Void

    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var isDeleting = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            HStack(alignment: .center, spacing: 56) {
                LuneArtworkImage(path: request.posterURL, fallbackMarkSize: 56)
                    .frame(width: 280, height: 420)
                    .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))

                VStack(alignment: .leading, spacing: 20) {
                    LuneTelemetryPill(request.status.uppercased())

                    Text(request.title)
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(LuneColor.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 14) {
                        if let year = request.year, year > 0 {
                            Text(String(year))
                                .font(LuneFont.cardSubtitle)
                                .foregroundStyle(LuneColor.inkSecondary)
                                .luneTabular()
                        }
                        Text("Requested by \(request.displayName)")
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }

                    if let note = request.statusNote, !note.isEmpty {
                        Text(note)
                            .font(LuneFont.body)
                            .foregroundStyle(LuneColor.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let overview = request.overview?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !overview.isEmpty {
                        // Full overview; scrolls (focusable) only when it would not fit.
                        ScrollingOverviewText(text: overview)
                            .frame(maxWidth: 780, alignment: .leading)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(LuneColor.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    GlassEffectContainer(spacing: 20) {
                        HStack(spacing: 20) {
                            if canDelete {
                                LuneSecondaryGlassButton(
                                    isDeleting ? "Removing…" : "Remove Request",
                                    systemImage: "trash"
                                ) {
                                    Task { await deleteRequest() }
                                }
                                .disabled(isDeleting)
                            }
                            LunePrimaryButton("Done") {
                                dismiss()
                            }
                        }
                    }
                    .padding(.top, 12)
                    .fixedSize(horizontal: false, vertical: true)
                    .focusSection()
                }
                .frame(maxWidth: 820, alignment: .leading)
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 60)
        }
    }

    private func deleteRequest() async {
        isDeleting = true
        errorMessage = nil
        defer { isDeleting = false }
        do {
            try await session.client.deleteRequest(id: request.id)
            onDeleted(request.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Dedicated TMDB Request Search Sheet

private struct RequestSearchSheet: View {
    let onSelect: (AnnotatedDiscoverItem) -> Void

    @Environment(AuthSession.self) private var session
    @State private var query: String = ""
    @State private var results: [AnnotatedDiscoverItem] = []
    @State private var isSearching = false
    @State private var hasSearched = false

    private let gridColumns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    var body: some View {
        NavigationStack {
            ZStack {
                LuneColor.canvas.ignoresSafeArea()

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(spacing: 16) {
                        LuneHorizonMark(size: 52)
                        Text("Search for a Movie, Show, or Anime")
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                        Text("Type or dictate a title above to request it for your Lune server.")
                            .font(LuneFont.body)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                } else if isSearching && results.isEmpty {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                } else if hasSearched && results.isEmpty {
                    VStack(spacing: 16) {
                        LuneHorizonMark(size: 52)
                        Text("No Matches Found")
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                    }
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 56) {
                            ForEach(results) { item in
                                LunePosterCard(
                                    title: item.title,
                                    subtitle: item.year.map(String.init),
                                    artworkPath: item.posterURL,
                                    isWatched: item.inLibrary
                                ) {
                                    onSelect(item)
                                }
                            }
                        }
                        .padding(.horizontal, 80)
                        .padding(.vertical, 32)
                    }
                }
            }
            .searchable(text: $query, prompt: "Search movies, shows, or anime to request")
            .task(id: query) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    results = []
                    hasSearched = false
                    return
                }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                isSearching = true
                defer { isSearching = false }
                if let response = try? await session.client.discoverRequests(
                    query: DiscoverQuery(tab: "search", query: trimmed, page: 1)
                ) {
                    results = response.results
                    hasSearched = true
                }
            }
        }
    }
}
