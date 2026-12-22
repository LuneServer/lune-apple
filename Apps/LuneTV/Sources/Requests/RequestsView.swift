import SwiftUI
import LuneKit
import LuneUI

/// Native Apple TV Media Requests & TMDB Discover screen.
/// Shown only when `systemInfo.requests_enabled == true` and the user has request permissions.
struct RequestsView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate

    @State private var model = RequestsBrowseModel()
    @State private var showSearchSheet: Bool = false
    @State private var pendingSearchSelection: AnnotatedDiscoverItem?
    @State private var selectedDiscoverItem: AnnotatedDiscoverItem?
    @State private var pendingLibraryDestination: AppDestination?
    @State private var selectedRequest: MediaRequestDTO?

    private var isAdmin: Bool {
        session.currentUser?.role == "admin"
    }

    private let gridColumns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private func load(force: Bool = false) async {
        await model.loadCurrentTab(client: session.client, ratingSource: session.primaryRatingSource, force: force)
        if let why = model.errorMessage, !model.isEmpty {
            router.showNotice("Couldn\u{2019}t refresh requests. \(why)")
        }
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 36) {
                    headerAndControls

                    if let errorMessage = model.errorMessage, model.isEmpty {
                        errorState(errorMessage)
                    } else if model.activeTab.isDiscover {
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
        .task(id: "\(model.reloadKey(ratingSource: session.primaryRatingSource))|\(router.libraryRefreshEpoch)") {
            await load()
        }
        .onChange(of: model.hideInLibrary) { _, isHiding in
            if isHiding && model.activeTab.isDiscover && model.visibleDiscoverItems.isEmpty && model.hasMoreDiscoverPages {
                Task { await model.loadNextPageIfNeeded(client: session.client) }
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
                    model.applyCreatedRequest(created)
                    if let selected = selectedDiscoverItem {
                        selectedDiscoverItem = model.currentItem(matching: selected) ?? selected
                    }
                },
                onRequestCancelled: { requestID in
                    model.applyCancelledRequest(requestID: requestID)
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
                    model.applyCancelledRequest(requestID: deletedID)
                }
            )
            .luneCinemaBand()
        }
    }

    // MARK: - Header & Filter Bar

    private var headerAndControls: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 14) {
                    HStack(spacing: 14) {
                        ForEach(model.availableTabs(isAdmin: isAdmin)) { tab in
                            let isSelected = model.activeTab == tab
                            LuneSecondaryGlassButton(model.tabLabel(for: tab, isAdmin: isAdmin), isActive: isSelected) {
                                model.activeTab = tab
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

            if model.activeTab.isDiscover {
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
                    title: model.filters.sort.label,
                    dialogTitle: "Sort by",
                    systemImage: "arrow.up.arrow.down",
                    isActive: model.filters.sort != .popularity
                ) {
                    ForEach(DiscoverSortOption.allCases, id: \.self) { option in
                        Button {
                            model.filters.sort = option
                        } label: {
                            if model.filters.sort == option {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                }

                // Genre picker
                FilterMenuPill(
                    title: model.selectedGenreName ?? "Genre",
                    dialogTitle: "Genre",
                    systemImage: "tag",
                    isActive: model.filters.genreID != nil
                ) {
                    Button("All Genres") { model.filters.genreID = nil }
                    ForEach(model.availableGenres) { genre in
                        Button {
                            model.filters.genreID = genre.id
                        } label: {
                            if model.filters.genreID == genre.id {
                                Label(genre.name, systemImage: "checkmark")
                            } else {
                                Text(genre.name)
                            }
                        }
                    }
                }

                // Year / Timeframe picker
                FilterMenuPill(
                    title: model.filters.dateFilter.label,
                    dialogTitle: "Year",
                    systemImage: "calendar",
                    isActive: model.filters.dateFilter != .any
                ) {
                    Button("Any year") { model.filters.dateFilter = .any }
                    Button {
                        model.filters.dateFilter = .last90Days
                    } label: {
                        if model.filters.dateFilter == .last90Days {
                            Label("Last 90 days", systemImage: "checkmark")
                        } else {
                            Text("Last 90 days")
                        }
                    }
                    ForEach(DiscoverFilterCatalog.decades, id: \.self) { decade in
                        Button {
                            model.filters.dateFilter = .decade(decade)
                        } label: {
                            let label = "\(decade)s"
                            if model.filters.dateFilter == .decade(decade) {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                    ForEach(DiscoverFilterCatalog.years, id: \.self) { year in
                        Button {
                            model.filters.dateFilter = .year(year)
                        } label: {
                            if model.filters.dateFilter == .year(year) {
                                Label(String(year), systemImage: "checkmark")
                            } else {
                                Text(String(year))
                            }
                        }
                    }
                }

                // Minimum score picker
                FilterMenuPill(
                    title: model.filters.minRating.map(ratingSource.minimumScoreLabel) ?? "Score",
                    dialogTitle: "Minimum score",
                    systemImage: "star",
                    isActive: model.filters.minRating != nil
                ) {
                    Button("Any score") { model.filters.minRating = nil }
                    ForEach([7, 8, 9], id: \.self) { minimum in
                        Button {
                            model.filters.minRating = minimum
                        } label: {
                            if model.filters.minRating == minimum {
                                Label(ratingSource.minimumScoreLabel(minimum), systemImage: "checkmark")
                            } else {
                                Text(ratingSource.minimumScoreLabel(minimum))
                            }
                        }
                    }
                }

                // Original language picker
                FilterMenuPill(
                    title: model.selectedLanguageLabel ?? "Language",
                    dialogTitle: "Language",
                    systemImage: "globe",
                    isActive: model.filters.language != nil
                ) {
                    Button("Any language") { model.filters.language = nil }
                    ForEach(DiscoverFilterCatalog.languages) { lang in
                        Button {
                            model.filters.language = lang.code
                        } label: {
                            if model.filters.language == lang.code {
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
                    systemImage: model.hideInLibrary ? "checkmark.circle.fill" : "line.3.horizontal.decrease.circle",
                    isActive: model.hideInLibrary
                ) {
                    model.hideInLibrary.toggle()
                }

                if model.hasAnyDiscoverFilter {
                    LuneSecondaryGlassButton("Clear", systemImage: "xmark") {
                        model.clearFilters()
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
        if (model.isLoadingDiscover || model.isLoadingMore) && model.visibleDiscoverItems.isEmpty {
            loadingState("Discovering titles…")
        } else if model.visibleDiscoverItems.isEmpty {
            let empty = model.discoverEmptyState
            emptyState(title: empty.title, message: empty.message)
        } else {
            VStack(alignment: .leading, spacing: 24) {
                let prefetchIDs = model.prefetchIDs
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 56) {
                    ForEach(model.visibleDiscoverItems) { item in
                        LunePosterCard(
                            title: item.title,
                            subtitle: RequestsFormat.discoverSubtitle(for: item),
                            artworkPath: item.posterURL,
                            badges: RequestsFormat.typeBadges(for: item),
                            trailingBadges: RequestsFormat.ratingBadges(for: item, activeSources: session.activeRatingSources),
                            isWatched: item.inLibrary
                        ) {
                            selectedDiscoverItem = item
                        }
                        .onAppear {
                            if prefetchIDs.contains(item.id) {
                                Task { await model.loadNextPageIfNeeded(client: session.client) }
                            }
                        }
                    }
                }
                // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
                .padding(.horizontal, LuneSpacing.tabRootGridInset)
                .replacingTitles(model.isReplacing)
                .focusSection()

                // Non-focusable footer matching LibraryBrowseView so focus never drops.
                if model.hasMoreDiscoverPages {
                    LoadMoreFooter(isLoading: model.isLoadingMore, failed: model.loadMoreFailed) {}
                }
            }
        }
    }

    // MARK: - My / All Requests Grid

    @ViewBuilder
    private var requestsGridContent: some View {
        if model.isLoadingRequests && model.requestsList.isEmpty {
            loadingState("Loading requests…")
        } else if model.requestsList.isEmpty {
            emptyState(
                title: model.requestsEmptyTitle,
                message: "Browse Trending, Movies, TV Shows, or Anime above to request titles for your server."
            )
        } else {
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 56) {
                ForEach(model.requestsList) { req in
                    LunePosterCard(
                        title: req.title,
                        subtitle: RequestsFormat.requestSubtitle(for: req, showsRequester: model.activeTab == .allRequests),
                        artworkPath: req.posterURL,
                        badges: [RequestsFormat.statusBadge(for: req.status)]
                    ) {
                        selectedRequest = req
                    }
                    .onAppear {
                        guard model.hasMoreRequests else { return }
                        Task { await model.loadMoreRequestsIfNeeded(after: req, client: session.client) }
                    }
                }
            }
            // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
            .padding(.horizontal, LuneSpacing.tabRootGridInset)
            .focusSection()

            if model.hasMoreRequests {
                LoadMoreFooter(isLoading: model.isLoadingMore, failed: model.loadMoreFailed) {}
            }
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
        // On the canvas, content is an opaque surface; glass is for controls over pictures.
        LuneSurfaceCard(padding: 40) {
            VStack(spacing: 20) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(LuneColor.warning)
                Text(message)
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.ink)
                    .multilineTextAlignment(.center)
                LunePrimaryButton("Try again", systemImage: "arrow.clockwise") {
                    Task { await load(force: true) }
                }
            }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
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
        RequestsFormat.libraryDestination(for: item)
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if let backdrop = item.backdropURL ?? item.posterURL {
                LuneArtworkImage(path: backdrop, contentMode: .fill, fallbackMarkSize: 72)
                    .ignoresSafeArea()
                    .opacity(0.35)
                    .overlay(LuneHeroScrim(leftScrim: .standard, includeTopVignette: true).ignoresSafeArea())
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
        RequestsFormat.showsOriginalTitle(for: item)
    }

    /// Title, original title and the year · type / ratings / status row.
    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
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
                LuneMetaLine([
                    item.year.flatMap { $0 > 0 ? String($0) : nil },
                    RequestsFormat.typeLabel(for: item),
                ])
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
                    RequestStatusLabel(status: status)
                }
            }
            .fixedSize()
        }
    }

    private var actionButtons: some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 20) {
                if item.inLibrary, let dest = libraryDestination {
                    LunePrimaryButton("Open in library", systemImage: "play.fill") {
                        onOpenInLibrary(dest)
                    }
                    .focused($defaultFocus, equals: .primary)
                } else if currentStatus == nil {
                    LunePrimaryButton(
                        isSubmitting ? "Requesting…" : "Request title",
                        systemImage: "plus"
                    ) {
                        Task { await submitRequest() }
                    }
                    .luneBusy(isSubmitting)
                    .focused($defaultFocus, equals: .primary)
                } else if currentStatus == "pending", let reqID = currentRequestID {
                    LuneSecondaryGlassButton(
                        isSubmitting ? "Cancelling…" : "Cancel request",
                        systemImage: "xmark.circle",
                        minHeight: 60
                    ) {
                        Task { await cancelRequest(id: reqID) }
                    }
                    .luneBusy(isSubmitting)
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
            errorMessage = error.plainMessage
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
            errorMessage = error.plainMessage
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
                    Text(request.title)
                        .font(LuneFont.heroTitle)
                        .tracking(LuneFont.Tracking.heroTitle)
                        .foregroundStyle(LuneColor.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    // Status sits under the title as a dot beside words, never as a kicker above it.
                    RequestStatusLabel(status: request.status)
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
                                    isDeleting ? "Removing…" : "Remove request",
                                    systemImage: "trash",
                                    minHeight: 60
                                ) {
                                    Task { await deleteRequest() }
                                }
                                .luneBusy(isDeleting)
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
            errorMessage = error.plainMessage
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
                        Text("Search for a movie, show, or anime")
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
                        Text("Search failed")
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
                        Text("No matches found")
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                    }
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 56) {
                            ForEach(results) { item in
                                LunePosterCard(
                                    title: item.title,
                                    subtitle: RequestsFormat.discoverSubtitle(for: item),
                                    artworkPath: item.posterURL,
                                    badges: RequestsFormat.typeBadges(for: item),
                                    trailingBadges: RequestsFormat.ratingBadges(for: item, activeSources: session.activeRatingSources),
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
            .searchable(text: $query, prompt: "Request a title")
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
                    errorMessage = error.plainMessage
                }
            }
        }
    }
}
