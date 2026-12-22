import SwiftUI
import LuneKit
import LuneUI

/// Languages offered for the synced `audio_language` / `subtitle_language` preferences
/// (same list as lune-web's Preferences).
private enum PreferenceLanguage {
    static let codes = ["ja", "en", "es", "fr", "de", "ko", "zh", "pt", "it"]

    static func name(_ code: String) -> String {
        switch code.lowercased() {
        case "ja": return "Japanese (日本語)"
        case "en": return "English"
        default:
            return Locale(identifier: "en").localizedString(forLanguageCode: code)?.capitalized ?? code.uppercased()
        }
    }

    /// Unset audio plays the track the file marks as default.
    static func audioLabel(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return "File's default track" }
        return name(code)
    }

    /// The server treats an unset subtitle language as English.
    static func subtitleLabel(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return name("en") }
        return name(code)
    }
}

/// The three synced auto-skip preferences (`auto_skip_intro` / `_recap` / `_credits`).
private enum AutoSkipSetting: String, CaseIterable, Identifiable {
    case intro
    case recap
    case credits

    var id: String { rawValue }

    var title: String {
        switch self {
        case .intro: return "Skip intro"
        case .recap: return "Skip recap"
        case .credits: return "Skip credits"
        }
    }

    var dialogMessage: String {
        switch self {
        case .intro, .recap:
            return "After \(SkipSegmentTracker.countdownSeconds) Seconds counts down on the Skip button; press Menu to keep watching. Applies on every device you use."
        case .credits:
            return "Episodes only: skips end credits and next-episode previews, and goes straight to the next episode when Autoplay next episode is on. Movie credits are never skipped automatically."
        }
    }
}

/// Native Apple TV 2-column Settings screen: calm brand & account summary on the left,
/// standard tvOS grouped `Form` with native sections, pickers, toggles, and buttons on the right.
struct SettingsView: View {
    let user: UserDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together

    @State private var prefs: UserPreferences
    /// `prefs` as last saved or sent, to tell what a change changed.
    @State private var sentPrefs: UserPreferences
    @State private var playerEngine: PlayerEnginePreference = PlayerEnginePreference.current
    @State private var losslessAudio: Bool = AudioBridgePreference.isLosslessEnabled
    @State private var showEngineDialog = false
    @State private var showAppearanceDialog = false
    @AppStorage(LuneAppearance.userDefaultsKey) private var appearance: LuneAppearance = .system
    @State private var showTopShelfStyleDialog = false
    @State private var topShelfStyle: TopShelfStyle = TopShelfStyle.current
    @State private var errorMessage: String?
    @State private var showAnimePresetDialog = false
    @State private var showAudioLanguageDialog = false
    @State private var showSubtitleLanguageDialog = false
    @State private var autoSkipDialog: AutoSkipSetting?
    @State private var showSubtitleSizeDialog = false
    @State private var showSubtitleColorDialog = false
    @State private var showProfileIconPicker = false
    @State private var showWatchTogetherJoin = false
    @State private var showWatchTogetherPeople = false
    @State private var showWatchTogetherPolicyDialog = false
    @State private var watchTogetherPolicy: TogetherInvitePolicy?
    @State private var showAbout = false
    @State private var showForgetServerDialog = false
    @State private var showSwitchServerDialog = false
    @State private var showSignOutDialog = false
    @FocusState private var isSignOutFocused: Bool
    @FocusState private var isForgetServerFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    init(user: UserDTO) {
        self.user = user
        _prefs = State(initialValue: user.preferences)
        _sentPrefs = State(initialValue: user.preferences)
    }

    private var appVersionLabel: String {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let serverVersion = session.systemInfo?.version
        switch (shortVersion, serverVersion) {
        case let (app?, server?) where !app.isEmpty && !server.isEmpty:
            return "Version \(app) · Server \(server)"
        case let (_, server?) where !server.isEmpty:
            return "Version \(server)"
        case let (app?, _) where !app.isEmpty:
            return "Version \(app)"
        default:
            return "Lune for Apple TV"
        }
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            HStack(spacing: 0) {
                leftSummaryColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        width * 0.38
                    }

                rightSettingsForm
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: session.currentUser?.preferences) { _, updated in
            if updated != nil { showSavedPreferences() }
        }
        .sheet(isPresented: $showProfileIconPicker) {
            ProfileIconPickerSheet()
        }
        .fullScreenCover(isPresented: $showWatchTogetherJoin) {
            WatchTogetherJoinView()
        }
        .fullScreenCover(isPresented: $showWatchTogetherPeople) {
            WatchTogetherPeopleView()
        }
        .task {
            if session.systemInfo?.watchTogetherEnabled == true {
                watchTogetherPolicy = (try? await session.client.togetherPeople().invitePolicy) ?? .everyone
            }
        }
        .sheet(isPresented: $showAbout) {
            AboutSheet(
                versionLabel: appVersionLabel,
                tagline: session.systemInfo?.tagline
            )
        }
    }

    // MARK: - Left Column (Brand & Account Summary)

    private var leftSummaryColumn: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)

            LuneHorizonMark(size: 72, includeClearspace: false)

            VStack(spacing: 8) {
                Text("Lune")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)

                Text(appVersionLabel)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(LuneColor.inkMuted)
                    .luneTabular()
            }

            VStack(spacing: 10) {
                Text(user.displayName)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(LuneColor.ink)

                Text("@\(user.username)")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(LuneColor.inkSecondary)

                if user.isKids || (user.maxContentRating?.isEmpty == false) {
                    HStack(spacing: 8) {
                        if user.isKids {
                            LuneGlassPill("Kids")
                        }
                        if let rating = user.maxContentRating, !rating.isEmpty {
                            LuneGlassPill(rating)
                        }
                    }
                    .padding(.top, 2)
                }

                ServerStatusLabel()
                    .padding(.top, 4)

                if let url = session.serverURL {
                    Text(url.absoluteString)
                        .font(.system(size: 18, weight: .regular, design: .monospaced))
                        .foregroundStyle(LuneColor.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.top, 16)

            // Quiet save / error status
            Group {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(minHeight: 28)
            .padding(.top, 8)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
    }

    // MARK: - Right Column (Native tvOS Form)

    private var rightSettingsForm: some View {
        Form {
            Section {
                SettingsSectionHeader("Display")
                Button {
                    showAppearanceDialog = true
                } label: {
                    HStack {
                        Text("Appearance")
                        Spacer()
                        Label(appearance.displayName, systemImage: appearance.systemImage)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Appearance",
                    isPresented: $showAppearanceDialog,
                    titleVisibility: .visible
                ) {
                    ForEach(LuneAppearance.allCases) { option in
                        Button(option.displayName) {
                            appearance = option
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Match Apple TV follows Settings ▸ General ▸ Appearance. Playback always stays dark.")
                }

                Button {
                    showTopShelfStyleDialog = true
                } label: {
                    HStack {
                        Text("Top Shelf")
                        Spacer()
                        Text(topShelfStyle.displayName)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Top Shelf style",
                    isPresented: $showTopShelfStyleDialog,
                    titleVisibility: .visible
                ) {
                    ForEach(TopShelfStyle.allCases) { style in
                        Button(style.displayName) {
                            topShelfStyle = style
                            TopShelfStyle.current = style
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Choose how Continue watching appears on the Apple TV Home Screen when Lune is in the top row.")
                }
            }

            Section {
                SettingsSectionHeader("Notifications")
                Toggle(
                    "In-app notifications",
                    isOn: Binding(
                        get: { prefs.isNotificationsEnabled },
                        set: { newValue in
                            prefs.notificationsEnabled = newValue
                            savePreferences()
                        }
                    )
                )
                SettingsSectionFooter(
                    "Show Notifications in the sidebar for Watch Together invites, request updates, and alerts."
                )
            }

            Section {
                SettingsSectionHeader("Player")
                Button {
                    showEngineDialog = true
                } label: {
                    HStack {
                        Text("Player engine")
                        Spacer()
                        Text(playerEngine.displayName)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Player engine",
                    isPresented: $showEngineDialog,
                    titleVisibility: .visible
                ) {
                    ForEach(PlayerEnginePreference.allCases) { engine in
                        Button(engine.displayName) {
                            playerEngine = engine
                            PlayerEnginePreference.current = engine
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }

                if playerEngine == .aether {
                    Toggle(
                        "Lossless audio",
                        isOn: Binding(
                            get: { losslessAudio },
                            set: { newValue in
                                losslessAudio = newValue
                                AudioBridgePreference.isLosslessEnabled = newValue
                            }
                        )
                    )
                    SettingsSectionFooter(
                        "Outputs uncompressed LPCM (up to 7.1) while keeping Atmos passthrough intact. Turn off for legacy ARC receivers."
                    )
                }
            }

            Section {
                SettingsSectionHeader("Playback")
                Button {
                    showAudioLanguageDialog = true
                } label: {
                    HStack {
                        Text("Audio language")
                        Spacer()
                        Text(PreferenceLanguage.audioLabel(prefs.audioLanguage))
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Audio language",
                    isPresented: $showAudioLanguageDialog,
                    titleVisibility: .visible
                ) {
                    Button(PreferenceLanguage.audioLabel(nil)) {
                        prefs.audioLanguage = nil
                        savePreferences()
                    }
                    ForEach(PreferenceLanguage.codes, id: \.self) { code in
                        Button(PreferenceLanguage.name(code)) {
                            prefs.audioLanguage = code
                            savePreferences()
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Plays this language when a file has it, otherwise the file's default track. Anime set to Subbed or Dubbed follows that choice instead.")
                }

                Button {
                    showSubtitleLanguageDialog = true
                } label: {
                    HStack {
                        Text("Subtitle language")
                        Spacer()
                        Text(PreferenceLanguage.subtitleLabel(prefs.subtitleLanguage))
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Subtitle language",
                    isPresented: $showSubtitleLanguageDialog,
                    titleVisibility: .visible
                ) {
                    ForEach(PreferenceLanguage.codes, id: \.self) { code in
                        Button(PreferenceLanguage.name(code)) {
                            prefs.subtitleLanguage = code
                            savePreferences()
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Your language: subtitles in it turn on whenever the audio is in another language.")
                }

                Button {
                    showAnimePresetDialog = true
                } label: {
                    HStack {
                        Text("Anime audio & subtitles")
                        Spacer()
                        Text(prefs.animeAudio.displayName)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Anime audio & subtitles",
                    isPresented: $showAnimePresetDialog,
                    titleVisibility: .visible
                ) {
                    ForEach(AnimeAudioMode.allCases) { mode in
                        Button(mode.displayName) { setAnimeAudio(mode) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Only for anime libraries. Movies, TV and everything else follow your audio and subtitle languages.")
                }

                Toggle(
                    "Always show subtitles",
                    isOn: Binding(
                        get: { prefs.subtitlesEnabled },
                        set: { newValue in
                            prefs.subtitlesEnabled = newValue
                            savePreferences()
                        }
                    )
                )

                Toggle(
                    "Autoplay next episode",
                    isOn: Binding(
                        get: { prefs.autoplayNext },
                        set: { newValue in
                            prefs.autoplayNext = newValue
                            savePreferences()
                        }
                    )
                )

                Toggle(
                    "Combine Next up",
                    isOn: Binding(
                        get: { prefs.combineNextUp },
                        set: { newValue in
                            prefs.combineNextUp = newValue
                            savePreferences()
                        }
                    )
                )
                SettingsSectionFooter(
                    "When Always show subtitles is off, subtitles still turn on when the audio isn't in your subtitle language. Anime follows Anime audio & subtitles."
                )
            }

            Section {
                SettingsSectionHeader("Subtitle style")
                SubtitleStylePreviewRow(style: prefs.effectiveSubtitleStyle)

                Button {
                    showSubtitleSizeDialog = true
                } label: {
                    HStack {
                        Text("Size")
                        Spacer()
                        Text(prefs.effectiveSubtitleStyle.size.displayName)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Subtitle size",
                    isPresented: $showSubtitleSizeDialog,
                    titleVisibility: .visible
                ) {
                    ForEach(SubtitleStyle.Size.allCases) { size in
                        Button(size.displayName) {
                            updateSubtitleStyle { $0.size = size }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }

                Button {
                    showSubtitleColorDialog = true
                } label: {
                    HStack {
                        Text("Color")
                        Spacer()
                        Text(prefs.effectiveSubtitleStyle.color.displayName)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Subtitle color",
                    isPresented: $showSubtitleColorDialog,
                    titleVisibility: .visible
                ) {
                    ForEach(SubtitleStyle.Color.allCases) { color in
                        Button(color.displayName) {
                            updateSubtitleStyle { $0.color = color }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }

                Toggle(
                    "Background",
                    isOn: Binding(
                        get: { prefs.effectiveSubtitleStyle.background },
                        set: { newValue in updateSubtitleStyle { $0.background = newValue } }
                    )
                )

                Toggle(
                    "Outline",
                    isOn: Binding(
                        get: { prefs.effectiveSubtitleStyle.outline },
                        set: { newValue in updateSubtitleStyle { $0.outline = newValue } }
                    )
                )

                SettingsSectionFooter("Applies to text subtitles in both players and on every device you use. Picture-based subtitles (PGS, DVD) keep their own look.")
            }

            Section {
                SettingsSectionHeader("Skip intros & credits")
                ForEach(AutoSkipSetting.allCases) { setting in
                    Button {
                        autoSkipDialog = setting
                    } label: {
                        HStack {
                            Text(setting.title)
                            Spacer()
                            Text(autoSkipMode(setting).displayName)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .confirmationDialog(
                    autoSkipDialog?.title ?? "",
                    isPresented: Binding(
                        get: { autoSkipDialog != nil },
                        set: { if !$0 { autoSkipDialog = nil } }
                    ),
                    titleVisibility: .visible,
                    presenting: autoSkipDialog
                ) { setting in
                    ForEach(AutoSkipMode.allCases) { mode in
                        Button(mode.displayName) {
                            setAutoSkipMode(mode, for: setting)
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { setting in
                    Text(setting.dialogMessage)
                }

                SettingsSectionFooter("Skip buttons appear whenever Lune knows where an intro, recap or credits are: from the file's chapters, or from community timestamps on TheIntroDB and IntroDB.")
            }

            Section {
                SettingsSectionHeader("Ratings")
                ForEach(session.availableRatingSources, id: \.self) { source in
                    Toggle(
                        source.displayName,
                        isOn: Binding(
                            get: { prefs.effectiveRatingSources.contains(source) },
                            set: { enabled in
                                toggleRatingSource(source, enabled: enabled)
                            }
                        )
                    )
                }

                SettingsSectionFooter("Choose which ratings appear on the Home banner and media pages.")

                // Explains the TMDB fallback (same wording as lune-web). Only while it can apply:
                // some source active and TMDB not among them. Names the source filters use.
                if let primary = tmdbFallbackNoteSource {
                    SettingsSectionFooter("New titles often have no score from your sources yet. Their TMDB score is shown instead once enough people have rated it (50 votes, or 10 for an episode), and your source takes over as soon as it has one. Filters and Top rated use \(primary.displayName) only.")
                }
            }

            Section {
                SettingsSectionHeader("Poster badges")
                ForEach(PosterBadge.allCases, id: \.self) { badge in
                    Toggle(
                        LuneShellFormat.badgeDisplayName(badge),
                        isOn: Binding(
                            get: { (prefs.posterBadges ?? []).contains(badge) },
                            set: { enabled in
                                toggleBadge(badge, enabled: enabled)
                            }
                        )
                    )
                }

                SettingsSectionFooter("Posters are clean by default. Enable badges to overlay metadata.")
            }

            if session.systemInfo?.watchTogetherEnabled == true {
                Section {
                    SettingsSectionHeader("Watch Together")
                    Button {
                        showWatchTogetherJoin = true
                    } label: {
                        HStack {
                            Text("Join a room")
                            Spacer()
                            if !together.invites.isEmpty {
                                Label(
                                    together.invites.count == 1 ? "1 invite" : "\(together.invites.count) invites",
                                    systemImage: "envelope.badge.fill"
                                )
                                .foregroundStyle(.secondary)
                            } else {
                                Label("Enter code", systemImage: "person.2")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button {
                        showWatchTogetherPolicyDialog = true
                    } label: {
                        HStack {
                            Text("Who can invite you")
                            Spacer()
                            Text(watchTogetherPolicyLabel(watchTogetherPolicy ?? .everyone))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .confirmationDialog(
                        "Who can invite you",
                        isPresented: $showWatchTogetherPolicyDialog,
                        titleVisibility: .visible
                    ) {
                        Button("Anyone on this server") {
                            updateWatchTogetherPolicy(.everyone)
                        }
                        Button("Only my favorites") {
                            updateWatchTogetherPolicy(.favourites)
                        }
                        Button("Nobody") {
                            updateWatchTogetherPolicy(.nobody)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Profiles in your own household can invite you unless you choose Nobody.")
                    }

                    Button {
                        showWatchTogetherPeople = true
                    } label: {
                        HStack {
                            Text("People & groups")
                            Spacer()
                            Text("Manage")
                                .foregroundStyle(.secondary)
                        }
                    }

                    SettingsSectionFooter("Start a room from any movie or episode page. Profiles in your own household can invite you unless you choose Nobody.")
                }
            }

            Section {
                SettingsSectionHeader("Account")
                Button {
                    router.showProfileSwitcher = true
                } label: {
                    HStack {
                        Text("Switch profile")
                        Spacer()
                        Label((session.currentUser ?? user).displayName, systemImage: "person.2")
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    showProfileIconPicker = true
                } label: {
                    let activeUser = session.currentUser ?? user
                    let activeIcon = activeUser.avatarIcon
                    HStack {
                        Text("Profile avatar")
                        Spacer()
                        HStack(spacing: 12) {
                            ProfileAvatarCircle(
                                avatarURL: activeUser.avatarURL,
                                avatarIcon: activeIcon,
                                size: 38
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(LuneColor.tone.opacity(0.22), lineWidth: 1)
                            )

                            Text(ProfileIcon.label(for: activeIcon))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let device = session.airlockDevice, let host = session.serverURL?.host() {
                    HStack {
                        Text("Airlock")
                        Spacer()
                        Label("This Apple TV is paired with \(host)", systemImage: "lock.shield")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Paired as \(device.label)")
                }

                Button("Switch server") {
                    showSwitchServerDialog = true
                }
                .confirmationDialog("Switch server?", isPresented: $showSwitchServerDialog, titleVisibility: .visible) {
                    Button("Switch server") {
                        Task { await session.signOut(disconnectServer: true) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Signs you out here. You’ll need to sign in again, on this server too.")
                }

                Button {
                    showForgetServerDialog = true
                } label: {
                    Text("Forget this server")
                        .fontWeight(isForgetServerFocused ? .semibold : .regular)
                        .foregroundStyle(isForgetServerFocused ? LuneColor.dangerOnLight : LuneColor.danger)
                }
                .focused($isForgetServerFocused)
                .confirmationDialog(
                    "Forget \(session.serverURL?.host() ?? "this server")?",
                    isPresented: $showForgetServerDialog,
                    titleVisibility: .visible
                ) {
                    Button("Forget server", role: .destructive) {
                        Task { await session.forgetServer() }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(session.airlockDevice != nil
                        ? "Signs out and removes this Apple TV from the server. To connect again you'll need a new pairing code from your phone."
                        : "Signs out and removes the server's address from this Apple TV.")
                }

                Button {
                    showSignOutDialog = true
                } label: {
                    Text("Sign out")
                        .fontWeight(isSignOutFocused ? .semibold : .regular)
                        .foregroundStyle(isSignOutFocused ? LuneColor.dangerOnLight : LuneColor.danger)
                }
                .focused($isSignOutFocused)
                .confirmationDialog("Sign out of Lune?", isPresented: $showSignOutDialog, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive) {
                        Task { await session.signOut(disconnectServer: false) }
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }

            Section {
                SettingsSectionHeader("About")
                Button {
                    showAbout = true
                } label: {
                    HStack {
                        Text("About Lune")
                        Spacer()
                        Text(appVersionLabel)
                            .foregroundStyle(.secondary)
                            .luneTabular()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(LuneSettingsToggleStyle())
        // In Light mode the system's default row label style dims to the same grey as the
        // `confirmationDialog` backdrop, so labels vanish behind the dialog. Pin explicit ink
        // in Light only; Dark keeps the system style (which flips to black on the white focus platter).
        .modifier(LightModeFormInk(isLight: colorScheme == .light))
        .scrollClipDisabled()
        .contentMargins(.horizontal, 40, for: .scrollContent)
        .padding(.trailing, 48)
    }

    // MARK: - Preference Mutations

    private func watchTogetherPolicyLabel(_ policy: TogetherInvitePolicy) -> String {
        switch policy {
        case .everyone: return "Anyone on this server"
        case .favourites: return "Only my favorites"
        case .nobody: return "Nobody"
        }
    }

    private func updateWatchTogetherPolicy(_ next: TogetherInvitePolicy) {
        let previous = watchTogetherPolicy
        watchTogetherPolicy = next
        errorMessage = nil
        Task {
            do {
                try await session.client.setTogetherInvitePolicy(next)
            } catch {
                watchTogetherPolicy = previous
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t update Watch Together setting.")
            }
        }
    }

    private func autoSkipMode(_ setting: AutoSkipSetting) -> AutoSkipMode {
        switch setting {
        case .intro: return prefs.autoSkipIntro
        case .recap: return prefs.autoSkipRecap
        case .credits: return prefs.autoSkipCredits
        }
    }

    private func setAutoSkipMode(_ mode: AutoSkipMode, for setting: AutoSkipSetting) {
        switch setting {
        case .intro: prefs.autoSkipIntro = mode
        case .recap: prefs.autoSkipRecap = mode
        case .credits: prefs.autoSkipCredits = mode
        }
        savePreferences()
    }

    private func updateSubtitleStyle(_ change: (inout SubtitleStyle) -> Void) {
        var style = prefs.effectiveSubtitleStyle
        change(&style)
        guard style != prefs.subtitleStyle else { return }
        prefs.subtitleStyle = style
        savePreferences()
    }

    /// Selected sources the server offers (as `AuthSession.activeRatingSources`, but from the
    /// preferences being edited here) are non-empty and exclude TMDB, so the fallback can apply.
    /// The source filters and Top Rated use, when the TMDB fallback note applies (some source
    /// active and TMDB not among them); `nil` hides the note.
    private var tmdbFallbackNoteSource: RatingSource? {
        let active = RatingSource.active(enabled: prefs.effectiveRatingSources, available: session.availableRatingSources)
        guard let first = active.first, !active.contains(.tmdb) else { return nil }
        return first
    }

    private func toggleRatingSource(_ source: RatingSource, enabled: Bool) {
        var current = prefs.effectiveRatingSources
        if enabled {
            if !current.contains(source) {
                current.append(source)
            }
        } else {
            current.removeAll { $0 == source }
        }
        prefs.ratingSources = current
        savePreferences()
    }

    private func toggleBadge(_ badge: PosterBadge, enabled: Bool) {
        var current = prefs.posterBadges ?? []
        if enabled {
            if !current.contains(badge) {
                current.append(badge)
            }
        } else {
            current.removeAll { $0 == badge }
        }
        prefs.posterBadges = current
        savePreferences()
    }

    /// Saves the anime-only choice.
    private func setAnimeAudio(_ mode: AnimeAudioMode) {
        prefs.animeAudio = mode
        savePreferences()
    }

    private func savePreferences() {
        let base = sentPrefs
        let edited = prefs
        sentPrefs = edited
        errorMessage = nil

        Task {
            do {
                try await session.changePreferences(from: base, to: edited)
                if edited.changesLoadedPages(from: base) { router.notifyLibraryMutation() }
            } catch {
                errorMessage = error.plainMessage.map { "Couldn’t save that. \($0)" }
                showSavedPreferences()
            }
        }
    }

    /// Shows what the server has, plus anything still being saved.
    private func showSavedPreferences() {
        guard let current = session.currentPreferences else { return }
        prefs = current
        sentPrefs = current
    }
}

/// Non-focusable sample cue on a dark, video-like strip, so the chosen subtitle style is visible
/// as it changes (lune-web's Preferences shows the same live sample).
private struct SubtitleStylePreviewRow: View {
    let style: SubtitleStyle

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.22), Color(white: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text("Subtitles will look like this.")
                .font(.system(size: 40 * style.fontScale, weight: .medium))
                .foregroundStyle(style.textColor)
                .subtitleGlyphEffects(style, shadowOpacity: 0.9)
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .subtitleBox(style, opacity: 0.68)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
        .environment(\.colorScheme, .dark)
        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        .listRowBackground(Color.clear)
        .accessibilityHidden(true)
    }
}

/// Settings on/off rows drawn like the picker rows (label left, value right in `.secondary`).
///
/// The system tvOS toggle draws its "On"/"Off" in the row's foreground style, so with
/// `LightModeFormInk` pinning ink in Light mode the values came out black while every picker value
/// (Appearance, languages, subtitle size and colour) was grey. Pressing the row flips the value.
struct LuneSettingsToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack {
                configuration.label
                Spacer()
                Text(configuration.isOn ? "On" : "Off")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Applies explicit `LuneColor.ink` to Settings form rows only in Light mode (see `rightSettingsForm`).
struct LightModeFormInk: ViewModifier {
    let isLight: Bool

    func body(content: Content) -> some View {
        if isLight {
            content.foregroundStyle(LuneColor.ink)
        } else {
            content
        }
    }
}

// MARK: - Section Header / Footer Rows

/// Settings section header drawn as a plain, non-focusable form row.
///
/// tvOS hides a grouped `Form`'s `Section` header slot while focus is outside the form (e.g. in the
/// `.sidebarAdaptable` tab bar) and fades it in when focus enters, so headers seemed to "pop up".
/// A regular row is always laid out, so the headers are present from the first frame.
struct SettingsSectionHeader: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        // Sentence case, never an uppercase eyebrow (lune-brand v3).
        Text(title)
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(LuneColor.inkSecondary)
            .padding(.bottom, LuneSpacing.formSectionHeaderBottom)
            // Sit on the bottom edge of the (minimum-height) row, just above the rows it labels.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
            .listRowBackground(Color.clear)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Settings section footer drawn as a plain, non-focusable form row (see `SettingsSectionHeader`).
struct SettingsSectionFooter: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(LuneColor.inkSecondary)
            .padding(.top, 8)
            .listRowBackground(Color.clear)
    }
}

// MARK: - About Sheet

private struct AboutSheet: View {
    let versionLabel: String
    let tagline: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            VStack(spacing: 36) {
                VStack(spacing: 14) {
                    LuneHorizonMark(size: 72, includeClearspace: false)

                    Text("Lune")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(LuneColor.ink)

                    Text((tagline?.isEmpty == false ? tagline : nil) ?? "Your universe. Your media.")
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(LuneColor.inkSecondary)

                    Text(versionLabel)
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(LuneColor.inkMuted)
                        .luneTabular()
                }

                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        Image("tmdb_logo")
                            .resizable()
                            .scaledToFit()
                            .frame(height: 22)
                            .accessibilityLabel("The Movie Database (TMDB)")

                        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(LuneColor.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()
                        .overlay(LuneColor.hairline)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("IMDb")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(LuneColor.ink)

                        Text("Information courtesy of IMDb (https://www.imdb.com). Used with permission.")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(LuneColor.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(36)
                .background(
                    RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous)
                        .fill(LuneColor.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous)
                        .strokeBorder(LuneColor.hairline, lineWidth: 1)
                )

                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(LuneColor.onAccent)
                        .padding(.horizontal, 44)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.glassProminent)
                .tint(LuneColor.accent)
            }
            .frame(maxWidth: 920)
            .padding(60)
        }
    }
}

/// Whether the server answers right now, asked again while Settings is open.
private struct ServerStatusLabel: View {
    @Environment(AuthSession.self) private var session

    /// nil until the first answer.
    @State private var isReachable: Bool?

    var body: some View {
        Group {
            switch isReachable {
            case nil: LuneStatusDot("Checking…", tone: .idle)
            case true?: LuneStatusDot("Connected", tone: .healthy)
            case false?: LuneStatusDot("Can’t reach the server", tone: .danger)
            }
        }
        .task {
            while !Task.isCancelled {
                let answered = (try? await session.client.systemInfo()) != nil
                guard !Task.isCancelled else { return }
                isReachable = answered
                try? await Task.sleep(for: .seconds(answered ? 30 : 10))
            }
        }
    }
}
