import Foundation
import LuneKit
import LuneUI

// Media Requests & TMDB Discover, shared by the Apple TV and iPhone/iPad apps: the section tabs,
// the Discover filter catalog and state, card labels and badges, and `RequestsBrowseModel`,
// which loads and pages Discover and the request lists. Each app only draws it.

enum RequestsSectionTab: String, CaseIterable, Identifiable, Hashable {
    case trending
    case movies
    case tv
    case anime
    case myRequests
    /// Admins only: what is waiting for a yes or no.
    case toApprove
    case allRequests

    var id: String { rawValue }

    var label: String {
        switch self {
        case .trending: return "Trending"
        case .movies: return "Movies"
        case .tv: return "TV shows"
        case .anime: return "Anime"
        case .myRequests: return "My requests"
        case .toApprove: return "To approve"
        case .allRequests: return "All requests"
        }
    }

    var isDiscover: Bool {
        switch self {
        case .trending, .movies, .tv, .anime: return true
        case .myRequests, .toApprove, .allRequests: return false
        }
    }
}

enum DiscoverSortOption: String, CaseIterable, Sendable, Hashable {
    case popularity
    case rating
    case newest
    case upcoming

    var label: String {
        switch self {
        case .popularity: return "Most popular"
        case .rating: return "Top rated"
        case .newest: return "Newest"
        case .upcoming: return "Upcoming"
        }
    }
}

enum DiscoverDateFilter: Sendable, Hashable {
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

struct DiscoverGenreOption: Identifiable, Sendable, Hashable {
    let id: Int
    let name: String
}

struct DiscoverLanguageOption: Identifiable, Sendable, Hashable {
    let code: String
    let label: String
    var id: String { code }
}

enum DiscoverFilterCatalog {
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

struct DiscoverFilterState: Sendable, Hashable {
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

// MARK: - Card Labels & Badges

enum RequestsFormat {
    /// "2024 · In library", or where the request stands once it has been asked for.
    static func discoverSubtitle(for item: AnnotatedDiscoverItem, isAdmin: Bool) -> String? {
        let year = item.year.flatMap { $0 > 0 ? String($0) : nil }
        if item.inLibrary { return [year, "In library"].compactMap(\.self).joined(separator: " · ") }
        if let status = item.requestStatus, !status.isEmpty {
            return RequestWords.discoverText(status: status, isAdmin: isAdmin).label
        }
        return year
    }

    /// Top-left media type badge (`Movie`, `Series`, or `Anime`), matching lune-web.
    static func typeBadges(for item: AnnotatedDiscoverItem) -> [LunePosterBadgeItem] {
        if item.isAnime {
            return [LunePosterBadgeItem(id: "type-anime", text: "Anime", style: .standard, systemImage: LuneShellFormat.animeIcon)]
        }
        if item.mediaType == "tv" {
            return [LunePosterBadgeItem(id: "type-series", text: "Series", style: .standard, systemImage: LuneShellFormat.showsIcon)]
        }
        return [LunePosterBadgeItem(id: "type-movie", text: "Movie", style: .standard, systemImage: LuneShellFormat.moviesIcon)]
    }

    /// Top-right rating badge using the effective rating rule, matching lune-web.
    static func ratingBadges(for item: AnnotatedDiscoverItem, activeSources: [RatingSource]) -> [LunePosterBadgeItem] {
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

    /// Where a request stands, for whoever reads the list it is in.
    static func statusText(for request: MediaRequestDTO, in tab: RequestsSectionTab) -> RequestStatusText {
        tab == .myRequests ? request.requesterText() : request.adminText()
    }

    /// The line under a request's poster: where it stands, after who asked on the admin's lists.
    static func requestSubtitle(for request: MediaRequestDTO, in tab: RequestsSectionTab) -> String {
        let name = request.displayName.isEmpty ? request.username : request.displayName
        switch tab {
        case .toApprove: return name
        case .allRequests: return "\(name) · \(request.adminText().label)"
        default: return request.requesterText().label
        }
    }

    /// The downloader is working on it right now: the one live request state, so the one badge.
    static func liveBadge(for request: MediaRequestDTO) -> [LunePosterBadgeItem] {
        request.status == "processing" ? [LunePosterBadgeItem(text: "Downloading", style: .live)] : []
    }

    /// `Anime`, `TV series` or `Movie`, for the meta line (never an uppercase kicker).
    static func typeLabel(for item: AnnotatedDiscoverItem) -> String {
        item.isAnime ? "Anime" : (item.mediaType == "tv" ? "TV series" : "Movie")
    }

    /// Where "Open in Library" goes for a title the server already has.
    static func libraryDestination(for item: AnnotatedDiscoverItem) -> AppDestination? {
        if let libID = item.libraryID, let seriesTitle = item.librarySeriesTitle, !seriesTitle.isEmpty {
            return .series(libraryID: libID, title: seriesTitle)
        }
        if let itemID = item.libraryItemID, !itemID.isEmpty {
            return .item(id: itemID)
        }
        return nil
    }

    static func showsOriginalTitle(for item: AnnotatedDiscoverItem) -> Bool {
        guard let original = item.originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !original.isEmpty else { return false }
        return original.localizedCaseInsensitiveCompare(item.title) != .orderedSame
    }
}

extension AnnotatedDiscoverItem {
    /// The same title with its request state replaced (after a request is made or cancelled).
    func withRequest(id: String?, status: String?) -> AnnotatedDiscoverItem {
        AnnotatedDiscoverItem(
            mediaType: mediaType,
            tmdbID: tmdbID,
            title: title,
            originalTitle: originalTitle,
            year: year,
            overview: overview,
            posterURL: posterURL,
            backdropURL: backdropURL,
            rating: rating,
            ratingVotes: ratingVotes,
            externalRatings: externalRatings,
            isAnime: isAnime,
            inLibrary: inLibrary,
            libraryItemID: libraryItemID,
            libraryID: libraryID,
            librarySeriesTitle: librarySeriesTitle,
            requestID: id,
            requestStatus: status
        )
    }
}

// MARK: - Browse Model

/// Discover grid + the request lists' state: loading, server-driven infinite scroll (following
/// `next_page`), the "Not in library" filter, and optimistic updates after a request is made or
/// cancelled.
@MainActor
@Observable
final class RequestsBrowseModel {
    var activeTab: RequestsSectionTab = .trending {
        didSet {
            // A genre the new tab doesn't offer (TV and movie genre IDs differ) is dropped.
            if let genreID = filters.genreID,
               !DiscoverFilterCatalog.genres(for: activeTab).contains(where: { $0.id == genreID }) {
                filters.genreID = nil
            }
        }
    }
    var filters = DiscoverFilterState()
    var hideInLibrary = false

    private(set) var discoverItems: [AnnotatedDiscoverItem] = []
    private(set) var requestsList: [MediaRequestDTO] = []
    private(set) var pendingCount = 0
    private(set) var isLoadingDiscover = false
    private(set) var isLoadingMore = false
    private(set) var isLoadingRequests = false
    private(set) var errorMessage: String?
    /// The titles on screen belong to the tab or filters before these.
    private(set) var isReplacing = false
    private(set) var hasMoreRequests = false
    private(set) var loadMoreFailed = false
    /// What `discoverItems` / `requestsList` were loaded for.
    private var loadedDiscoverKey: String?
    private var loadedRequestsTab: RequestsSectionTab?
    private var discoverLoadedAt = Date.distantPast
    /// Coming back to Discover within this long keeps the pages (and the place) it had.
    private static let discoverFreshSeconds: TimeInterval = 600
    private static let requestsPageSize = 200
    /// Where the next page of requests starts.
    private var requestsOffset = 0

    /// The Discover page to request next (the server's `next_page`, which can skip pages it
    /// already read into one response) and whether it exists.
    private var nextDiscoverPage = 2
    private(set) var hasMoreDiscoverPages = false
    /// Bumped on every reload so an in-flight page from a previous tab can't append stale results.
    private var loadGeneration = 0

    /// Start fetching the next page once a card this close to the end scrolls into view.
    static let prefetchThreshold = 12
    /// Most Discover pages one `loadNextPageIfNeeded` call fetches while looking for a visible
    /// card (empty or fully filtered pages).
    static let maxPagesPerLoad = 10

    func availableTabs(isAdmin: Bool) -> [RequestsSectionTab] {
        var tabs: [RequestsSectionTab] = [.trending, .movies, .tv, .anime, .myRequests]
        if isAdmin { tabs += [.toApprove, .allRequests] }
        return tabs
    }

    /// "To approve (3)": pending requests count on the admin's tab, or on the user's own list.
    func tabLabel(for tab: RequestsSectionTab, isAdmin: Bool) -> String {
        guard pendingCount > 0 else { return tab.label }
        let badgeTab: RequestsSectionTab = isAdmin ? .toApprove : .myRequests
        return tab == badgeTab ? "\(tab.label) (\(pendingCount))" : tab.label
    }

    /// Whether the tab on screen has nothing to show.
    var isEmpty: Bool { activeTab.isDiscover ? discoverItems.isEmpty : requestsList.isEmpty }

    var visibleDiscoverItems: [AnnotatedDiscoverItem] {
        guard hideInLibrary else { return discoverItems }
        return discoverItems.filter { !$0.inLibrary }
    }

    var availableGenres: [DiscoverGenreOption] {
        DiscoverFilterCatalog.genres(for: activeTab)
    }

    var selectedGenreName: String? {
        guard let genreID = filters.genreID else { return nil }
        return availableGenres.first(where: { $0.id == genreID })?.name
    }

    var selectedLanguageLabel: String? {
        guard let code = filters.language else { return nil }
        return DiscoverFilterCatalog.languages.first(where: { $0.code == code })?.label
    }

    var hasAnyDiscoverFilter: Bool {
        filters.hasActiveFilters || hideInLibrary
    }

    func clearFilters() {
        filters.reset()
        hideInLibrary = false
    }

    /// Changes whenever the grid must reload (tab, filters or the rating source used by Score).
    func reloadKey(ratingSource: RatingSource) -> String {
        "\(activeTab.rawValue)|\(filters.hashValue)|\(ratingSource.rawValue)"
    }

    /// Empty-state wording for the Discover grid.
    var discoverEmptyState: (title: String, message: String) {
        if hideInLibrary && !discoverItems.isEmpty {
            return ("Everything here is in your library", "Turn off \"Not in library\" to see all matching titles.")
        }
        return (
            "No titles found",
            filters.hasActiveFilters
                ? "Try adjusting or clearing your active filters."
                : "Try another category or search for a different title."
        )
    }

    var requestsEmptyState: (title: String, message: String) {
        switch activeTab {
        case .toApprove: ("Nothing to approve", "New requests from people on your server appear here.")
        case .allRequests: ("No requests yet", "What people on your server ask for appears here.")
        default: (
            "You haven't requested anything yet",
            "Browse Trending, Movies, TV shows or Anime above to request titles for your server."
        )
        }
    }

    struct RequestGroup: Identifiable {
        /// nil on the admin's lists, which aren't divided.
        let section: RequestSection?
        let requests: [MediaRequestDTO]
        var id: String { section?.title ?? "all" }
    }

    /// The loaded requests as they are listed: the viewer's own by where they stand.
    var requestGroups: [RequestGroup] {
        guard activeTab == .myRequests else { return [RequestGroup(section: nil, requests: requestsList)] }
        let current = RequestWords.withoutReplaced(requestsList)
        return RequestSection.allCases.compactMap { section in
            let requests = current.filter { RequestSection(status: $0.status) == section }
            return requests.isEmpty ? nil : RequestGroup(section: section, requests: requests)
        }
    }

    private func discoverQuery(tab: String, page: Int) -> DiscoverQuery {
        let range = filters.dateFilter.dateRangeParams()
        return DiscoverQuery(
            tab: tab,
            page: page,
            sort: filters.sort == .popularity ? nil : filters.sort.rawValue,
            genre: filters.genreID,
            year: filters.dateFilter.yearParam,
            dateFrom: range?.from,
            dateTo: range?.to,
            minRating: filters.minRating.map(Double.init),
            language: filters.language
        )
    }

    /// Loads the tab on screen. Titles of another tab or filter stay, dimmed, until the new ones are
    /// here; if they can't be loaded, they go, so an old answer never looks like the new one.
    func loadCurrentTab(client: LuneClient, ratingSource: RatingSource, force: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoadingMore = false
        loadMoreFailed = false
        errorMessage = nil
        isLoadingDiscover = false
        isLoadingRequests = false
        isReplacing = false
        if activeTab.isDiscover {
            let key = "\(activeTab.rawValue)|\(filters.hashValue)|\(ratingSource.rawValue)"
            if !force, key == loadedDiscoverKey, !discoverItems.isEmpty,
               Date().timeIntervalSince(discoverLoadedAt) < Self.discoverFreshSeconds { return }
            isLoadingDiscover = true
            isReplacing = key != loadedDiscoverKey && !discoverItems.isEmpty
            let query = discoverQuery(tab: activeTab.rawValue, page: 1)
            do {
                let result = try await client.discoverRequests(query: query)
                guard generation == loadGeneration else { return }
                discoverItems = result.results
                loadedDiscoverKey = key
                discoverLoadedAt = Date()
                isReplacing = false
                nextDiscoverPage = result.resolvedNextPage(requested: 1)
                hasMoreDiscoverPages = result.resolvedHasMore
            } catch is CancellationError {
                return
            } catch {
                guard generation == loadGeneration else { return }
                errorMessage = error.plainMessage
                if key != loadedDiscoverKey {
                    discoverItems = []
                    hasMoreDiscoverPages = false
                    loadedDiscoverKey = nil
                }
                isReplacing = false
            }
            if generation == loadGeneration {
                isLoadingDiscover = false
                // A short or empty first page (or one that is all in-library under
                // "Not in library") must not end the list while more pages exist.
                if visibleDiscoverItems.isEmpty && hasMoreDiscoverPages {
                    await loadNextPageIfNeeded(client: client)
                }
            }
        } else {
            isLoadingRequests = true
            let tab = activeTab
            // The two lists hold different people's requests: never show one under the other's name.
            if loadedRequestsTab != tab { requestsList = [] }
            defer {
                if generation == loadGeneration { isLoadingRequests = false }
            }
            do {
                // As many as are on screen, so a refresh keeps the place.
                var loaded: [MediaRequestDTO] = []
                var pending = 0
                var more = true
                while more, loaded.count < max(1, requestsList.count) {
                    let page = try await requestsPage(client, tab: tab, offset: loaded.count)
                    guard generation == loadGeneration else { return }
                    loaded += page.requests
                    pending = page.pendingCount
                    more = page.hasMore == true && !page.requests.isEmpty
                }
                requestsList = Self.unique(loaded)
                requestsOffset = loaded.count
                hasMoreRequests = more
                pendingCount = pending
                loadedRequestsTab = tab
            } catch is CancellationError {
                return
            } catch {
                guard generation == loadGeneration else { return }
                errorMessage = error.plainMessage
            }
        }
    }

    private func requestsPage(_ client: LuneClient, tab: RequestsSectionTab, offset: Int) async throws -> ListRequestsResponse {
        try await client.listRequests(
            scope: tab == .myRequests ? "mine" : "all",
            status: tab == .toApprove ? "pending" : nil,
            limit: Self.requestsPageSize,
            offset: offset
        )
    }

    private static func unique(_ requests: [MediaRequestDTO]) -> [MediaRequestDTO] {
        var seen = Set<String>()
        return requests.filter { seen.insert($0.id).inserted }
    }

    /// Call when a request near the end of the list appears.
    func loadMoreRequestsIfNeeded(after request: MediaRequestDTO, client: LuneClient) async {
        guard hasMoreRequests, requestsList.suffix(Self.prefetchThreshold).contains(where: { $0.id == request.id }) else { return }
        await loadMoreRequests(client: client)
    }

    func loadMoreRequests(client: LuneClient) async {
        guard hasMoreRequests, !isLoadingMore, !isLoadingRequests, !activeTab.isDiscover else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let generation = loadGeneration
        do {
            let page = try await requestsPage(client, tab: activeTab, offset: requestsOffset)
            guard generation == loadGeneration else { return }
            requestsOffset += page.requests.count
            requestsList = Self.unique(requestsList + page.requests)
            hasMoreRequests = page.hasMore == true && !page.requests.isEmpty
        } catch {
            guard generation == loadGeneration else { return }
            loadMoreFailed = !error.isCancellation
        }
        isLoadingMore = false
    }

    /// Call when a card near the end appears, or when "Not in library" hides everything loaded.
    func loadNextPageIfNeeded(client: LuneClient) async {
        guard hasMoreDiscoverPages, !isLoadingMore, !isLoadingDiscover else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let generation = loadGeneration
        let tab = activeTab.rawValue

        do {
            // Keep paging while the server has more until at least one visible card is appended,
            // so short or empty pages, already-in-library pages under "Not in library", or
            // duplicates don't stall infinite scroll. Capped per call so a long run of empty
            // pages can't spin; the next card that scrolls into view continues.
            var fetched = 0
            while hasMoreDiscoverPages && fetched < Self.maxPagesPerLoad {
                fetched += 1
                let requested = nextDiscoverPage
                let result = try await client.discoverRequests(query: discoverQuery(tab: tab, page: requested))
                guard generation == loadGeneration else { return }
                // Follow the server's next_page; never step backwards or stall.
                nextDiscoverPage = result.resolvedNextPage(requested: requested)
                hasMoreDiscoverPages = result.resolvedHasMore
                let existingIDs = Set(discoverItems.map(\.id))
                let appended = result.results.filter { !existingIDs.contains($0.id) }
                discoverItems.append(contentsOf: appended)
                let visibleAdded = hideInLibrary ? appended.filter { !$0.inLibrary } : appended
                if !visibleAdded.isEmpty { break }
            }
        } catch {
            // Keep existing items on pagination failure; the next card that scrolls in retries.
            if generation == loadGeneration { loadMoreFailed = !error.isCancellation }
        }

        if generation == loadGeneration {
            isLoadingMore = false
        }
    }

    /// IDs of the cards whose appearance should fetch the next page.
    var prefetchIDs: Set<String> {
        Set(visibleDiscoverItems.suffix(Self.prefetchThreshold).map(\.id))
    }

    func applyCreatedRequest(_ created: MediaRequestDTO) {
        discoverItems = discoverItems.map { item in
            guard item.tmdbID == created.tmdbID && item.mediaType == created.mediaType else { return item }
            return item.withRequest(id: created.id, status: created.status)
        }
        if created.status == "pending" {
            pendingCount += 1
        }
    }

    func applyCancelledRequest(requestID: String) {
        // Only a request still waiting for approval was in the count.
        let status = requestsList.first { $0.id == requestID }?.status
            ?? discoverItems.first { $0.requestID == requestID }?.requestStatus
        if status?.lowercased() == "pending" { pendingCount = max(0, pendingCount - 1) }
        if requestsList.contains(where: { $0.id == requestID }) { requestsOffset = max(0, requestsOffset - 1) }
        discoverItems = discoverItems.map { item in
            guard item.requestID == requestID else { return item }
            return item.withRequest(id: nil, status: nil)
        }
        requestsList.removeAll { $0.id == requestID }
    }

    /// A request was approved or declined: `updated` is the server's answer.
    func applyReviewedRequest(_ updated: MediaRequestDTO) {
        guard let old = requestsList.first(where: { $0.id == updated.id }) else { return }
        if old.status == "pending", updated.status != "pending" { pendingCount = max(0, pendingCount - 1) }
        discoverItems = discoverItems.map { item in
            item.requestID == updated.id ? item.withRequest(id: updated.id, status: updated.status) : item
        }
        if activeTab == .toApprove, updated.status != "pending" {
            requestsList.removeAll { $0.id == updated.id }
            requestsOffset = max(0, requestsOffset - 1)
        } else {
            requestsList = requestsList.map { $0.id == updated.id ? updated : $0 }
        }
    }

    /// The current copy of a Discover title (after its request state changed).
    func currentItem(matching item: AnnotatedDiscoverItem) -> AnnotatedDiscoverItem? {
        discoverItems.first(where: { $0.id == item.id })
    }
}
