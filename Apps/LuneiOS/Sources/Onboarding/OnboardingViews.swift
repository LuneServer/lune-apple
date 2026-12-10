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

/// Centered, width-capped column for onboarding forms (phones use the full width, iPads a card).
private struct OnboardingColumn<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                content()
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 24)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - Field Styling

/// Uppercase caption above an onboarding field, like the Apple TV screens.
private struct OnboardingFieldHeader: View {
    let title: String
    let isFocused: Bool
    var accentColor: Color? = nil

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .tracking(1.0)
            .foregroundStyle(isFocused ? (accentColor ?? LuneColor.ink) : LuneColor.inkMuted)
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

                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect to Lune")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(LuneColor.ink)
                    Text("Enter your server's domain or local network address.")
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    OnboardingFieldHeader(title: "SERVER ADDRESS", isFocused: isAddressFocused)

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
                errorMessage = error.localizedDescription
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
                        LuneGlassPill(serverHost, systemImage: "server.rack", foregroundColor: LuneColor.inkSecondary)
                    }
                }
                .padding(.bottom, 4)

                VStack(alignment: .leading, spacing: 8) {
                    Text(requiresTOTP ? "Two-Factor Verification" : "Sign In to Lune")
                        .font(.title2.weight(.semibold))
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
                                title: "AUTHENTICATOR OR RECOVERY CODE",
                                isFocused: focusedField == .totp,
                                accentColor: LuneColor.telemetry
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
                            OnboardingFieldHeader(title: "USERNAME", isFocused: focusedField == .username)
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
                            OnboardingFieldHeader(title: "PASSWORD", isFocused: focusedField == .password)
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
                        Text(isSigningIn ? "Signing In…" : (requiresTOTP ? "Verify & Sign In" : "Sign In"))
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
                            Label("Switch Server", systemImage: "server.rack")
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
                    errorMessage = apiError.localizedDescription
                }
            } catch {
                errorMessage = error.localizedDescription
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

                VStack(alignment: .leading, spacing: 14) {
                    switch kind {
                    case .needsSetup:
                        LuneTelemetryPill("INITIAL SETUP REQUIRED", systemImage: "sparkles")
                        Text("Finish Server Setup in a Browser")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(LuneColor.ink)
                        Text("This Lune server hasn't created its administrator account yet. Open it in Safari to complete setup, then come back.")
                            .font(.subheadline)
                            .foregroundStyle(LuneColor.inkSecondary)
                    case let .totpEnrollment(user):
                        LuneTelemetryPill("TWO-FACTOR AUTH REQUIRED", systemImage: "lock.shield")
                        Text("Enable 2FA for \(user.displayName)")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(LuneColor.ink)
                        Text("Your server administrator requires two-factor authentication. Open Lune in Safari to enroll your authenticator app, then come back.")
                            .font(.subheadline)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }

                    if let webURL {
                        Text(webURL.absoluteString)
                            .font(.footnote.monospaced())
                            .foregroundStyle(LuneColor.telemetry)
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
        if case .needsSetup = kind { return "Check Again" }
        return "I've Enrolled 2FA"
    }

    private var secondaryTitle: String {
        if case .needsSetup = kind { return "Switch Server" }
        return "Sign Out"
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
                    errorMessage = error.localizedDescription
                }
            }
            isChecking = false
        }
    }
}
