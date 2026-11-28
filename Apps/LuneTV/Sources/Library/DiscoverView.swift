import SwiftUI
import LuneKit
import LuneUI

private enum DiscoverGridEntry: Identifiable, Sendable, Hashable {
    case series(SeriesSummaryDTO)
    case item(MediaItemSummaryDTO)

    var id: String {
        switch self {
        case let .series(s): return "series:\(s.id)"
        case let .item(i): return "item:\(i.id)"
        }
    }
}

/// Local library discovery grid filtered by `genre`, `person`, or `studio`.
struct DiscoverView: View {
    let kind: DiscoverFilterKind
    let value: String

    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.dismiss) private var dismiss

    @State private var sort: LibrarySortOption = .title
    @State private var entries: [DiscoverGridEntry] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    @FocusState private var isEmptyBackFocused: Bool
    @FocusState private var isErrorBackFocused: Bool

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    private var clientKind: LuneClient.LocalDiscoverKind {
        switch kind {
        case .genre: return .genre
        case .person: return .person
        case .studio: return .studio
        }
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if isLoading && entries.isEmpty {
                ProgressView()
                    .tint(LuneColor.inkSecondary)
            } else if let errorMessage, entries.isEmpty {
                VStack(spacing: 24) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't Load \(value)")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                    GlassEffectContainer(spacing: 20) {
                        HStack(spacing: 20) {
                            LuneSecondaryGlassButton("Try Again", systemImage: "arrow.clockwise") {
                                Task { await loadDiscover() }
                            }
                            LuneSecondaryGlassButton("Go Back", systemImage: "chevron.left") {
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
            } else if entries.isEmpty {
                VStack(spacing: 24) {
                    LuneHorizonMark(size: 56)
                    Text("No Titles Found")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text("Nothing in your libraries matches \(kind.label.lowercased()) \"\(value)\".")
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                    LuneSecondaryGlassButton("Go Back", systemImage: "chevron.left") {
                        dismiss()
                    }
                    .focused($isEmptyBackFocused)
                    .padding(.top, 8)
                }
                .padding(60)
                .onAppear {
                    isEmptyBackFocused = true
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 36) {
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(kind.label.uppercased())
                                    .font(.system(size: 16, weight: .semibold))
                                    .tracking(1.4)
                                    .foregroundStyle(LuneColor.inkSecondary)

                                Text(value)
                                    .font(LuneFont.heroTitle)
                                    .tracking(LuneFont.Tracking.heroTitle)
                                    .foregroundStyle(LuneColor.ink)
                            }

                            Spacer(minLength: 0)

                            LuneGlassMenu(
                                sort.label,
                                systemImage: "arrow.up.arrow.down",
                                showChevron: true
                            ) {
                                ForEach(LibrarySortOption.allCases, id: \.self) { option in
                                    Button {
                                        sort = option
                                    } label: {
                                        if sort == option {
                                            Label(option.label, systemImage: "checkmark")
                                        } else {
                                            Text(option.label)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 80)
                        .padding(.top, 48)

                        LazyVGrid(columns: columns, spacing: 56) {
                            ForEach(entries) { entry in
                                switch entry {
                                case let .series(series):
                                    LunePosterCard(
                                        title: series.title,
                                        subtitle: LuneShellFormat.cardSubtitle(for: series),
                                        artworkPath: series.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges)
                                    ) {
                                        navigate(.series(libraryID: series.libraryID, title: series.title))
                                    }

                                case let .item(item):
                                    LunePosterCard(
                                        title: item.title,
                                        subtitle: LuneShellFormat.cardSubtitle(for: item),
                                        artworkPath: item.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges)
                                    ) {
                                        navigate(.item(id: item.id))
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 80)
                    }
                    .padding(.bottom, 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onExitCommand {
            dismiss()
        }
        .task(id: "\(kind.rawValue)|\(value)|\(sort.rawValue)") {
            await loadDiscover()
        }
    }

    private func loadDiscover() async {
        isLoading = true
        errorMessage = nil

        do {
            let result = try await session.client.discoverLocal(
                kind: clientKind,
                value: value,
                sort: sort.rawValue,
                limit: 80
            )
            entries = result.series.map { .series($0) } + result.items.map { .item($0) }
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }

        isLoading = false
    }
}
