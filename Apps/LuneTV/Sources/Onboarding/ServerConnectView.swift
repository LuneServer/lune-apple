import SwiftUI
import LuneKit
import LuneUI

/// Shared pure Obsidian canvas with subtle top-centered radial lunar glow for onboarding screens.
struct OnboardingAmbientBackground: View {
    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            RadialGradient(
                colors: [
                    LuneColor.tone.opacity(0.045),
                    LuneColor.tone.opacity(0.015),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.10),
                startRadius: 20,
                endRadius: 640
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

/// Step 1 of tvOS onboarding: Server URL entry with `/healthz` + `/api/v1/system/info` validation.
struct ServerConnectView: View {
    private enum FocusField: Hashable {
        case serverAddress
        case connectButton
    }

    @Environment(AuthSession.self) private var session

    @State private var serverAddress: String = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: FocusField?

    private var isAddressFocused: Bool {
        focusedField == .serverAddress
    }

    private var activeErrorMessage: String? {
        errorMessage ?? session.lastError
    }

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 44) {
                LuneLockup(markSize: 76, showTagline: true, layout: .stacked)
                    .zIndex(1)

                LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 48) {
                    VStack(alignment: .leading, spacing: 26) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Connect to Lune")
                                .font(LuneFont.onboardingTitle)
                                .tracking(LuneFont.Tracking.onboardingTitle)
                                .foregroundStyle(LuneColor.ink)

                            Text("Enter your server's domain or local network address.")
                                .font(.system(size: 23, weight: .regular))
                                .foregroundStyle(LuneColor.inkSecondary)
                                .lineSpacing(4)
                        }

                        VStack(alignment: .leading, spacing: LuneSpacing.fieldHeaderToControl) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("SERVER ADDRESS")
                                    .font(.system(size: 16, weight: .semibold))
                                    .tracking(1.2)
                                    .foregroundStyle(isAddressFocused ? LuneColor.ink : LuneColor.inkMuted)

                                Spacer()

                                if isAddressFocused {
                                    Label(
                                        serverAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                            ? "Press Select to enter"
                                            : "Press Select to edit",
                                        systemImage: "keyboard"
                                    )
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(LuneColor.inkSecondary)
                                    .transition(.opacity)
                                }
                            }
                            .animation(.easeOut(duration: 0.16), value: isAddressFocused)

                            TextField("lune.example.com", text: $serverAddress)
                                .font(.system(size: 26, weight: .regular))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.go)
                                .focused($focusedField, equals: .serverAddress)
                                .shadow(
                                    color: isAddressFocused ? LuneColor.tone.opacity(0.24) : .clear,
                                    radius: 18,
                                    y: 4
                                )
                                .animation(.easeOut(duration: 0.16), value: isAddressFocused)
                                .onSubmit {
                                    connect()
                                }

                            Text("Uses HTTPS by default · Local: http://192.168.1.50:5863")
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(LuneColor.inkMuted)
                                .luneTabular()
                                .padding(.top, 2)
                        }

                        if let message = activeErrorMessage {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LuneColor.danger)
                                Text(message)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(LuneColor.danger)
                            }
                            .padding(.top, 2)
                        }

                        HStack(spacing: 20) {
                            LunePrimaryButton(
                                isConnecting ? "Connecting…" : "Connect",
                                systemImage: isConnecting ? nil : "arrow.right"
                            ) {
                                connect()
                            }
                            .focused($focusedField, equals: .connectButton)
                            .disabled(isConnecting)

                            if isConnecting {
                                ProgressView()
                                    .tint(LuneColor.inkSecondary)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .frame(width: 760, alignment: .leading)
                }
            }
            .padding(60)
        }
        .defaultFocus($focusedField, .serverAddress)
        .onAppear {
            if serverAddress.isEmpty, let existing = session.serverURL {
                serverAddress = existing.absoluteString
            }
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
            focusedField = .serverAddress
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
