import SwiftUI
import LuneKit
import LuneUI

/// Languages offered for the synced `audio_language` / `subtitle_language` preferences
/// (same list as lune-web and the Apple TV app).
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
}

/// Settings sheet: profile, appearance, playback, subtitle style, auto-skip, ratings, poster
/// badges, streaming quality, Apple TV sign-in, server and About. Every preference except
/// Appearance is synced to the account, so it follows the user to the Apple TV and the web.
struct SettingsView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var prefs = UserPreferences()
    /// `prefs` as last saved or sent, to tell what a change changed.
    @State private var sentPrefs = UserPreferences()
    @State private var didLoadPrefs = false
    @AppStorage(LuneAppearance.userDefaultsKey) private var appearance: LuneAppearance = .system
    @State private var errorMessage: String?
    @State private var showAvatarPicker = false
    @State private var showApproveDevice = false
    @State private var showAirlockPair = false
    @State private var airlockEnabled = false
    @State private var confirmSignOut = false
    @State private var confirmSwitchServer = false
    @State private var showPasswordForm = false
    @State private var confirmForgetServer = false
    @State private var playerEngine: PlayerEnginePreference = PlayerEnginePreference.current
    @State private var losslessAudio: Bool = AudioBridgePreference.isLosslessEnabled

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    var body: some View {
        NavigationStack {
            Form {
                if let user = session.currentUser {
                    profileSection(user)
                }
                displaySection
                notificationsSection
                playbackSection
                audioLanguageSection
                subtitleLanguageSection
                animeAudioSection
                playbackOptionsSection
                subtitleStyleSection
                autoSkipSection
                ratingsSection
                posterBadgesSection
                devicesSection
                serverSection
                aboutSection
            }
            .toggleStyle(.luneSwitch)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showAvatarPicker) {
                ProfileIconPickerSheet()
            }
            .sheet(isPresented: $showPasswordForm) {
                ChangePasswordView()
            }
            .sheet(isPresented: $showApproveDevice) {
                ApproveDeviceView()
            }
            .sheet(isPresented: $showAirlockPair) {
                AirlockPairDeviceView()
            }
            .task {
                // "Pair a device" only makes sense on servers running Airlock.
                airlockEnabled = (try? await session.client.airlockStatus())?.enabled ?? false
            }
            .alert("Couldn't save", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .appNotices(router)
        .onAppear {
            guard !didLoadPrefs, session.currentUser != nil else { return }
            showSavedPreferences()
            didLoadPrefs = true
        }
        .onChange(of: session.currentUser?.preferences) { _, updated in
            if updated != nil { showSavedPreferences() }
        }
    }

    // MARK: - Sections

    private func profileSection(_ user: UserDTO) -> some View {
        Section {
            HStack(spacing: 14) {
                ProfileAvatarView(avatarURL: user.avatarURL, avatarIcon: user.avatarIcon, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.displayName)
                        .font(.headline)
                    Text("@\(user.username)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            Button {
                showAvatarPicker = true
            } label: {
                LabeledContent("Profile avatar", value: ProfileIcon.label(for: user.avatarIcon))
            }
            .foregroundStyle(LuneColor.ink)

            Button {
                dismiss()
                router.showProfileSwitcher = true
            } label: {
                Label("Switch profile", systemImage: "person.2")
            }

            // Kids and household profiles sign in through their owner and have no password.
            if !user.isKids, !user.isManaged {
                Button {
                    showPasswordForm = true
                } label: {
                    Label("Change password", systemImage: "key")
                }
            }
        }
    }

    private var displaySection: some View {
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(LuneAppearance.allCases) { option in
                    Label(option.displayName, systemImage: option.systemImage).tag(option)
                }
            }
        } header: {
            Text("Display")
        } footer: {
            Text("Match system follows Settings ▸ Display & Brightness. Playback and artwork banners always stay dark.")
        }
    }

    private var notificationsSection: some View {
        Section {
            Toggle("In-app notifications", isOn: Binding(
                get: { prefs.isNotificationsEnabled },
                set: { newValue in
                    prefs.notificationsEnabled = newValue
                    save()
                }
            ))
        } header: {
            Text("Notifications")
        } footer: {
            Text("Show the Notifications bell in the navigation bar for Watch Together invites, request updates, and alerts.")
        }
    }

    // Playback rows carry the Apple TV app's explanations, one footer per row.
    private var playbackSection: some View {
        Section {
            Picker("Player engine", selection: $playerEngine) {
                ForEach(PlayerEnginePreference.allCases) { engine in
                    Text(engine.displayName).tag(engine)
                }
            }
            .onChange(of: playerEngine) { _, engine in
                PlayerEnginePreference.current = engine
            }

            if playerEngine == .aether {
                Toggle("Lossless audio", isOn: $losslessAudio)
                    .onChange(of: losslessAudio) { _, enabled in
                        AudioBridgePreference.isLosslessEnabled = enabled
                    }
            }
        } header: {
            Text("Playback")
        } footer: {
            if playerEngine == .aether {
                Text("AetherEngine plays most files directly. Lossless Audio outputs uncompressed LPCM (up to 7.1) while keeping Atmos intact. Applies to this device only.")
            } else {
                Text("Apple native player uses AVKit with the server converting what it can't play. Applies to this device only.")
            }
        }
    }

    private var audioLanguageSection: some View {
        Section {
            Picker("Audio language", selection: binding(\.audioLanguage)) {
                Text("File's default track").tag(String?.none)
                ForEach(PreferenceLanguage.codes, id: \.self) { code in
                    Text(PreferenceLanguage.name(code)).tag(Optional(code))
                }
            }
        } footer: {
            Text("Plays this language when a file has it, otherwise the file's default track. Anime set to Subbed or Dubbed follows that choice instead.")
        }
    }

    private var subtitleLanguageSection: some View {
        Section {
            // The server treats an unset subtitle language as English.
            Picker("Subtitle language", selection: Binding(
                get: { prefs.subtitleLanguage?.isEmpty == false ? prefs.subtitleLanguage! : "en" },
                set: { prefs.subtitleLanguage = $0; save() }
            )) {
                ForEach(PreferenceLanguage.codes, id: \.self) { code in
                    Text(PreferenceLanguage.name(code)).tag(code)
                }
            }
        } footer: {
            Text("Your language: subtitles in it turn on whenever the audio is in another language.")
        }
    }

    private var animeAudioSection: some View {
        Section {
            Picker("Anime audio & subtitles", selection: binding(\.animeAudio)) {
                ForEach(AnimeAudioMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
        } footer: {
            Text("Only for anime libraries. Movies, TV and everything else follow your audio and subtitle languages.")
        }
    }

    private var playbackOptionsSection: some View {
        Section {
            Toggle("Always show subtitles", isOn: binding(\.subtitlesEnabled))
            Toggle("Autoplay next episode", isOn: binding(\.autoplayNext))
            Toggle("Combine Next up", isOn: binding(\.combineNextUp))

            Picker("Streaming quality", selection: binding(\.maxBitrate)) {
                Text("Auto").tag(Int64?.none)
                Text("4K · 20 Mbps").tag(Optional<Int64>(20_000_000))
                Text("1080p · 10 Mbps").tag(Optional<Int64>(10_000_000))
                Text("720p · 4 Mbps").tag(Optional<Int64>(4_000_000))
                Text("480p · 2 Mbps").tag(Optional<Int64>(2_000_000))
            }
        } footer: {
            Text("When Always show subtitles is off, subtitles still turn on when the audio isn't in your subtitle language. Anime follows Anime audio & subtitles. A quality limit makes the server convert files above it.")
        }
    }

    private var subtitleStyleSection: some View {
        Section {
            SubtitleStylePreview(style: prefs.effectiveSubtitleStyle)
                .listRowInsets(EdgeInsets())

            Picker("Size", selection: styleBinding(\.size)) {
                ForEach(SubtitleStyle.Size.allCases) { size in
                    Text(size.displayName).tag(size)
                }
            }
            Picker("Color", selection: styleBinding(\.color)) {
                ForEach(SubtitleStyle.Color.allCases) { color in
                    Text(color.displayName).tag(color)
                }
            }
            Toggle("Background", isOn: styleBinding(\.background))
            Toggle("Outline", isOn: styleBinding(\.outline))
        } header: {
            Text("Subtitle style")
        } footer: {
            Text("Applies to text subtitles in both players and on every device you use. Picture-based subtitles (PGS, DVD) keep their own look.")
        }
    }

    private var autoSkipSection: some View {
        Section {
            Picker("Skip intro", selection: binding(\.autoSkipIntro)) {
                ForEach(AutoSkipMode.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Skip recap", selection: binding(\.autoSkipRecap)) {
                ForEach(AutoSkipMode.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Skip credits", selection: binding(\.autoSkipCredits)) {
                ForEach(AutoSkipMode.allCases) { Text($0.displayName).tag($0) }
            }
        } header: {
            Text("Skip intros & credits")
        } footer: {
            Text("Skip buttons appear whenever Lune knows where an intro, recap or credits are: from the file's chapters, or from community timestamps on TheIntroDB and IntroDB. After \(SkipSegmentTracker.countdownSeconds) seconds counts down on the Skip button; tap Keep watching to cancel. Credits are skipped on episodes only: Lune goes straight to the next episode when Autoplay next episode is on. Movie credits are never skipped automatically.")
        }
    }

    private var ratingsSection: some View {
        Section {
            ForEach(session.availableRatingSources, id: \.self) { source in
                Toggle(source.displayName, isOn: Binding(
                    get: { prefs.effectiveRatingSources.contains(source) },
                    set: { enabled in
                        var current = prefs.effectiveRatingSources
                        if enabled {
                            if !current.contains(source) { current.append(source) }
                        } else {
                            current.removeAll { $0 == source }
                        }
                        prefs.ratingSources = current
                        save()
                    }
                ))
            }
        } header: {
            Text("Ratings")
        } footer: {
            if let primary = tmdbFallbackNoteSource {
                Text("Choose which ratings appear on the Home banner and media pages. New titles often have no score from your sources yet. Their TMDB score is shown instead once enough people have rated it (50 votes, or 10 for an episode), and your source takes over as soon as it has one. Filters and Top rated use \(primary.displayName) only.")
            } else {
                Text("Choose which ratings appear on the Home banner and media pages.")
            }
        }
    }

    /// The source filters use, while the TMDB fallback note applies (some source active and TMDB
    /// not among them).
    private var tmdbFallbackNoteSource: RatingSource? {
        let active = RatingSource.active(enabled: prefs.effectiveRatingSources, available: session.availableRatingSources)
        guard let first = active.first, !active.contains(.tmdb) else { return nil }
        return first
    }

    private var posterBadgesSection: some View {
        Section {
            ForEach(PosterBadge.allCases, id: \.self) { badge in
                Toggle(LuneShellFormat.badgeDisplayName(badge), isOn: Binding(
                    get: { (prefs.posterBadges ?? []).contains(badge) },
                    set: { enabled in
                        var current = prefs.posterBadges ?? []
                        if enabled {
                            if !current.contains(badge) { current.append(badge) }
                        } else {
                            current.removeAll { $0 == badge }
                        }
                        prefs.posterBadges = current
                        save()
                    }
                ))
            }
        } header: {
            Text("Poster badges")
        } footer: {
            Text("Posters are clean by default. Enable badges to overlay metadata.")
        }
    }

    private var devicesSection: some View {
        Section {
            if airlockEnabled {
                Button {
                    showAirlockPair = true
                } label: {
                    Label("Pair a device", systemImage: "lock.shield")
                }
            }
            Button {
                showApproveDevice = true
            } label: {
                Label("Sign in an Apple TV", systemImage: "appletv")
            }
        } footer: {
            Text(airlockEnabled
                ? "Pair a device gives a TV or phone outside your home one code that lets it in and signs it in. Sign in an Apple TV approves the code an Apple TV shows."
                : "Enter the code your Apple TV shows to sign it in to this account.")
        }
    }

    private var serverSection: some View {
        Section("Server") {
            if let host = session.serverURL?.host() {
                LabeledContent("Address", value: host)
            }
            if let version = session.systemInfo?.version, !version.isEmpty {
                LabeledContent("Version", value: version)
            }
            if session.airlockDevice != nil, let host = session.serverURL?.host() {
                LabeledContent("Airlock") {
                    Label("This device is paired with \(host)", systemImage: "lock.shield")
                        .labelStyle(.titleOnly)
                }
            }
            Button("Switch server") {
                confirmSwitchServer = true
            }
            .confirmationDialog("Switch server?", isPresented: $confirmSwitchServer, titleVisibility: .visible) {
                Button("Switch server") {
                    Task { await session.signOut(disconnectServer: true) }
                }
            } message: {
                Text("Signs you out here. You’ll need to sign in again, on this server too.")
            }
            Button("Forget this server", role: .destructive) {
                confirmForgetServer = true
            }
            .confirmationDialog(
                "Forget \(session.serverURL?.host() ?? "this server")?",
                isPresented: $confirmForgetServer,
                titleVisibility: .visible
            ) {
                Button("Forget server", role: .destructive) {
                    Task { await session.forgetServer() }
                }
            } message: {
                Text(session.airlockDevice != nil
                    ? "Signs out and removes this device from the server. To connect again you'll need a new pairing code."
                    : "Signs out and removes the server's address from this device.")
            }
            Button("Sign out", role: .destructive) {
                confirmSignOut = true
            }
            .confirmationDialog("Sign out of Lune?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task { await session.signOut(disconnectServer: false) }
                }
            }
        }
    }

    private var aboutSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    LuneHorizonMark(size: 36, includeClearspace: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lune")
                            .font(.headline)
                        Text("Version \(appVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .luneTabular()
                    }
                }
                Image("tmdb_logo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 14)
                    .accessibilityLabel("The Movie Database (TMDB)")
                Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Information courtesy of IMDb (https://www.imdb.com). Used with permission.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        } header: {
            Text("About")
        }
    }

    // MARK: - Saving

    private func binding<Value>(_ keyPath: WritableKeyPath<UserPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { prefs[keyPath: keyPath] },
            set: { newValue in
                prefs[keyPath: keyPath] = newValue
                save()
            }
        )
    }

    private func styleBinding<Value>(_ keyPath: WritableKeyPath<SubtitleStyle, Value>) -> Binding<Value> {
        Binding(
            get: { prefs.effectiveSubtitleStyle[keyPath: keyPath] },
            set: { newValue in
                var style = prefs.effectiveSubtitleStyle
                style[keyPath: keyPath] = newValue
                guard style != prefs.subtitleStyle else { return }
                prefs.subtitleStyle = style
                save()
            }
        )
    }

    private func save() {
        let base = sentPrefs
        let edited = prefs
        sentPrefs = edited
        Task {
            do {
                try await session.changePreferences(from: base, to: edited)
                if edited.changesLoadedPages(from: base) { router.notifyLibraryMutation() }
            } catch {
                errorMessage = error.plainMessage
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

/// A sample cue on a dark, video-like strip, so the chosen style shows as it changes.
private struct SubtitleStylePreview: View {
    let style: SubtitleStyle

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.22), Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text("Subtitles will look like this.")
                .font(.system(size: 17 * style.fontScale, weight: .medium))
                .foregroundStyle(style.textColor)
                .subtitleGlyphEffects(style, shadowOpacity: 0.7)
                .padding(.horizontal, style.background ? 8 : 0)
                .padding(.vertical, style.background ? 3 : 0)
                .subtitleBox(style, opacity: 0.6)
        }
        .frame(height: 88)
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

// MARK: - Pair a Device (Airlock)

/// Opens a short-lived Airlock pairing code (`POST /api/v1/airlock/pair`) for a TV or phone that
/// can't reach the server yet. The same code also signs that device in to this account, so the
/// family types one code on the TV and nothing else.
struct AirlockPairDeviceView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var window: AirlockPairWindow?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var now = Date()

    private var serverAddress: String? {
        guard let origin = session.pairingOriginURL else { return nil }
        return origin.host() ?? origin.absoluteString
    }

    private var secondsLeft: Int {
        guard let window else { return 0 }
        return max(0, Int(window.expiresAt.timeIntervalSince(now).rounded(.up)))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 52, weight: .regular))
                    .foregroundStyle(LuneColor.ink)

                VStack(spacing: 8) {
                    Text("Pair a device")
                        .font(.title2.weight(.semibold))
                    Text(serverAddress.map { "On the TV or phone, open Lune, connect to \($0), then enter this code." }
                        ?? "On the TV or phone, open Lune, connect to this server, then enter this code.")
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                }

                Group {
                    if let window, secondsLeft > 0 {
                        VStack(spacing: 10) {
                            Text(AirlockPairingCode.formatted(window.code))
                                .font(LuneFont.pairingCode)
                                .tracking(LuneFont.Tracking.pairingCode)
                                .foregroundStyle(LuneColor.inkStrong)
                                .luneTabular()
                                .textSelection(.enabled)
                                .accessibilityLabel("Code \(window.code.map { String($0) }.joined(separator: " "))")
                            Text("Expires in \(LuneShellFormat.formatCountdown(seconds: secondsLeft)) · works once")
                                .font(.footnote)
                                .foregroundStyle(LuneColor.inkSecondary)
                                .luneTabular()
                        }
                    } else if isLoading {
                        ProgressView()
                            .frame(height: 60)
                    } else if window != nil {
                        Text("That code has expired.")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(LuneColor.warning)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                }

                if window == nil || secondsLeft == 0 {
                    Button {
                        Task { await openWindow() }
                    } label: {
                        Text(window == nil ? "Get code" : "Get a new code")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(LunePrimaryCTAStyle())
                    .disabled(isLoading)
                }

                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            await openWindow()
        }
        .task(id: window?.code) {
            while !Task.isCancelled, secondsLeft > 0 {
                try? await Task.sleep(for: .seconds(1))
                now = Date()
            }
        }
    }

    private func openWindow() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            window = try await session.client.openAirlockPairingWindow()
            now = Date()
        } catch let error as LuneAPIError where error.httpStatus == 403 {
            errorMessage = "This account already has the most devices the server allows. Remove one on the web, then try again."
        } catch {
            errorMessage = error.plainMessage
        }
        isLoading = false
    }
}

// MARK: - Approve an Apple TV

/// Signs an Apple TV in from the phone: the TV shows a pairing code (RFC 8628 device flow) and
/// `POST /api/v1/auth/device/approve` approves it for the signed-in profile. On servers that
/// support it (`SystemInfo.deviceApprovalLookup`) the device behind the code is shown first, with
/// Deny, so a code someone else sent you cannot quietly sign their device into your account.
struct ApproveDeviceView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    private enum Outcome { case approved, denied }

    @State private var code = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var pending: PendingDevice?
    @State private var outcome: Outcome?
    @FocusState private var isFocused: Bool

    private var normalizedCode: String {
        code.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    private var title: String {
        switch outcome {
        case .approved: "Apple TV signed in"
        case .denied: "Sign-in denied"
        case nil: pending == nil ? "Sign in an Apple TV" : "Confirm this device"
        }
    }

    private var subtitle: String {
        switch outcome {
        case .approved: "Your Apple TV is now signed in as \(session.currentUser?.displayName ?? "you")."
        case .denied: "That device was not given access."
        case nil:
            pending == nil
                ? "Open Lune on your Apple TV, choose Pair with QR code, and enter the code it shows."
                : "Only continue if this is your own device and you started this sign-in yourself."
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: outcome == .approved ? "checkmark.circle.fill" : (outcome == .denied ? "xmark.circle.fill" : "appletv"))
                    .font(.system(size: 52, weight: .regular))
                    .foregroundStyle(LuneColor.ink)
                    .contentTransition(.symbolEffect(.replace))

                VStack(spacing: 8) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                        // The half-height sheet must not cut the warning down to one line.
                        .fixedSize(horizontal: false, vertical: true)
                }

                if outcome != nil {
                    Button("Done") { dismiss() }
                        .buttonStyle(LunePrimaryCTAStyle())
                } else if let pending {
                    pendingDeviceCard(pending)

                    if let errorMessage {
                        errorText(errorMessage)
                    }

                    HStack(spacing: 12) {
                        Button {
                            Task { await decide(approve: false, userCode: pending.userCode) }
                        } label: {
                            Text("Deny").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(isSubmitting)

                        Button {
                            Task { await decide(approve: true, userCode: pending.userCode) }
                        } label: {
                            if isSubmitting {
                                ProgressView().frame(maxWidth: .infinity)
                            } else {
                                Text("Sign in").frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(LunePrimaryCTAStyle())
                        .disabled(isSubmitting)
                    }
                } else {
                    TextField("ABCD-EFGH", text: $code)
                        .font(LuneFont.pairingCode)
                        .multilineTextAlignment(.center)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit { Task { await submitCode() } }
                        .padding(.vertical, 14)
                        .background(LuneColor.tone.opacity(0.06), in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))

                    if let errorMessage {
                        errorText(errorMessage)
                    }

                    Button {
                        Task { await submitCode() }
                    } label: {
                        if isSubmitting {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text(session.systemInfo?.deviceApprovalLookup == true ? "Continue" : "Sign in")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(LunePrimaryCTAStyle())
                    .disabled(normalizedCode.count < 4 || isSubmitting)
                }

                Spacer()
            }
            .padding(24)
            .padding(.top, 20)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if outcome == nil {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func pendingDeviceCard(_ device: PendingDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Device", value: device.clientName.isEmpty ? "Unnamed device" : device.clientName)
            LabeledContent("Address", value: device.clientIP.isEmpty ? "Unknown" : device.clientIP)
            LabeledContent("Requested", value: device.requestedAt.formatted(date: .omitted, time: .shortened))
            LabeledContent("Code", value: device.userCode)
            if !device.sameNetwork {
                Label(
                    "This device isn't on your network. If someone sent you this code, deny it.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote.weight(.medium))
                .foregroundStyle(LuneColor.warning)
                .padding(.top, 4)
            }
        }
        .font(.subheadline)
        .padding(16)
        .background(LuneColor.tone.opacity(0.06), in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
    }

    private func errorText(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(LuneColor.danger)
            .multilineTextAlignment(.center)
    }

    /// Looks the code up first where the server supports it; older servers approve directly.
    private func submitCode() async {
        guard normalizedCode.count >= 4, !isSubmitting else { return }
        guard session.systemInfo?.deviceApprovalLookup == true else {
            // The server normalises the code (case, dashes), so send what was typed.
            await decide(approve: true, userCode: code)
            return
        }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            let device = try await session.client.lookupDevice(userCode: code)
            withAnimation { pending = device }
        } catch {
            errorMessage = error.plainMessage
        }
    }

    private func decide(approve: Bool, userCode: String) async {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            if approve {
                let response = try await session.client.approveDevice(userCode: userCode)
                if response.approved {
                    withAnimation { outcome = .approved }
                } else {
                    errorMessage = "That code wasn't accepted. Check it and try again."
                }
            } else {
                _ = try await session.client.denyDevice(userCode: userCode)
                withAnimation { outcome = .denied }
            }
        } catch {
            errorMessage = error.plainMessage
        }
    }
}
