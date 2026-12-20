import SwiftUI
import LuneKit
import LuneUI

/// Fallback username/password sign-in with dynamic RFC 6238 TOTP 2FA / recovery code step.
struct PasswordLoginView: View {
    private enum FocusField: Hashable {
        case username
        case password
        case totpCode
        case submitButton
    }

    let systemInfo: SystemInfo?
    let onBackToPairing: () -> Void

    @Environment(AuthSession.self) private var session

    @State private var username: String = ""
    @State private var password: String = ""
    @State private var totpCode: String = ""
    @State private var requiresTOTP = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: FocusField?

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 38) {
                HStack(spacing: 16) {
                    LuneLockup(markSize: 56, showTagline: false, layout: .horizontal)
                    if let serverHost = session.serverURL?.host {
                        LuneChip(serverHost, systemImage: "server.rack", foregroundColor: LuneColor.inkSecondary)
                    }
                }
                .zIndex(1)

                LuneSurfaceCard(padding: 48) {
                    VStack(alignment: .leading, spacing: 26) {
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
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(LuneColor.inkSecondary)
                        }

                        if let serverURL = session.serverURL, LuneClient.isCleartextToPublicHost(serverURL) {
                            Label(
                                "This connection isn't encrypted. Your password can be read by anyone between you and the server. Use an https:// address if your server has one.",
                                systemImage: "lock.open.fill"
                            )
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(LuneColor.warning)
                        }

                        if !requiresTOTP {
                            VStack(alignment: .leading, spacing: LuneSpacing.fieldGroupGap) {
                                VStack(alignment: .leading, spacing: LuneSpacing.fieldHeaderToControl) {
                                    fieldHeader(
                                        "Username",
                                        isFocused: focusedField == .username,
                                        isEmpty: username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    )

                                    TextField("Username", text: $username)
                                        .font(.system(size: 26, weight: .regular))
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .textContentType(.username)
                                        .submitLabel(.next)
                                        .focused($focusedField, equals: .username)
                                        .shadow(
                                            color: focusedField == .username ? LuneColor.tone.opacity(0.24) : .clear,
                                            radius: 18,
                                            y: 4
                                        )
                                        .animation(.easeOut(duration: 0.16), value: focusedField == .username)
                                        .onSubmit {
                                            focusedField = .password
                                        }
                                }

                                VStack(alignment: .leading, spacing: LuneSpacing.fieldHeaderToControl) {
                                    fieldHeader(
                                        "Password",
                                        isFocused: focusedField == .password,
                                        isEmpty: password.isEmpty
                                    )

                                    SecureField("Password", text: $password)
                                        .font(.system(size: 26, weight: .regular))
                                        .textContentType(.password)
                                        .submitLabel(.go)
                                        .focused($focusedField, equals: .password)
                                        .shadow(
                                            color: focusedField == .password ? LuneColor.tone.opacity(0.24) : .clear,
                                            radius: 18,
                                            y: 4
                                        )
                                        .animation(.easeOut(duration: 0.16), value: focusedField == .password)
                                        .onSubmit {
                                            submit()
                                        }
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: LuneSpacing.fieldHeaderToControl) {
                                fieldHeader(
                                    "Authenticator or recovery code",
                                    isFocused: focusedField == .totpCode,
                                    isEmpty: totpCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                )

                                TextField("123456", text: $totpCode)
                                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .textContentType(.oneTimeCode)
                                    .submitLabel(.go)
                                    .focused($focusedField, equals: .totpCode)
                                    .shadow(
                                        color: focusedField == .totpCode ? LuneColor.tone.opacity(0.24) : .clear,
                                        radius: 18,
                                        y: 4
                                    )
                                    .animation(.easeOut(duration: 0.16), value: focusedField == .totpCode)
                                    .onSubmit {
                                        submit()
                                    }
                            }
                        }

                        if let errorMessage {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LuneColor.danger)
                                Text(errorMessage)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(LuneColor.danger)
                            }
                        }

                        GlassEffectContainer(spacing: 18) {
                            HStack(spacing: 18) {
                                LunePrimaryButton(
                                    isSubmitting
                                        ? "Signing In…"
                                        : (requiresTOTP ? "Verify & sign in" : "Sign in"),
                                    systemImage: isSubmitting ? nil : "arrow.right"
                                ) {
                                    submit()
                                }
                                .focused($focusedField, equals: .submitButton)
                                .disabled(isSubmitting)

                                if requiresTOTP {
                                    LuneSecondaryGlassButton("Back", systemImage: "chevron.left", minHeight: 60) {
                                        requiresTOTP = false
                                        totpCode = ""
                                        errorMessage = nil
                                        focusedField = .username
                                    }
                                } else {
                                    LuneSecondaryGlassButton("Pair with QR code", systemImage: "qrcode", minHeight: 60) {
                                        onBackToPairing()
                                    }
                                }

                                LuneSecondaryGlassButton("Switch server", systemImage: "server.rack", minHeight: 60) {
                                    Task {
                                        await session.signOut(disconnectServer: true)
                                    }
                                }
                            }
                            // Down from the fields lands on Sign in, the row's first button. Left to itself
                            // the focus engine picks the button nearest the wide field's centre, the second.
                            .focusSection()
                            .defaultFocus($focusedField, .submitButton, priority: .userInitiated)
                        }
                        .padding(.top, 8)
                    }
                    .frame(width: 780, alignment: .leading)
                }
            }
            .padding(60)
        }
        .defaultFocus($focusedField, .username)
        .onChange(of: requiresTOTP) { _, isTOTP in
            focusedField = isTOTP ? .totpCode : .username
        }
        .onChange(of: username) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
        .onChange(of: password) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
        .onChange(of: totpCode) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
    }

    private func fieldHeader(
        _ title: String,
        isFocused: Bool,
        isEmpty: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isFocused ? LuneColor.ink : LuneColor.inkMuted)

            Spacer()

            if isFocused {
                Label(
                    isEmpty ? "Press Select to enter" : "Press Select to edit",
                    systemImage: "keyboard"
                )
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(LuneColor.inkSecondary)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.16), value: isFocused)
    }

    private func submit() {
        guard !isSubmitting else { return }

        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = totpCode.trimmingCharacters(in: .whitespacesAndNewlines)

        if requiresTOTP {
            guard !trimmedCode.isEmpty else {
                errorMessage = "Please enter your verification or recovery code."
                focusedField = .totpCode
                return
            }
        } else {
            if trimmedUser.isEmpty {
                errorMessage = "Please enter your username."
                focusedField = .username
                return
            }
            if password.isEmpty {
                errorMessage = "Please enter your password."
                focusedField = .password
                return
            }
        }

        isSubmitting = true
        errorMessage = nil

        Task {
            do {
                try await session.login(
                    username: trimmedUser,
                    password: password,
                    totpCode: requiresTOTP ? trimmedCode : nil,
                    clientName: "Lune Apple TV"
                )
            } catch let apiError as LuneAPIError {
                if apiError.isTOTPRequired {
                    requiresTOTP = true
                    errorMessage = nil
                } else {
                    errorMessage = apiError.localizedDescription
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isSubmitting = false
        }
    }
}
