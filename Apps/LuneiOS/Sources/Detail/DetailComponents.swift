import SwiftUI
import LuneKit
import LuneUI

// MARK: - Hero Band

/// Artwork band at the top of item / series pages: the one big picture of the lune-brand Detail
/// archetype. Like every artwork band it stays dark in Light mode (`.luneCinemaBand()`): the
/// artwork fades into the dark canvas, and the title, metadata and actions sit on that dark ground.
/// The page below it follows the app appearance. On iPad the artwork extends under the floating
/// sidebar (`backgroundExtensionEffect`).
struct DetailHeroBand<Content: View>: View {
    let backdropPath: String?
    let posterPath: String?
    let fallbackTitle: String
    @ViewBuilder let content: () -> Content

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Width-to-height ratio of the artwork. A landscape iPhone (compact height) gets a short
    /// band so the title and actions stay on screen.
    private var artworkAspect: CGFloat {
        if verticalSizeClass == .compact { return 16.0 / 5.0 }
        if LuneLayout(sizeClass).isRegular { return 16.0 / 7.0 }
        // Taller for a title with only a poster, which stands upright above the copy.
        return usesPoster ? 1 : 4.0 / 3.0
    }

    private var usesPoster: Bool {
        LuneHeroPicture.usesPoster(backdropPath: backdropPath, posterPath: posterPath)
    }

    /// Clear of the toolbar above and of the copy that rises over the picture's foot.
    private var posterPlacement: LuneHeroPicture.PosterPlacement {
        let layout = LuneLayout(sizeClass)
        if layout.isRegular || verticalSizeClass == .compact {
            return .init(insets: EdgeInsets(top: 64, leading: 0, bottom: 24, trailing: layout.horizontalInset))
        }
        return .init(alignment: .center, insets: EdgeInsets(top: 72, leading: 0, bottom: 72, trailing: 0))
    }

    var body: some View {
        let layout = LuneLayout(sizeClass)
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(artworkAspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    LuneHeroPicture(
                        backdropPath: backdropPath,
                        posterPath: posterPath,
                        placement: posterPlacement,
                        fallbackMonogram: fallbackTitle,
                        fallbackMarkSize: 64
                    )
                }
                .clipped()
                .overlay {
                    if !usesPoster {
                        LinearGradient(
                            stops: [
                                .init(color: LuneColor.scrimInk.opacity(0.35), location: 0),
                                .init(color: .clear, location: 0.22),
                                .init(color: .clear, location: 0.5),
                                .init(color: LuneColor.canvas, location: 1),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)
                    }
                }
                // Mirrors the artwork into the leading safe area, under the iPad sidebar.
                .backgroundExtensionEffect(isEnabled: !usesPoster)
                .luneFadesIntoRoom()

            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .frame(maxWidth: layout.isRegular ? 720 : .infinity, alignment: .leading)
            .padding(.horizontal, layout.horizontalInset)
            .padding(.top, layout.isRegular ? -96 : -56)
            .padding(.bottom, 24)
        }
        // In Dark the band has no floor of its own: its copy sits on the room.
        .luneCinemaBand(opensIntoRoom: true)
    }
}

/// Hero title with an optional original-language title underneath. Bold, tightly tracked and
/// sized by the title's length (`luneDetailTitle`), following Dynamic Type.
struct DetailTitle: View {
    let title: String
    var originalTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .luneDetailTitle(title)
                .foregroundStyle(LuneColor.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            if let originalTitle, !originalTitle.isEmpty,
               originalTitle.caseInsensitiveCompare(title) != .orderedSame {
                Text(originalTitle)
                    .font(.subheadline)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Sections

/// A titled page section with the standard inset.
struct DetailSection<Content: View>: View {
    let title: String
    var trailing: AnyView?
    @ViewBuilder let content: () -> Content

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let layout = LuneLayout(sizeClass)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(LuneFont.sectionTitle)
                    .tracking(LuneFont.Tracking.sectionTitle)
                    .foregroundStyle(LuneColor.ink)
                Spacer()
                if let trailing { trailing }
            }
            .padding(.horizontal, layout.horizontalInset)
            content()
        }
    }
}

/// Horizontal shelf without a heading (the heading comes from `DetailSection`).
struct DetailShelf<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let layout = LuneLayout(sizeClass)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: spacing ?? layout.shelfSpacing) {
                content()
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, layout.horizontalInset, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
    }
}

// MARK: - Chapters

struct ChapterCard: View {
    let chapter: ChapterInfo
    let fallbackArtwork: String?
    let width: CGFloat

    private var title: String {
        if let title = chapter.title, !title.isEmpty { return title }
        return "Chapter \(chapter.index + 1)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LuneArtworkImage(
                path: chapter.thumbnailURL?.isEmpty == false ? chapter.thumbnailURL : fallbackArtwork,
                alignment: .center,
                fallbackMonogram: title,
                fallbackMarkSize: 28,
                knownSize: CGSize(width: width, height: width * 9 / 16)
            )
            .frame(width: width, height: width * 9 / 16)
            .overlay(alignment: .topTrailing) {
                if chapter.isSkippable {
                    Text(chapter.kind.capitalized)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LuneColor.onMedia)
                        .padding(.horizontal, 6)
                        .frame(height: LunePosterBadge.height)
                        .background(LuneColor.scrimInk.opacity(0.58), in: Capsule())
                        .padding(LunePosterBadge.inset)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))

            Text(title)
                .font(LuneFont.cardTitle)
                .foregroundStyle(LuneColor.ink)
                .lineLimit(1)
            Text(chapterTiming)
                .font(LuneFont.cardSubtitle)
                .foregroundStyle(LuneColor.inkSecondary)
                .luneTabular()
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var chapterTiming: String {
        var parts = [DetailFormatting.timecode(ms: chapter.startMS)]
        if chapter.endMS > chapter.startMS, let duration = DetailFormatting.durationLabel(ms: chapter.endMS - chapter.startMS) {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Cast

struct CastShelf: View {
    let people: [CreditPersonDTO]
    /// False inside the title pages' Cast & crew tab, whose label already names it.
    var showsTitle = true

    @Environment(\.luneNavigate) private var navigate

    var body: some View {
        if showsTitle {
            DetailSection(title: "Cast & crew") { shelf }
        } else {
            shelf
        }
    }

    private var shelf: some View {
        DetailShelf(spacing: 14) {
            ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                Button {
                    navigate(.discover(kind: .person, value: person.name))
                } label: {
                    CastPortrait(person: person)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct CastPortrait: View {
    let person: CreditPersonDTO
    private let size: CGFloat = 76

    private var monogram: String {
        let letters = person.name
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap(\.first)
            .map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    var body: some View {
        VStack(spacing: 6) {
            LuneArtworkImage(
                path: person.photoURL,
                alignment: .top,
                fallbackMonogram: monogram,
                fallbackMarkSize: 22,
                knownSize: CGSize(width: size, height: size)
            )
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.1), lineWidth: 0.5))

            VStack(spacing: 1) {
                Text(person.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LuneColor.ink)
                if let role = person.role ?? person.department, !role.isEmpty {
                    Text(role)
                        .font(.caption2)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            }
            .lineLimit(1)
            .multilineTextAlignment(.center)
        }
        .frame(width: size + 16)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tabs

/// The title page's tab switch: a segmented control when every label fits, otherwise (an iPhone
/// with four or five tabs) a scrolling row of glass capsules with the current one filled.
struct DetailTabPicker: View {
    let tabs: [DetailTab]
    @Binding var selection: DetailTab

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Picker("Sections", selection: $selection) {
                ForEach(tabs) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(tabs) { tab in
                            capsule(tab)
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    @ViewBuilder
    private func capsule(_ tab: DetailTab) -> some View {
        let isCurrent = tab == selection
        let button = Button {
            selection = tab
        } label: {
            Text(tab.title)
                .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                .lineLimit(1)
        }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])

        if isCurrent {
            // Solid ink on canvas colour, so the current tab reads in both themes.
            button
                .buttonStyle(.glassProminent)
                .tint(LuneColor.ink)
                .foregroundStyle(LuneColor.canvas)
        } else {
            button
                .buttonStyle(.glass)
                .foregroundStyle(LuneColor.ink)
        }
    }
}

/// Resume progress inside the white Play pill (lune-brand Primary button): a 3pt pill-ink track
/// along the pill's lower edge. Overlay it on the button label, bottom-aligned.
struct DetailPillProgress: View {
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(LuneColor.onAccent.opacity(0.15))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(LuneColor.onAccent.opacity(0.7))
                        .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: 3)
            // The style pads the label by 10pt; this sits the track about 7pt above the pill's edge.
            .offset(y: 3)
            .accessibilityHidden(true)
    }
}

/// Label-over-value facts for the Details tab, in two columns on iPad and one on iPhone.
struct DetailFactsList: View {
    let facts: [DetailFact]

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let layout = LuneLayout(sizeClass)
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: 28, alignment: .topLeading),
                count: layout.isRegular ? 2 : 1
            ),
            alignment: .leading,
            spacing: 16
        ) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label)
                        .font(.footnote)
                        .foregroundStyle(LuneColor.inkMuted)
                    Text(fact.value)
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.ink)
                        .luneTabular()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, layout.horizontalInset)
    }
}

// MARK: - Pills

/// Genres, studios and collections as glass pills that open Discover / the collection.
struct DetailPillLinks: View {
    var genres: [String] = []
    var studios: [String] = []
    var collections: [CollectionSummaryDTO] = []

    @Environment(\.luneNavigate) private var navigate
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(genres, id: \.self) { genre in
                pill(genre, systemImage: nil) { navigate(.discover(kind: .genre, value: genre)) }
            }
            ForEach(studios, id: \.self) { studio in
                pill(studio, systemImage: "building.2") { navigate(.discover(kind: .studio, value: studio)) }
            }
            ForEach(collections) { collection in
                pill(collection.name, systemImage: LuneShellFormat.collectionsIcon) { navigate(.collection(id: collection.id)) }
            }
        }
        .padding(.horizontal, LuneLayout(sizeClass).horizontalInset)
    }

    private func pill(_ title: String, systemImage: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.glass)
    }
}

// MARK: - Track Labels

/// Pre-play track labels: language first, then codec / channels (the tvOS rule).
enum DetailTrackLabels {
    static func audio(_ track: AudioTrackDTO) -> String {
        var parts = [DetailFormatting.languageDisplayName(track.language)]
        if let title = track.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
           !AetherTrackLabels.codecOnlyTrackNames.contains(title.lowercased()),
           title.caseInsensitiveCompare(parts[0]) != .orderedSame {
            parts.append(title)
        }
        parts.append(track.codec.uppercased())
        if let channels = DetailFormatting.audioChannelsLabel(track.channels) {
            parts.append(channels)
        }
        return parts.joined(separator: " · ")
    }

    static func subtitle(_ subtitle: SubtitleStreamDTO) -> String {
        var label = subtitle.label.isEmpty ? DetailFormatting.languageDisplayName(subtitle.language) : subtitle.label
        if subtitle.forced == true && !label.localizedCaseInsensitiveContains("forced") {
            label += " · Forced"
        }
        if subtitle.requiresBurnIn == true {
            label += " · Burn-in"
        }
        return label
    }
}

// MARK: - Media Info Sheet

/// Technical metadata, like the Apple TV Media Info sheet: the Playback Session (from the player),
/// File & Technical Specs, then every video, audio and subtitle stream.
struct MediaInfoSheet: View {
    let item: MediaItemDetailDTO
    var playbackPlan: PlaybackPlan? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                MediaInfoSections(item: item, playbackPlan: playbackPlan)
            }
            .navigationTitle("Media info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The Media Info list sections, shared by the detail page's sheet and the player's Info sheet.
struct MediaInfoSections: View {
    let item: MediaItemDetailDTO
    var playbackPlan: PlaybackPlan? = nil

    private var videoStreams: [StreamInfo] { item.streams.filter { $0.type == "video" } }
    private var audioStreams: [StreamInfo] { item.streams.filter { $0.type == "audio" } }
    private var subtitleStreams: [StreamInfo] { item.streams.filter { $0.type == "subtitle" } }

    private var resolutionText: String {
        let label = DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight)
        if let w = item.videoWidth, let h = item.videoHeight, w > 0, h > 0 {
            return label.map { "\($0) (\(w)×\(h))" } ?? "\(w)×\(h)"
        }
        return label ?? "—"
    }

    var body: some View {
            if let plan = playbackPlan {
                Section {
                    LabeledContent("Mode") {
                        Text(plan.modeLabel)
                            .foregroundStyle(plan.mode == "direct" ? LuneColor.healthy : (plan.mode == "remux" ? LuneColor.telemetry : LuneColor.warning))
                    }
                    LabeledContent("Video", value: MediaStreamLabels.videoDelivery(plan))
                    LabeledContent("Audio", value: MediaStreamLabels.audioDelivery(plan))
                    LabeledContent("Hardware accel", value: MediaStreamLabels.hardwareAcceleration(plan))
                } header: {
                    Text("Playback session")
                } footer: {
                    if !plan.reason.isEmpty { Text(plan.reason) }
                }
            }

            if !item.directors.isEmpty || !item.writers.isEmpty || item.releaseDate != nil || !item.studios.isEmpty {
                Section("Information") {
                    if !item.directors.isEmpty {
                        LabeledContent("Director", value: item.directors.joined(separator: ", "))
                    }
                    if !item.writers.isEmpty {
                        LabeledContent("Writers", value: item.writers.joined(separator: ", "))
                    }
                    if let release = item.releaseDate, !release.isEmpty {
                        LabeledContent("Released", value: release)
                    }
                    if !item.studios.isEmpty {
                        LabeledContent("Studio", value: item.studios.joined(separator: ", "))
                    }
                }
            }

            Section("File & technical specs") {
                LabeledContent("Container", value: item.container?.uppercased() ?? "—")
                LabeledContent("Resolution", value: resolutionText)
                LabeledContent("Dynamic range", value: DetailFormatting.hdrLabel(item.videoHDR) ?? "SDR")
                LabeledContent("Bitrate", value: DetailFormatting.bitrateLabel(item.bitrate) ?? "—")
                LabeledContent("File size", value: DetailFormatting.fileSizeLabel(item.fileSize) ?? "—")
                LabeledContent("Duration", value: DetailFormatting.durationLabel(ms: item.durationMS) ?? "—")
                if let releaseGroup = item.releaseGroup, !releaseGroup.isEmpty {
                    LabeledContent("Release group", value: releaseGroup)
                }
                if let tmdbID = item.tmdbID, !tmdbID.isEmpty {
                    LabeledContent("TMDB ID", value: tmdbID)
                }
                if let imdbID = item.imdbID, !imdbID.isEmpty {
                    LabeledContent("IMDb ID", value: imdbID)
                }
            }
            .luneTabular()

            if !videoStreams.isEmpty {
                Section("Video streams") {
                    ForEach(videoStreams) { streamRow($0) }
                }
            }
            if !audioStreams.isEmpty {
                Section("Audio streams") {
                    ForEach(audioStreams) { streamRow($0) }
                }
            }
            if !item.subtitles.isEmpty {
                Section("Subtitles") {
                    ForEach(item.subtitles) { subtitleRow($0) }
                }
            } else if !subtitleStreams.isEmpty {
                Section("Subtitles") {
                    ForEach(subtitleStreams) { streamRow($0) }
                }
            }
    }

    private func streamRow(_ stream: StreamInfo) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("#\(stream.index)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LuneColor.inkSecondary)
                .frame(width: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(MediaStreamLabels.primary(stream))
                    .font(.subheadline)
                if let secondary = MediaStreamLabels.secondary(stream) {
                    Text(secondary)
                        .font(.caption)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            }
            Spacer(minLength: 0)
            if stream.isDefault == true { tag("Default") }
            if stream.forced == true { tag("Forced", color: LuneColor.inkSecondary) }
        }
        .luneTabular()
    }

    private func subtitleRow(_ subtitle: SubtitleStreamDTO) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(DetailFormatting.languageDisplayName(subtitle.language))
                    .font(.subheadline)
                if !subtitle.label.isEmpty {
                    Text(subtitle.label)
                        .font(.caption)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            }
            Spacer(minLength: 0)
            if let format = subtitle.format, !format.isEmpty { tag(format.uppercased()) }
            if let source = subtitle.source, !source.isEmpty { tag(source.capitalized) }
            if subtitle.forced == true { tag("Forced", color: LuneColor.inkSecondary) }
            if subtitle.requiresBurnIn == true { tag("Burn-in", color: LuneColor.warning) }
        }
    }

    private func tag(_ text: String, color: Color = LuneColor.inkSecondary) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}
