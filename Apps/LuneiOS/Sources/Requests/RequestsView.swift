import SwiftUI
import LuneKit
import LuneUI

/// Media Requests & TMDB Discover, like the Apple TV Requests tab: Trending / Movies / TV Shows /
/// Anime with sort, genre, year, score and language filters, My Requests (and All Requests for
/// admins), and a TMDB search. Loading and paging live in the shared `RequestsBrowseModel`.
/// Shown only when `requests_enabled` is on and the user may request.
struct RequestsView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var model = RequestsBrowseModel()
    @State private var showSearchSheet = false
    @State private var selectedDiscoverItem: AnnotatedDiscoverItem?
    @State private var pendingLibraryDestination: AppDestination?
    @State private var selectedRequest: MediaRequestDTO?

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    private var isAdmin: Bool {
        session.currentUser?.isAdmin == true
    }

    private func load(force: Bool = false) async {
        await model.loadCurrentTab(client: session.client, ratingSource: session.primaryRatingSource, force: force)
        if let why = model.errorMessage, !model.isEmpty {
            router.showNotice("Couldn\u{2019}t refresh requests. \(why)")
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18, pinnedViews: []) {
                sectionTabs
                if model.activeTab.isDiscover {
                    DiscoverFilterBar(model: model, ratingSource: session.primaryRatingSource)
                }

                if let errorMessage = model.errorMessage, model.isEmpty {
                    MessageStateView(
                        title: "Couldn't load requests",
                        message: errorMessage,
                        systemImage: "exclamationmark.triangle",
                        actionTitle: "Try again",
                        action: { Task { await load(force: true) } }
                    )
                    .padding(.top, 60)
                } else if model.activeTab.isDiscover {
                    discoverGrid
                } else {
                    requestsGrid
                }
            }
            .padding(.vertical, 8)
        }
        .background(LuneColor.canvas.ignoresSafeArea())
        .navigationTitle("Requests")
        .refreshable {
            await load(force: true)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSearchSheet = true
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
            }
            AccountToolbarItem()
        }
        .task(id: "\(model.reloadKey(ratingSource: session.primaryRatingSource))|\(router.libraryRefreshEpoch)") {
            await load()
        }
        .onChange(of: model.hideInLibrary) { _, isHiding in
            if isHiding && model.activeTab.isDiscover && model.visibleDiscoverItems.isEmpty && model.hasMoreDiscoverPages {
                Task { await model.loadNextPageIfNeeded(client: session.client) }
            }
        }
        .sheet(isPresented: $showSearchSheet) {
            RequestSearchSheet { item in
                showSearchSheet = false
                selectedDiscoverItem = item
            }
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
                    // Push once the sheet has gone, so the navigation lands on the tab below.
                    pendingLibraryDestination = destination
                    selectedDiscoverItem = nil
                },
                onRequestCreated: { created in
                    model.applyCreatedRequest(created)
                },
                onRequestCancelled: { requestID in
                    model.applyCancelledRequest(requestID: requestID)
                }
            )
        }
        .sheet(item: $selectedRequest) { request in
            ExistingRequestSheet(
                request: request,
                tab: model.activeTab,
                isAdmin: isAdmin,
                onReviewed: { model.applyReviewedRequest($0) },
                onDeleted: { deletedID in
                    selectedRequest = nil
                    model.applyCancelledRequest(requestID: deletedID)
                }
            )
        }
    }

    // MARK: - Section Tabs

    private var sectionTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(model.availableTabs(isAdmin: isAdmin)) { tab in
                        let isSelected = model.activeTab == tab
                        let button = Button {
                            model.activeTab = tab
                        } label: {
                            Text(model.tabLabel(for: tab, isAdmin: isAdmin))
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? LuneColor.onInkStrong : LuneColor.ink)
                                .padding(.horizontal, 4)
                        }
                        if isSelected {
                            // Plain glass doesn't take the tint as its fill, which leaves dark text on dark.
                            button.buttonStyle(.glassProminent).tint(LuneColor.inkStrong)
                                .accessibilityAddTraits(.isSelected)
                        } else {
                            button.buttonStyle(.glass)
                        }
                    }
                }
                .padding(.horizontal, layout.horizontalInset)
            }
        }
        .scrollClipDisabled()
    }

    // MARK: - Discover Grid

    @ViewBuilder
    private var discoverGrid: some View {
        let items = model.visibleDiscoverItems
        if (model.isLoadingDiscover || model.isLoadingMore) && items.isEmpty {
            LoadingStateView(message: "Discovering titles…")
                .padding(.top, 60)
        } else if items.isEmpty {
            let empty = model.discoverEmptyState
            MessageStateView(title: empty.title, message: empty.message)
                .padding(.top, 60)
        } else {
            let prefetchIDs = model.prefetchIDs
            LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                ForEach(items) { item in
                    Button {
                        selectedDiscoverItem = item
                    } label: {
                        FlexiblePosterCard(
                            title: item.title,
                            subtitle: RequestsFormat.discoverSubtitle(for: item, isAdmin: isAdmin),
                            artworkPath: item.posterURL,
                            badges: RequestsFormat.typeBadges(for: item),
                            trailingBadges: RequestsFormat.ratingBadges(for: item, activeSources: session.activeRatingSources),
                            isWatched: item.inLibrary
                        )
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if prefetchIDs.contains(item.id) {
                            Task { await model.loadNextPageIfNeeded(client: session.client) }
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalInset)
            .replacingTitles(model.isReplacing)

            if model.hasMoreDiscoverPages {
                LoadMoreFooter(isLoading: model.isLoadingMore, failed: model.loadMoreFailed) {
                    Task { await model.loadNextPageIfNeeded(client: session.client) }
                }
            }
        }
    }

    // MARK: - My / All Requests

    @ViewBuilder
    private var requestsGrid: some View {
        if model.isLoadingRequests && model.requestsList.isEmpty {
            LoadingStateView(message: "Loading requests…")
                .padding(.top, 60)
        } else if model.requestsList.isEmpty {
            let empty = model.requestsEmptyState
            MessageStateView(title: empty.title, message: empty.message)
                .padding(.top, 60)
        } else {
            ForEach(model.requestGroups) { group in
                if let title = group.section?.title {
                    Text(title)
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                        .padding(.horizontal, layout.horizontalInset)
                        .accessibilityAddTraits(.isHeader)
                }
                requestCards(group.requests)
            }

            if model.hasMoreRequests {
                LoadMoreFooter(isLoading: model.isLoadingMore, failed: model.loadMoreFailed) {
                    Task { await model.loadMoreRequests(client: session.client) }
                }
            }
        }
    }

    private func requestCards(_ requests: [MediaRequestDTO]) -> some View {
        LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
            ForEach(requests) { request in
                Button {
                    selectedRequest = request
                } label: {
                    FlexiblePosterCard(
                        title: request.title,
                        subtitle: RequestsFormat.requestSubtitle(for: request, in: model.activeTab),
                        artworkPath: request.posterURL,
                        badges: RequestsFormat.liveBadge(for: request)
                    )
                }
                .buttonStyle(.plain)
                .onAppear {
                    guard model.hasMoreRequests else { return }
                    Task { await model.loadMoreRequestsIfNeeded(after: request, client: session.client) }
                }
            }
        }
        .padding(.horizontal, layout.horizontalInset)
    }
}

// MARK: - Discover Filter Bar

/// Sort, Genre, Year, Score and Language menus, the Not in Library toggle and Clear: the same
/// filters (and wording) as the Apple TV bar.
private struct DiscoverFilterBar: View {
    @Bindable var model: RequestsBrowseModel
    let ratingSource: RatingSource

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Sort by", selection: $model.filters.sort) {
                            ForEach(DiscoverSortOption.allCases, id: \.self) { option in
                                Text(option.label).tag(option)
                            }
                        }
                    } label: {
                        pill(model.filters.sort.label, systemImage: "arrow.up.arrow.down", isActive: model.filters.sort != .popularity)
                    }

                    Menu {
                        Picker("Genre", selection: $model.filters.genreID) {
                            Text("All genres").tag(Int?.none)
                            ForEach(model.availableGenres) { genre in
                                Text(genre.name).tag(Optional(genre.id))
                            }
                        }
                    } label: {
                        pill(model.selectedGenreName ?? "Genre", systemImage: "tag", isActive: model.filters.genreID != nil)
                    }

                    Menu {
                        Button {
                            model.filters.dateFilter = .any
                        } label: {
                            checkLabel("Any year", isOn: model.filters.dateFilter == .any)
                        }
                        Button {
                            model.filters.dateFilter = .last90Days
                        } label: {
                            checkLabel("Last 90 days", isOn: model.filters.dateFilter == .last90Days)
                        }
                        Section("Decades") {
                            ForEach(DiscoverFilterCatalog.decades, id: \.self) { decade in
                                Button {
                                    model.filters.dateFilter = .decade(decade)
                                } label: {
                                    checkLabel("\(decade)s", isOn: model.filters.dateFilter == .decade(decade))
                                }
                            }
                        }
                        Menu("Years") {
                            ForEach(DiscoverFilterCatalog.years, id: \.self) { year in
                                Button {
                                    model.filters.dateFilter = .year(year)
                                } label: {
                                    checkLabel(String(year), isOn: model.filters.dateFilter == .year(year))
                                }
                            }
                        }
                    } label: {
                        pill(model.filters.dateFilter.label, systemImage: "calendar", isActive: model.filters.dateFilter != .any)
                    }

                    Menu {
                        Picker("Minimum score", selection: $model.filters.minRating) {
                            Text("Any score").tag(Int?.none)
                            ForEach([7, 8, 9], id: \.self) { minimum in
                                Text(ratingSource.minimumScoreLabel(minimum)).tag(Optional(minimum))
                            }
                        }
                    } label: {
                        pill(
                            model.filters.minRating.map(ratingSource.minimumScoreLabel) ?? "Score",
                            systemImage: "star",
                            isActive: model.filters.minRating != nil
                        )
                    }

                    Menu {
                        Picker("Language", selection: $model.filters.language) {
                            Text("Any language").tag(String?.none)
                            ForEach(DiscoverFilterCatalog.languages) { language in
                                Text(language.label).tag(Optional(language.code))
                            }
                        }
                    } label: {
                        pill(model.selectedLanguageLabel ?? "Language", systemImage: "globe", isActive: model.filters.language != nil)
                    }

                    Button {
                        model.hideInLibrary.toggle()
                    } label: {
                        pill(
                            "Not in library",
                            systemImage: model.hideInLibrary ? "checkmark.circle.fill" : "line.3.horizontal.decrease.circle",
                            isActive: model.hideInLibrary
                        )
                    }
                    .accessibilityAddTraits(model.hideInLibrary ? .isSelected : [])

                    if model.hasAnyDiscoverFilter {
                        Button {
                            model.clearFilters()
                        } label: {
                            pill("Clear", systemImage: "xmark", isActive: false)
                        }
                    }
                }
                .buttonStyle(.glass)
                .padding(.horizontal, LuneLayout(sizeClass).horizontalInset)
            }
        }
        .scrollClipDisabled()
    }

    private func pill(_ title: String, systemImage: String, isActive: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(isActive ? .semibold : .medium))
            .foregroundStyle(isActive ? LuneColor.inkStrong : LuneColor.ink)
    }

    @ViewBuilder
    private func checkLabel(_ title: String, isOn: Bool) -> some View {
        if isOn {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }
}

// MARK: - Request Sheet

/// A Discover title: artwork, details and Request Title / Cancel Request / Open in Library.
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    RequestSheetHeader(
                        backdropPath: item.backdropURL ?? item.posterURL,
                        posterPath: item.posterURL
                    )

                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(LuneFont.heroTitle)
                                .foregroundStyle(LuneColor.ink)
                                .lineLimit(3)
                            if RequestsFormat.showsOriginalTitle(for: item), let original = item.originalTitle {
                                Text(original)
                                    .font(.subheadline)
                                    .foregroundStyle(LuneColor.inkSecondary)
                                    .lineLimit(1)
                            }
                        }

                        metaRow

                        if let overview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                            Text(overview)
                                .font(.body)
                                .foregroundStyle(LuneColor.inkSecondary)
                        }

                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(LuneColor.danger)
                        }

                        actionButton
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                }
            }
            .ignoresSafeArea(edges: .top)
            .background(LuneColor.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        // A title page over its artwork: dark in both themes, like the item page.
        .luneCinemaBand()
        .presentationDetents([.large])
    }

    private var metaRow: some View {
        FlowLayout(spacing: 10, lineSpacing: 8) {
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
                LuneGlassPill("In library", systemImage: "checkmark.circle.fill", foregroundColor: LuneColor.healthy)
            } else if let status = currentStatus, !status.isEmpty {
                RequestStatusLabel(text: RequestWords.discoverText(status: status, isAdmin: session.currentUser?.isAdmin == true))
            }
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if item.inLibrary, let destination = RequestsFormat.libraryDestination(for: item) {
            Button {
                onOpenInLibrary(destination)
            } label: {
                Label("Open in library", systemImage: "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(LunePrimaryCTAStyle())
        } else if currentStatus == nil {
            Button {
                Task { await submitRequest() }
            } label: {
                Label(isSubmitting ? "Requesting…" : "Request title", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(LunePrimaryCTAStyle())
            .disabled(isSubmitting)
        } else if currentStatus == "pending", let requestID = currentRequestID {
            Button {
                Task { await cancelRequest(id: requestID) }
            } label: {
                Label(isSubmitting ? "Cancelling…" : "Cancel request", systemImage: "xmark.circle")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.glass)
            .disabled(isSubmitting)
        }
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

// MARK: - Existing Request Sheet

/// One of My / All Requests: status, requester, note, and Remove Request.
private struct ExistingRequestSheet: View {
    @State private var request: MediaRequestDTO
    let tab: RequestsSectionTab
    /// As the server says. It checks again on every answer, so this only decides what is offered.
    let isAdmin: Bool
    let onReviewed: (MediaRequestDTO) -> Void
    let onDeleted: (String) -> Void

    init(
        request: MediaRequestDTO,
        tab: RequestsSectionTab,
        isAdmin: Bool,
        onReviewed: @escaping (MediaRequestDTO) -> Void,
        onDeleted: @escaping (String) -> Void
    ) {
        _request = State(initialValue: request)
        self.tab = tab
        self.isAdmin = isAdmin
        self.onReviewed = onReviewed
        self.onDeleted = onDeleted
    }

    private var canDelete: Bool { request.status == "pending" || isAdmin }
    private var canReview: Bool { isAdmin && request.status == "pending" }
    private var canSendAgain: Bool { isAdmin && request.status == "failed" }

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var isBusy = false
    @State private var isRemoving = false
    @State private var isAskingToDecline = false
    @State private var declineNote = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    RequestSheetHeader(backdropPath: request.posterURL, posterPath: request.posterURL)

                    VStack(alignment: .leading, spacing: 14) {
                        Text(request.title)
                            .font(LuneFont.heroTitle)
                            .tracking(LuneFont.Tracking.heroTitle)
                            .foregroundStyle(LuneColor.ink)
                            .lineLimit(3)

                        // Status under the title as a dot beside words, never as a kicker above it.
                        RequestStatusLabel(text: RequestsFormat.statusText(for: request, in: tab))

                        HStack(spacing: 10) {
                            if let year = request.year, year > 0 {
                                Text(String(year)).luneTabular()
                            }
                            Text("Requested by \(request.displayName)")
                        }
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)

                        if let overview = request.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                            Text(overview)
                                .font(.body)
                                .foregroundStyle(LuneColor.inkSecondary)
                        }

                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(LuneColor.danger)
                        }

                        if canReview || canSendAgain {
                            Button {
                                Task { await approve() }
                            } label: {
                                Label(
                                    canSendAgain ? "Try again" : "Approve",
                                    systemImage: canSendAgain ? "arrow.clockwise" : "checkmark"
                                )
                                .frame(maxWidth: .infinity, minHeight: 34)
                            }
                            .buttonStyle(LunePrimaryCTAStyle())
                            .disabled(isBusy)
                            .padding(.top, 6)
                        }

                        if canReview {
                            Button {
                                isAskingToDecline = true
                            } label: {
                                Label("Decline", systemImage: "xmark")
                                    .frame(maxWidth: .infinity, minHeight: 34)
                            }
                            .buttonStyle(.glass)
                            .disabled(isBusy)
                        }

                        if canDelete {
                            Button(role: .destructive) {
                                Task { await deleteRequest() }
                            } label: {
                                Label(isRemoving ? "Removing…" : "Remove request", systemImage: "trash")
                                    .frame(maxWidth: .infinity, minHeight: 34)
                            }
                            .buttonStyle(.glass)
                            .disabled(isBusy)
                            .padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                }
            }
            .ignoresSafeArea(edges: .top)
            .background(LuneColor.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .alert("Decline \(request.title)?", isPresented: $isAskingToDecline) {
            TextField("Reason (optional)", text: $declineNote)
            Button("Cancel", role: .cancel) {}
            Button("Decline", role: .destructive) {
                let note = declineNote.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await decline(note: note.isEmpty ? nil : String(note.prefix(500))) }
            }
        } message: {
            Text("\(request.displayName) will see that it was declined, and the reason if you give one.")
        }
        .luneCinemaBand()
        .presentationDetents([.large])
    }

    /// Approves it, or sends an approved one that failed (again).
    private func approve() async {
        await review(notice: "Approved \(request.title).") { try await session.client.approveRequest(id: request.id) }
    }

    private func decline(note: String?) async {
        await review(notice: "Declined \(request.title).") { try await session.client.declineRequest(id: request.id, note: note) }
    }

    private func review(notice: String, _ send: () async throws -> MediaRequestDTO) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let updated = try await send()
            onReviewed(updated)
            if updated.status == "failed" {
                // Approved, but it never reached the download app.
                request = updated
                errorMessage = "Approved, but not sent. \(updated.adminText().label)."
            } else {
                router.showNotice(notice)
                dismiss()
            }
        } catch {
            errorMessage = error.plainMessage
        }
    }

    private func deleteRequest() async {
        guard !isBusy else { return }
        isBusy = true
        isRemoving = true
        errorMessage = nil
        defer {
            isBusy = false
            isRemoving = false
        }
        do {
            try await session.client.deleteRequest(id: request.id)
            onDeleted(request.id)
        } catch {
            errorMessage = error.plainMessage
        }
    }
}

/// Faded backdrop with the poster over its lower edge, at the top of both request sheets.
private struct RequestSheetHeader: View {
    let backdropPath: String?
    let posterPath: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: 220)
                .overlay {
                    LuneArtworkImage(path: backdropPath, contentMode: .fill, fallbackMarkSize: 48)
                        .opacity(0.45)
                }
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, LuneColor.canvas], startPoint: .center, endPoint: .bottom)
                }

            LuneArtworkImage(path: posterPath, fallbackMarkSize: 32)
                .frame(width: 104, height: 156)
                .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                .padding(.leading, 20)
                .offset(y: 56)
        }
        .padding(.bottom, 72)
    }
}

// MARK: - TMDB Request Search

/// Searches TMDB for a title to request (`/api/v1/requests/discover?query=`).
private struct RequestSearchSheet: View {
    let onSelect: (AnnotatedDiscoverItem) -> Void

    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var query = ""
    @State private var results: [AnnotatedDiscoverItem] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if trimmedQuery.isEmpty {
                    MessageStateView(
                        title: "Search for a movie, show, or anime",
                        message: "Type or dictate a title above to request it for your Lune server."
                    )
                    .padding(.top, 60)
                } else if isSearching && results.isEmpty {
                    ProgressView().padding(.top, 60)
                } else if let errorMessage, results.isEmpty {
                    MessageStateView(title: "Search failed", message: errorMessage)
                        .padding(.top, 60)
                } else if hasSearched && results.isEmpty {
                    MessageStateView(title: "No matches found", message: "Try another title or spelling.")
                        .padding(.top, 60)
                } else {
                    let layout = LuneLayout(sizeClass)
                    LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                        ForEach(results) { item in
                            Button {
                                onSelect(item)
                            } label: {
                                FlexiblePosterCard(
                                    title: item.title,
                                    subtitle: RequestsFormat.discoverSubtitle(for: item, isAdmin: session.currentUser?.isAdmin == true),
                                    artworkPath: item.posterURL,
                                    badges: RequestsFormat.typeBadges(for: item),
                                    trailingBadges: RequestsFormat.ratingBadges(for: item, activeSources: session.activeRatingSources),
                                    isWatched: item.inLibrary
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, layout.horizontalInset)
                    .padding(.vertical, 12)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .background(LuneColor.canvas.ignoresSafeArea())
            .navigationTitle("Request a title")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Request a title"
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: trimmedQuery) {
                await search(trimmedQuery)
            }
        }
    }

    private func search(_ term: String) async {
        guard !term.isEmpty else {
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
                query: DiscoverQuery(tab: "trending", query: term, page: 1)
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
