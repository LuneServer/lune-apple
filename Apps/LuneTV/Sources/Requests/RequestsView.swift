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

private enum DiscoverSortOption: String, CaseIterable, Sendable, Hashable {
    case popularity
    case rating
    case newest
    case upcoming

    var label: String {
        switch self {
        case .popularity: return "Most Popular"
        case .rating: return "Top Rated"
        case .newest: return "Newest"
        case .upcoming: return "Upcoming"
        }
    }
}

private enum DiscoverDateFilter: Sendable, Hashable {
    case any
    case last90Days
    case decade(Int)
    case year(Int)

    var label: String {
        switch self {
        case .any: return "Year"
        case .last90Days: return "Last 90d"
        case let .decade(d): return "\(d)s"
        case let .year(y): return String(y)
        }
    }

    var yearParam: Int? {
        if case let .year(y) = self { return y }
        return nil
    }

    func dateRangeParams(now: Date = Date()) -> (from: String, to: String)? {
        switch self {
        case .any, .year:
            return nil
        case .last90Days:
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd"
            let fromDate = now.addingTimeInterval(-90 * 86_400)
            return (formatter.string(from: fromDate), formatter.string(from: now))
        case let .decade(d):
            return ("\(d)-01-01", "\(d + 9)-12-31")
        }
    }
}

private struct DiscoverGenreOption: Identifiable, Sendable, Hashable {
    let id: Int
    let name: String
}

private struct DiscoverLanguageOption: Identifiable, Sendable, Hashable {
    let code: String
    let label: String
    var id: String { code }
}

private enum DiscoverFilterCatalog {
    static let movieGenres: [DiscoverGenreOption] = [
        .init(id: 28, name: "Action"),
        .init(id: 12, name: "Adventure"),
        .init(id: 16, name: "Animation"),
        .init(id: 35, name: "Comedy"),
        .init(id: 80, name: "Crime"),
        .init(id: 99, name: "Documentary"),
        .init(id: 18, name: "Drama"),
        .init(id: 10751, name: "Family"),
        .init(id: 14, name: "Fantasy"),
        .init(id: 36, name: "History"),
        .init(id: 27, name: "Horror"),
        .init(id: 10402, name: "Music"),
        .init(id: 9648, name: "Mystery"),
        .init(id: 10749, name: "Romance"),
        .init(id: 878, name: "Sci-Fi"),
        .init(id: 53, name: "Thriller"),
        .init(id: 10752, name: "War"),
        .init(id: 37, name: "Western")
    ]

    static let tvGenres: [DiscoverGenreOption] = [
        .init(id: 10759, name: "Action & Adventure"),
        .init(id: 16, name: "Animation"),
        .init(id: 35, name: "Comedy"),
        .init(id: 80, name: "Crime"),
        .init(id: 99, name: "Documentary"),
        .init(id: 18, name: "Drama"),
        .init(id: 10751, name: "Family"),
        .init(id: 10762, name: "Kids"),
        .init(id: 9648, name: "Mystery"),
        .init(id: 10765, name: "Sci-Fi & Fantasy"),
        .init(id: 10768, name: "War & Politics"),
        .init(id: 37, name: "Western")
    ]

    static let animeGenres: [DiscoverGenreOption] = tvGenres.filter { $0.id != 16 }

    static let languages: [DiscoverLanguageOption] = [
        .init(code: "en", label: "English"),
        .init(code: "ja", label: "Japanese"),
        .init(code: "ko", label: "Korean"),
        .init(code: "fr", label: "French"),
        .init(code: "es", label: "Spanish"),
        .init(code: "de", label: "German"),
        .init(code: "zh", label: "Chinese"),
        .init(code: "it", label: "Italian")
    ]

    static let decades: [Int] = [2020, 2010, 2000, 1990, 1980]

    static var years: [Int] {
        let maxYear = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1
        return Array((1970...max(1970, maxYear)).reversed())
    }

    static func genres(for tab: RequestsSectionTab) -> [DiscoverGenreOption] {
        switch tab {
        case .tv: return tvGenres
        case .anime: return animeGenres
        default: return movieGenres
        }
    }
}

private struct DiscoverFilterState: Sendable, Hashable {
    var sort: DiscoverSortOption = .popularity
    var genreID: Int?
    var dateFilter: DiscoverDateFilter = .any
    var minRating: Int?
    var language: String?

    var hasActiveFilters: Bool {
        sort != .popularity
            || genreID != nil
            || dateFilter != .any
            || minRating != nil
            || language != nil
    }

    mutating func reset() {
        sort = .popularity
        genreID = nil
        dateFilter = .any
        minRating = nil
        language = nil
    }
}

/// Native Apple TV Media Requests & TMDB Discover screen.
/// Shown only when `systemInfo.requests_enabled == true` and the user has request permissions.
struct RequestsView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate

    @State private var activeTab: RequestsSectionTab = .trending
    @State private var discoverFilters = DiscoverFilterState()
    @State private var hideInLibrary: Bool = false
    @State private var showSearchSheet: Bool = false
    @State private var pendingSearchSelection: AnnotatedDiscoverItem?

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
    @State private var pendingLibraryDestination: AppDestination?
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

    private var discoverReloadKey: String {
        "\(activeTab.rawValue)|\(discoverFilters.hashValue)|\(session.primaryRatingSource.rawValue)"
    }

    private var availableGenres: [DiscoverGenreOption] {
        DiscoverFilterCatalog.genres(for: activeTab)
    }

    private var selectedGenreName: String? {
        guard let genreID = discoverFilters.genreID else { return nil }
        return availableGenres.first(where: { $0.id == genreID })?.name
    }

    private var selectedLanguageLabel: String? {
        guard let code = discoverFilters.language else { return nil }
        return DiscoverFilterCatalog.languages.first(where: { $0.code == code })?.label
    }

    private var hasAnyDiscoverFilter: Bool {
        discoverFilters.hasActiveFilters || hideInLibrary
    }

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
                .padding(.top, 12)
                .padding(.bottom, 80)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
        .task(id: discoverReloadKey) {
            await loadCurrentTab()
        }
        .onChange(of: activeTab) { _, newTab in
            if let genreID = discoverFilters.genreID,
               !DiscoverFilterCatalog.genres(for: newTab).contains(where: { $0.id == genreID }) {
                discoverFilters.genreID = nil
            }
        }
        .onChange(of: hideInLibrary) { _, isHiding in
            if isHiding && activeTab.isDiscover && visibleDiscoverItems.isEmpty && hasMoreDiscoverPages {
                Task { await loadNextDiscoverPageIfNeeded() }
            }
        }
        .fullScreenCover(isPresented: $showSearchSheet, onDismiss: {
            if let picked = pendingSearchSelection {
                pendingSearchSelection = nil
                selectedDiscoverItem = picked
            }
        }) {
            RequestSearchSheet(
                onSelect: { item in
                    pendingSearchSelection = item
                    showSearchSheet = false
                }
            )
        }
        .sheet(item: $selectedDiscoverItem, onDismiss: {
            if let destination = pendingLibraryDestination {
                pendingLibraryDestination = nil
                navigate(destination)
            }
        }) { item in
            RequestDiscoverSheet(
                item: item,
                onOpenInLibrary: { destination in
                    // Defer pushing onto the NavigationStack until the sheet has finished
                    // dismissing; pushing mid-dismissal wedges tvOS's back transition & focus.
                    pendingLibraryDestination = destination
                    selectedDiscoverItem = nil
                },
                onRequestCreated: { created in
                    applyCreatedRequest(created)
                },
                onRequestCancelled: { requestID in
                    applyCancelledRequest(requestID: requestID)
                }
            )
            // A full-screen title page over its artwork: dark in both themes, like the item page.
            .luneCinemaBand()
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
            .luneCinemaBand()
        }
    }

    // MARK: - Header & Filter Bar

    private func tabLabel(for tab: RequestsSectionTab) -> String {
        guard pendingCount > 0 else { return tab.label }
        let badgeTab: RequestsSectionTab = isAdmin ? .allRequests : .myRequests
        return tab == badgeTab ? "\(tab.label) (\(pendingCount))" : tab.label
    }

    private var headerAndControls: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 14) {
                    HStack(spacing: 14) {
                        ForEach(availableTabs) { tab in
                            let isSelected = activeTab == tab
                            LuneSecondaryGlassButton(tabLabel(for: tab), isActive: isSelected) {
                                activeTab = tab
                            }
                        }

                        LuneSecondaryGlassButton("Search", systemImage: "magnifyingglass") {
                            showSearchSheet = true
                        }
                        .padding(.leading, 12)
                    }
                    .padding(.horizontal, LuneSpacing.tabRootGridInset)
                    .padding(.vertical, 10)
                }
            }
            .scrollClipDisabled()
            .focusSection()

            if activeTab.isDiscover {
                discoverFilterBar
            }
        }
    }

    private var discoverFilterBar: some View {
        let ratingSource = session.primaryRatingSource
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                // Sort picker
                FilterMenuPill(
                    title: discoverFilters.sort.label,
                    dialogTitle: "Sort By",
                    systemImage: "arrow.up.arrow.down",
                    isActive: discoverFilters.sort != .popularity
                ) {
                    ForEach(DiscoverSortOption.allCases, id: \.self) { option in
                        Button {
                            discoverFilters.sort = option
                        } label: {
                            if discoverFilters.sort == option {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                }

                // Genre picker
                FilterMenuPill(
                    title: selectedGenreName ?? "Genre",
                    dialogTitle: "Genre",
                    systemImage: "tag",
                    isActive: discoverFilters.genreID != nil
                ) {
                    Button("All Genres") { discoverFilters.genreID = nil }
                    ForEach(availableGenres) { genre in
                        Button {
                            discoverFilters.genreID = genre.id
                        } label: {
                            if discoverFilters.genreID == genre.id {
                                Label(genre.name, systemImage: "checkmark")
                            } else {
                                Text(genre.name)
                            }
                        }
                    }
                }

                // Year / Timeframe picker
                FilterMenuPill(
                    title: discoverFilters.dateFilter.label,
                    dialogTitle: "Year",
                    systemImage: "calendar",
                    isActive: discoverFilters.dateFilter != .any
                ) {
                    Button("Any Year") { discoverFilters.dateFilter = .any }
                    Button {
                        discoverFilters.dateFilter = .last90Days
                    } label: {
                        if discoverFilters.dateFilter == .last90Days {
                            Label("Last 90 Days", systemImage: "checkmark")
                        } else {
                            Text("Last 90 Days")
                        }
                    }
                    ForEach(DiscoverFilterCatalog.decades, id: \.self) { decade in
                        Button {
                            discoverFilters.dateFilter = .decade(decade)
                        } label: {
                            let label = "\(decade)s"
                            if discoverFilters.dateFilter == .decade(decade) {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                    ForEach(DiscoverFilterCatalog.years, id: \.self) { year in
                        Button {
                            discoverFilters.dateFilter = .year(year)
                        } label: {
                            if discoverFilters.dateFilter == .year(year) {
                                Label(String(year), systemImage: "checkmark")
                            } else {
                                Text(String(year))
                            }
                        }
                    }
                }

                // Minimum score picker
                FilterMenuPill(
                    title: discoverFilters.minRating.map(ratingSource.minimumScoreLabel) ?? "Score",
                    dialogTitle: "Minimum Score",
                    systemImage: "star",
                    isActive: discoverFilters.minRating != nil
                ) {
                    Button("Any Score") { discoverFilters.minRating = nil }
                    ForEach([7, 8, 9], id: \.self) { minimum in
                        Button {
                            discoverFilters.minRating = minimum
                        } label: {
                            if discoverFilters.minRating == minimum {
                                Label(ratingSource.minimumScoreLabel(minimum), systemImage: "checkmark")
                            } else {
                                Text(ratingSource.minimumScoreLabel(minimum))
                            }
                        }
                    }
                }

                // Original language picker
                FilterMenuPill(
                    title: selectedLanguageLabel ?? "Language",
                    dialogTitle: "Language",
                    systemImage: "globe",
                    isActive: discoverFilters.language != nil
                ) {
                    Button("Any Language") { discoverFilters.language = nil }
                    ForEach(DiscoverFilterCatalog.languages) { lang in
                        Button {
                            discoverFilters.language = lang.code
                        } label: {
                            if discoverFilters.language == lang.code {
                                Label(lang.label, systemImage: "checkmark")
                            } else {
                                Text(lang.label)
                            }
                        }
                    }
                }

                // Not in Library toggle
                LuneSecondaryGlassButton(
                    "Not in Library",
                    systemImage: hideInLibrary ? "checkmark.circle.fill" : "line.3.horizontal.decrease.circle",
                    isActive: hideInLibrary
                ) {
                    hideInLibrary.toggle()
                }

                if hasAnyDiscoverFilter {
                    LuneSecondaryGlassButton("Clear", systemImage: "xmark") {
                        discoverFilters.reset()
                        hideInLibrary = false
                    }
                }
            }
            .padding(.horizontal, LuneSpacing.tabRootGridInset)
            .padding(.vertical, 10)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    // MARK: - Discover Grid

    @ViewBuilder
    private var discoverGridContent: some View {
        if (isLoadingDiscover || isLoadingMore) && visibleDiscoverItems.isEmpty {
            loadingState("Discovering titles…")
        } else if visibleDiscoverItems.isEmpty {
            emptyState(
                title: hideInLibrary && !discoverItems.isEmpty ? "Everything Here is in Your Library" : "No Titles Found",
                message: hideInLibrary && !discoverItems.isEmpty
                    ? "Turn off \"Not in Library\" to see all matching titles."
                    : discoverFilters.hasActiveFilters
                        ? "Try adjusting or clearing your active filters."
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
                            badges: Self.discoverTypeBadges(for: item),
                            trailingBadges: Self.discoverRatingBadges(for: item, activeSources: session.activeRatingSources),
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
                // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
                .padding(.horizontal, LuneSpacing.tabRootGridInset)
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
            // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
            .padding(.horizontal, LuneSpacing.tabRootGridInset)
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
        Self.discoverSubtitleText(for: item)
    }

    fileprivate static func discoverSubtitleText(for item: AnnotatedDiscoverItem) -> String? {
        var parts: [String] = []
        if let year = item.year, year > 0 {
            parts.append(String(year))
        }
        if item.inLibrary {
            parts.append("In Library")
        } else if let status = item.requestStatus, !status.isEmpty {
            parts.append(statusLabel(for: status))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Top-left media type badge (`Movie`, `Series`, or `Anime`), matching lune-web.
    fileprivate static func discoverTypeBadges(for item: AnnotatedDiscoverItem) -> [LunePosterBadgeItem] {
        if item.isAnime {
            return [LunePosterBadgeItem(id: "type-anime", text: "Anime", style: .standard, systemImage: "sparkles")]
        }
        if item.mediaType == "tv" {
            return [LunePosterBadgeItem(id: "type-series", text: "Series", style: .standard, systemImage: "tv")]
        }
        return [LunePosterBadgeItem(id: "type-movie", text: "Movie", style: .standard, systemImage: "film")]
    }

    /// Top-right rating badge using the effective rating rule, matching lune-web.
    fileprivate static func discoverRatingBadges(
        for item: AnnotatedDiscoverItem,
        activeSources: [RatingSource]
    ) -> [LunePosterBadgeItem] {
        guard let score = LuneShellFormat.posterRating(
            rating: item.rating,
            ratingVotes: item.ratingVotes,
            externalRatings: item.externalRatings,
            activeSources: activeSources,
            isEpisode: false
        ) else {
            return []
        }
        return [LunePosterBadgeItem(rating: score)]
    }

    private static func statusLabel(for status: String) -> String {
        switch status.lowercased() {
        case "available": return "Available"
        case "approved", "processing": return "Approved"
        case "declined": return "Declined"
        default: return "Requested"
        }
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
        Self.statusBadge(for: status)
    }

    fileprivate static func statusBadge(for status: String) -> LunePosterBadgeItem {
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

    private func buildDiscoverQuery(tab: String, page: Int) -> DiscoverQuery {
        let range = discoverFilters.dateFilter.dateRangeParams()
        return DiscoverQuery(
            tab: tab,
            page: page,
            sort: discoverFilters.sort == .popularity ? nil : discoverFilters.sort.rawValue,
            genre: discoverFilters.genreID,
            year: discoverFilters.dateFilter.yearParam,
            dateFrom: range?.from,
            dateTo: range?.to,
            minRating: discoverFilters.minRating.map(Double.init),
            language: discoverFilters.language
        )
    }

    private func loadCurrentTab() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoadingMore = false
        errorMessage = nil
        if activeTab.isDiscover {
            isLoadingDiscover = true
            let query = buildDiscoverQuery(tab: activeTab.rawValue, page: 1)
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
                let query = buildDiscoverQuery(tab: tab, page: requested)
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
                        systemImage: "xmark.circle",
                        minHeight: 60
                    ) {
                        Task { await cancelRequest(id: reqID) }
                    }
                    .disabled(isSubmitting)
                    .focused($defaultFocus, equals: .primary)
                }

                LuneSecondaryGlassButton("Close", minHeight: 60) {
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

    private enum SheetFocus: Hashable { case primary }
    @FocusState private var defaultFocus: SheetFocus?

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            HStack(alignment: .center, spacing: 56) {
                LuneArtworkImage(path: request.posterURL, fallbackMarkSize: 56)
                    .frame(width: 280, height: 420)
                    .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                    .fixedSize()

                VStack(alignment: .leading, spacing: 20) {
                    LuneTelemetryPill(request.status.uppercased())
                        .fixedSize(horizontal: false, vertical: true)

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
                    .fixedSize(horizontal: false, vertical: true)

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
                                    systemImage: "trash",
                                    minHeight: 60
                                ) {
                                    Task { await deleteRequest() }
                                }
                                .disabled(isDeleting)
                            }
                            LunePrimaryButton("Done") {
                                dismiss()
                            }
                            .focused($defaultFocus, equals: .primary)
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
        .defaultFocus($defaultFocus, .primary)
        .onAppear {
            defaultFocus = .primary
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
    @State private var errorMessage: String?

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
                } else if let errorMessage, results.isEmpty {
                    VStack(spacing: 16) {
                        LuneHorizonMark(size: 52)
                        Text("Search Failed")
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                        Text(errorMessage)
                            .font(LuneFont.body)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 720)
                    }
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
                                    subtitle: RequestsView.discoverSubtitleText(for: item),
                                    artworkPath: item.posterURL,
                                    badges: RequestsView.discoverTypeBadges(for: item),
                                    trailingBadges: RequestsView.discoverRatingBadges(for: item, activeSources: session.activeRatingSources),
                                    isWatched: item.inLibrary
                                ) {
                                    onSelect(item)
                                }
                            }
                        }
                        // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
                        .padding(.horizontal, LuneSpacing.tabRootGridInset)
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
                    errorMessage = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                isSearching = true
                errorMessage = nil
                defer { isSearching = false }
                do {
                    let response = try await session.client.discoverRequests(
                        query: DiscoverQuery(tab: "trending", query: trimmed, page: 1)
                    )
                    guard !Task.isCancelled else { return }
                    results = response.results
                    hasSearched = true
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    results = []
                    hasSearched = true
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
