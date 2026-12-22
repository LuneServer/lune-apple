import SwiftUI
import LuneKit
import LuneUI

// MARK: - Ambient Background

/// Calm Obsidian canvas with a soft lunar glow behind the lockup, like the tvOS onboarding.
struct OnboardingBackground: View {
    var body: some View {
        ZStack {
            LuneColor.canvas
            RadialGradient(
                colors: [LuneColor.tone.opacity(0.10), .clear],
                center: .init(x: 0.5, y: 0.18),
                startRadius: 0,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }
}

/// Centred, width-capped column for onboarding forms: the lockup on top, then the form. Phones lay
/// the form straight on the canvas at full width; iPads (regular width) set it on an opaque
/// `LuneSurfaceCard`, like the Apple TV screens (lune-brand v3: opaque surfaces on the canvas).
private struct OnboardingColumn<Lockup: View, Content: View>: View {
    private let lockup: Lockup
    private let content: Content

    @Environment(\.horizontalSizeClass) private var sizeClass

    init(@ViewBuilder lockup: () -> Lockup, @ViewBuilder content: () -> Content) {
        self.lockup = lockup()
        self.content = content()
    }

    private var isRegular: Bool { sizeClass == .regular }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                lockup

                if isRegular {
                    LuneSurfaceCard(padding: 32) {
                        VStack(spacing: 24) {
                            content
                        }
                    }
                } else {
                    content
                }
            }
            .frame(maxWidth: isRegular ? 520 : 460)
            .padding(.horizontal, 24)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - Field Styling

/// Sentence-case label above an onboarding field, like the Apple TV screens.
private struct OnboardingFieldHeader: View {
    let title: String
    let isFocused: Bool

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isFocused ? LuneColor.ink : LuneColor.inkMuted)
    }
}

private extension View {
    /// The rounded, lightly tinted input well used on every onboarding field.
    func onboardingField(isFocused: Bool) -> some View {
        padding(.horizontal, 16)
            .frame(minHeight: 50)
            .background(LuneColor.tone.opacity(0.08), in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                    .strokeBorder(LuneColor.tone.opacity(isFocused ? 0.4 : 0.16), lineWidth: 1)
            )
    }
}

/// Error line under a form, matching the Apple TV warning row.
private struct OnboardingErrorLabel: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(LuneColor.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Server Connect

/// Step 1 of onboarding: the server address, checked with `/healthz` + `/api/v1/system/info`.
/// Wording matches the Apple TV app's `ServerConnectView`.
struct ServerConnectView: View {
    @Environment(AuthSession.self) private var session

    @State private var serverAddress = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @FocusState private var isAddressFocused: Bool

    private var activeErrorMessage: String? {
        errorMessage ?? session.lastError
    }

    var body: some View {
        ZStack {
            OnboardingBackground()
            OnboardingColumn {
                LuneLockup(markSize: 56, showTagline: true, layout: .stacked)
                    .padding(.bottom, 8)
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect to Lune")
                        .font(LuneFont.onboardingTitle)
                        .tracking(LuneFont.Tracking.onboardingTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text("Enter your server's domain or local network address.")
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    OnboardingFieldHeader(title: "Server address", isFocused: isAddressFocused)

                    TextField("lune.example.com", text: $serverAddress)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($isAddressFocused)
                        .onSubmit(connect)
                        .onboardingField(isFocused: isAddressFocused)

                    Text("Uses HTTPS by default · Local: http://192.168.1.50:5863")
                        .font(.footnote)
                        .foregroundStyle(LuneColor.inkMuted)
                        .luneTabular()

                    if let message = activeErrorMessage {
                        OnboardingErrorLabel(message: message)
                            .padding(.top, 2)
                    }
                }

                Button(action: connect) {
                    HStack(spacing: 8) {
                        if isConnecting {
                            ProgressView().tint(LuneColor.onAccent)
                        }
                        Text(isConnecting ? "Connecting…" : "Connect")
                        if !isConnecting {
                            Image(systemName: "arrow.right")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(LunePrimaryCTAStyle())
                .disabled(isConnecting)
            }
        }
        .onAppear {
            if serverAddress.isEmpty, let existing = session.serverURL {
                serverAddress = existing.absoluteString
            }
            isAddressFocused = true
        }
        .onChange(of: serverAddress) { _, newValue in
            if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorMessage = nil
            }
        }
    }

    private func connect() {
        guard !isConnecting else { return }
        let trimmed = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Please enter your server address."
            isAddressFocused = true
            return
        }
        isConnecting = true
        errorMessage = nil
        Task {
            do {
                _ = try await session.connect(to: trimmed)
            } catch {
                errorMessage = error.plainMessage
            }
            isConnecting = false
        }
    }
}

// MARK: - Sign In (username / password + TOTP)

/// Username / password sign-in with the RFC 6238 two-factor (or recovery code) step. Wording
/// matches the Apple TV app's `PasswordLoginView`. A phone has a keyboard, so there is no device
/// pairing here; the iPhone *approves* an Apple TV's code instead (Settings ▸ Sign In an Apple TV).
struct SignInView: View {
    let systemInfo: SystemInfo?

    @Environment(AuthSession.self) private var session

    private enum Field: Hashable { case username, password, totp }

    @State private var username = ""
    @State private var password = ""
    @State private var totpCode = ""
    @State private var requiresTOTP = false
    @State private var isSigningIn = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    var body: some View {
        ZStack {
            OnboardingBackground()
            OnboardingColumn {
                VStack(spacing: 14) {
                    LuneLockup(markSize: 48, showTagline: false, layout: .stacked)
                    if let serverHost = session.serverURL?.host() {
                        LuneChip(serverHost, systemImage: "server.rack", foregroundColor: LuneColor.inkSecondary)
                    }
                }
                .padding(.bottom, 4)
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(requiresTOTP ? "Two-factor verification" : "Sign in to Lune")
                        .font(LuneFont.onboardingTitle)
                        .tracking(LuneFont.Tracking.onboardingTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(
                        requiresTOTP
                            ? "Enter the 6-digit code from your authenticator app or a one-time recovery code."
                            : "Sign in with your Lune account credentials."
                    )
                    .font(.subheadline)
                    .foregroundStyle(LuneColor.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let serverURL = session.serverURL, LuneClient.isCleartextToPublicHost(serverURL) {
                    Label(
                        "This connection isn't encrypted. Your password can be read by anyone between you and the server. Use an https:// address if your server has one.",
                        systemImage: "lock.open.fill"
                    )
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(LuneColor.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: 18) {
                    if requiresTOTP {
                        VStack(alignment: .leading, spacing: 10) {
                            OnboardingFieldHeader(
                                title: "Authenticator or recovery code",
                                isFocused: focusedField == .totp
                            )
                            TextField("123456", text: $totpCode)
                                .textContentType(.oneTimeCode)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.title3.monospacedDigit())
                                .focused($focusedField, equals: .totp)
                                .submitLabel(.go)
                                .onSubmit(signIn)
                                .onboardingField(isFocused: focusedField == .totp)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            OnboardingFieldHeader(title: "Username", isFocused: focusedField == .username)
                            TextField("Username", text: $username)
                                .textContentType(.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focusedField, equals: .username)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .password }
                                .onboardingField(isFocused: focusedField == .username)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            OnboardingFieldHeader(title: "Password", isFocused: focusedField == .password)
                            SecureField("Password", text: $password)
                                .textContentType(.password)
                                .focused($focusedField, equals: .password)
                                .submitLabel(.go)
                                .onSubmit(signIn)
                                .onboardingField(isFocused: focusedField == .password)
                        }
                    }

                    if let errorMessage {
                        OnboardingErrorLabel(message: errorMessage)
                    }
                }

                Button(action: signIn) {
                    HStack(spacing: 8) {
                        if isSigningIn {
                            ProgressView().tint(LuneColor.onAccent)
                        }
                        Text(isSigningIn ? "Signing In…" : (requiresTOTP ? "Verify & sign in" : "Sign in"))
                        if !isSigningIn {
                            Image(systemName: "arrow.right")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(LunePrimaryCTAStyle())
                .disabled(isSigningIn)

                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        if requiresTOTP {
                            Button {
                                requiresTOTP = false
                                totpCode = ""
                                errorMessage = nil
                            } label: {
                                Label("Back", systemImage: "chevron.left")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                        }
                        Button {
                            Task { await session.signOut(disconnectServer: true) }
                        } label: {
                            Label("Switch server", systemImage: "server.rack")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .font(.subheadline.weight(.medium))
            }
        }
        .onAppear { focusedField = requiresTOTP ? .totp : .username }
        .onChange(of: requiresTOTP) { _, isTOTP in
            focusedField = isTOTP ? .totp : .username
        }
        .onChange(of: username) { _, _ in errorMessage = nil }
        .onChange(of: password) { _, _ in errorMessage = nil }
        .onChange(of: totpCode) { _, _ in errorMessage = nil }
    }

    private func signIn() {
        guard !isSigningIn else { return }
        // Same checks and messages as the Apple TV sign-in.
        if requiresTOTP {
            guard !totpCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = "Please enter your verification or recovery code."
                focusedField = .totp
                return
            }
        } else {
            guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = "Please enter your username."
                focusedField = .username
                return
            }
            guard !password.isEmpty else {
                errorMessage = "Please enter your password."
                focusedField = .password
                return
            }
        }
        isSigningIn = true
        errorMessage = nil
        let code = totpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await session.login(
                    username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password,
                    totpCode: requiresTOTP ? code : nil,
                    clientName: LuneDevice.clientName
                )
            } catch let apiError as LuneAPIError {
                if apiError.isTOTPRequired && !requiresTOTP {
                    requiresTOTP = true
                } else {
                    errorMessage = apiError.plainMessage
                }
            } catch {
                errorMessage = error.plainMessage
            }
            isSigningIn = false
        }
    }
}

// MARK: - Setup / 2FA Enrollment Notices

/// Server states the app can't finish by itself: first-run admin setup, and an administrator
/// requiring 2FA before this account may sign in. Both are completed in lune-web.
struct ServerNoticeView: View {
    enum Kind {
        case needsSetup
        case totpEnrollment(UserDTO)
    }

    let kind: Kind
    let systemInfo: SystemInfo?

    @Environment(AuthSession.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var isChecking = false
    @State private var errorMessage: String?

    private var webURL: URL? {
        session.pairingOriginURL ?? session.serverURL
    }

    var body: some View {
        ZStack {
            OnboardingBackground()
            OnboardingColumn {
                LuneLockup(markSize: 48, showTagline: false, layout: .stacked)
            } content: {
                VStack(alignment: .leading, spacing: 14) {
                    switch kind {
                    case .needsSetup:
                        Text("Finish server setup in a browser")
                            .font(LuneFont.onboardingTitle)
                            .tracking(LuneFont.Tracking.onboardingTitle)
                            .foregroundStyle(LuneColor.ink)
                        Text("This Lune server hasn't created its administrator account yet. Open it in Safari to complete setup, then come back.")
                            .font(.subheadline)
                            .foregroundStyle(LuneColor.inkSecondary)
                    case let .totpEnrollment(user):
                        Text("Enable 2FA for \(user.displayName)")
                            .font(LuneFont.onboardingTitle)
                            .tracking(LuneFont.Tracking.onboardingTitle)
                            .foregroundStyle(LuneColor.ink)
                        Text("Your server administrator requires two-factor authentication. Open Lune in Safari to enroll your authenticator app, then come back.")
                            .font(.subheadline)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }

                    if let webURL {
                        Text(webURL.absoluteString)
                            .font(.footnote.monospaced())
                            .foregroundStyle(LuneColor.ink)
                            .textSelection(.enabled)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(LuneColor.danger)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 12) {
                    if let webURL {
                        Button {
                            openURL(webURL)
                        } label: {
                            Label("Open in Safari", systemImage: "safari")
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(LunePrimaryCTAStyle())
                    }

                    Button {
                        check()
                    } label: {
                        Text(isChecking ? "Checking…" : checkTitle)
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.glass)
                    .disabled(isChecking)

                    Button(secondaryTitle) {
                        Task {
                            if case .needsSetup = kind {
                                await session.signOut(disconnectServer: true)
                            } else {
                                await session.signOut()
                            }
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .tint(LuneColor.inkSecondary)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var checkTitle: String {
        if case .needsSetup = kind { return "Check again" }
        return "I've enrolled 2FA"
    }

    private var secondaryTitle: String {
        if case .needsSetup = kind { return "Switch server" }
        return "Sign out"
    }

    private func check() {
        isChecking = true
        errorMessage = nil
        Task {
            if case .needsSetup = kind {
                await session.bootstrap()
            } else {
                do {
                    try await session.refreshUser()
                } catch {
                    errorMessage = error.plainMessage
                }
            }
            isChecking = false
        }
    }
}

// MARK: - Airlock Pairing

/// The server's public address only answers paired devices (Lune Airlock). One code from a
/// device that's already signed in pairs this iPhone or iPad and signs it in. Wording matches the
/// Apple TV app's `AirlockPairingView`.
struct AirlockPairingView: View {
    let prompt: AirlockPairingPrompt

    @Environment(AuthSession.self) private var session

    @State private var code = ""
    @State private var isPairing = false
    @State private var errorMessage: String?
    @FocusState private var isCodeFocused: Bool

    private var title: String {
        switch prompt.reason {
        case .required: "Enter pairing code"
        case .deviceRemoved: "Pair this device again"
        case .approvalDenied: "Pairing wasn't approved"
        }
    }

    private var notice: String? {
        switch prompt.reason {
        case .required: nil
        case .deviceRemoved: "The server no longer recognises this device. It may have been removed, or not used for a long time."
        case .approvalDenied: "The server owner turned down this device. Ask them, then get a new code."
        }
    }

    var body: some View {
        ZStack {
            OnboardingBackground()
            OnboardingColumn {
                LuneLockup(markSize: 48, showTagline: false, layout: .stacked)
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    LuneChip(prompt.serverURL.host() ?? "Airlock", systemImage: "lock.shield", foregroundColor: LuneColor.inkSecondary)
                    Text(title)
                        .font(LuneFont.onboardingTitle)
                        .tracking(LuneFont.Tracking.onboardingTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text("On a phone or computer that's already signed in, open Lune → Pair a device to get a code.")
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                    if let notice {
                        Label(notice, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(LuneColor.warning)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    OnboardingFieldHeader(title: "Pairing code", isFocused: isCodeFocused)

                    TextField("ABCD-EFGH", text: $code)
                        .font(.title3.monospaced().weight(.semibold))
                        .textContentType(.oneTimeCode)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($isCodeFocused)
                        .onSubmit(pair)
                        .onboardingField(isFocused: isCodeFocused)

                    Text("Case, spaces and dashes don't matter. Each code works once and lasts 10 minutes.")
                        .font(.footnote)
                        .foregroundStyle(LuneColor.inkMuted)

                    if let errorMessage {
                        OnboardingErrorLabel(message: errorMessage)
                            .padding(.top, 2)
                    }
                }

                VStack(spacing: 12) {
                    Button(action: pair) {
                        HStack(spacing: 8) {
                            if isPairing {
                                ProgressView().tint(LuneColor.onAccent)
                            }
                            Text(isPairing ? "Pairing…" : "Pair this device")
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(LunePrimaryCTAStyle())
                    .disabled(isPairing || !AirlockPairingCode.isComplete(code))

                    Button("Change server") {
                        session.cancelAirlockPairing()
                    }
                    .font(.subheadline.weight(.medium))
                    .tint(LuneColor.inkSecondary)
                    .disabled(isPairing)
                }
            }
        }
        .onAppear { isCodeFocused = true }
        .onChange(of: code) { _, newValue in
            // Upper-case, A–Z / 0–9 only, at most 8, with the dash put in after the first four.
            let normalized = AirlockPairingCode.normalize(newValue).prefix(AirlockPairingCode.length)
            let half = AirlockPairingCode.length / 2
            let cleaned = normalized.count > half
                ? "\(normalized.prefix(half))-\(normalized.dropFirst(half))"
                : String(normalized)
            if cleaned != newValue {
                code = cleaned
            }
            if !cleaned.isEmpty { errorMessage = nil }
        }
    }

    private func pair() {
        guard !isPairing, AirlockPairingCode.isComplete(code) else { return }
        isPairing = true
        errorMessage = nil
        Task {
            do {
                try await session.pairWithAirlock(code: code, deviceName: AirlockDeviceName.current)
            } catch {
                errorMessage = error.plainMessage
                // A device-limit refusal leaves the code unused: keep it so it can be retried
                // after a slot is freed. Any other failure means the code is spent or wrong.
                if error as? AirlockPairError != .deviceLimitReached {
                    code = ""
                }
                isCodeFocused = true
            }
            isPairing = false
        }
    }
}

/// Shown after pairing when the server needs its admin to approve new devices. Polls gently while
/// on screen and carries on to sign-in by itself.
struct AirlockPendingApprovalView: View {
    let serverURL: URL

    @Environment(AuthSession.self) private var session

    var body: some View {
        ZStack {
            OnboardingBackground()
            OnboardingColumn {
                LuneLockup(markSize: 48, showTagline: false, layout: .stacked)
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Waiting for the server owner to approve this device")
                        .font(LuneFont.onboardingTitle)
                        .tracking(LuneFont.Tracking.onboardingTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text("They've been told about it. Once they approve, Lune carries on by itself — there's nothing else to type.")
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                    // The one Lunar Blue on this screen: the live wait for approval.
                    LuneStatusDot("Waiting for approval…", tone: .live)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("Use a different server") {
                    session.cancelAirlockPairing()
                }
                .font(.subheadline.weight(.medium))
                .tint(LuneColor.inkSecondary)
            }
        }
        .task {
            await session.waitForAirlockApproval()
        }
    }
}

// MARK: - Server Unreachable

/// Shown instead of the sign-in screen when someone is signed in but their server doesn't answer.
/// It keeps trying by itself and carries on as soon as the server is back.
struct ServerUnreachableView: View {
    let serverURL: URL

    @Environment(AuthSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var isTrying = false

    var body: some View {
        ZStack {
            OnboardingBackground()
            OnboardingColumn {
                LuneLockup(markSize: 48, showTagline: false, layout: .stacked)
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Can’t reach your server")
                        .font(LuneFont.onboardingTitle)
                        .tracking(LuneFont.Tracking.onboardingTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text("You’re still signed in to \(serverURL.host() ?? serverURL.absoluteString). Check that the server is on and this device is online. Lune keeps trying and carries on by itself.")
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                LunePrimaryButton(isTrying ? "Trying…" : "Try again", systemImage: "arrow.clockwise") {
                    tryAgain()
                }

                Button("Use a different server") {
                    session.leaveUnreachableServer()
                }
                .font(.subheadline.weight(.medium))
                .tint(LuneColor.inkSecondary)
            }
        }
        .task { await session.waitForServer() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { tryAgain() }
        }
    }

    private func tryAgain() {
        guard !isTrying else { return }
        isTrying = true
        Task {
            await session.retryConnection()
            isTrying = false
        }
    }
}
