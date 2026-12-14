import SwiftUI
import LuneKit
import LuneUI

/// Airlock step of tvOS onboarding: the server's public address only answers paired devices, so
/// the family types one code from their phone. The same code pairs the Apple TV and signs it in.
struct AirlockPairingView: View {
    private enum FocusField: Hashable {
        case code
        case pair
    }

    let prompt: AirlockPairingPrompt

    @Environment(AuthSession.self) private var session

    @State private var code = ""
    @State private var isPairing = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: FocusField?

    private var host: String {
        prompt.serverURL.host() ?? prompt.serverURL.absoluteString
    }

    private var isComplete: Bool {
        AirlockPairingCode.isComplete(code)
    }

    private var title: String {
        switch prompt.reason {
        case .required: return "Enter pairing code"
        case .deviceRemoved: return "Pair this Apple TV again"
        case .approvalDenied: return "Pairing wasn't approved"
        }
    }

    private var notice: String? {
        switch prompt.reason {
        case .required:
            return nil
        case .deviceRemoved:
            return "The server no longer recognises this Apple TV. It may have been removed, or not used for a long time."
        case .approvalDenied:
            return "The server owner turned down this Apple TV. Ask them, then get a new code."
        }
    }

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 38) {
                HStack(spacing: 16) {
                    LuneLockup(markSize: 56, showTagline: false, layout: .horizontal)
                    LuneGlassPill(host, systemImage: "lock.shield", foregroundColor: LuneColor.inkSecondary)
                }
                .zIndex(1)

                LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 52) {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("PAIR THIS APPLE TV")
                                .font(.system(size: 16, weight: .semibold))
                                .tracking(1.4)
                                .foregroundStyle(LuneColor.telemetry)

                            Text(title)
                                .font(.system(size: 40, weight: .semibold))
                                .foregroundStyle(LuneColor.ink)

                            Text("On your phone, open Lune → Pair a device to get a code.")
                                .font(.system(size: 25, weight: .regular))
                                .foregroundStyle(LuneColor.inkSecondary)
                                .lineSpacing(4)
                        }

                        if let notice {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LuneColor.warning)
                                Text(notice)
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(LuneColor.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Text(code.isEmpty ? "····-····" : AirlockPairingCode.formatted(code))
                            .font(LuneFont.pairingCode)
                            .tracking(LuneFont.Tracking.pairingCode)
                            .foregroundStyle(code.isEmpty ? LuneColor.inkMuted : LuneColor.inkStrong)
                            .luneTabular()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.vertical, 4)
                            .accessibilityLabel(code.isEmpty ? "No code entered" : "Code \(AirlockPairingCode.formatted(code))")

                        TextField("Pairing code", text: $code)
                            .font(.system(size: 26, weight: .regular))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .submitLabel(.go)
                            .focused($focusedField, equals: .code)
                            .onSubmit {
                                if isComplete {
                                    pair()
                                } else {
                                    focusedField = .pair
                                }
                            }

                        Text("Letters and numbers only — case, spaces and dashes don't matter. Each code works once and lasts 10 minutes.")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(LuneColor.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)

                        if let errorMessage {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LuneColor.danger)
                                Text(errorMessage)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(LuneColor.danger)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        GlassEffectContainer(spacing: 18) {
                            HStack(spacing: 18) {
                                LunePrimaryButton(
                                    isPairing ? "Pairing…" : "Pair Apple TV",
                                    systemImage: isPairing ? nil : "checkmark"
                                ) {
                                    pair()
                                }
                                .focused($focusedField, equals: .pair)
                                .disabled(isPairing || !isComplete)

                                LuneSecondaryGlassButton(
                                    "Change Server",
                                    systemImage: "server.rack",
                                    minHeight: 60
                                ) {
                                    session.cancelAirlockPairing()
                                }
                                .disabled(isPairing)

                                if isPairing {
                                    ProgressView()
                                        .tint(LuneColor.inkSecondary)
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                    .frame(width: 860, alignment: .leading)
                }
            }
            .padding(60)
        }
        .defaultFocus($focusedField, .code)
        .onChange(of: code) { _, newValue in
            // Keep the field tidy as the user types: upper-case, A–Z / 0–9 only, at most 8.
            let cleaned = String(AirlockPairingCode.normalize(newValue).prefix(AirlockPairingCode.length))
            if cleaned != newValue {
                code = cleaned
            }
            if !cleaned.isEmpty {
                errorMessage = nil
            }
        }
    }

    private func pair() {
        guard !isPairing, isComplete else { return }
        isPairing = true
        errorMessage = nil
        Task {
            do {
                try await session.pairWithAirlock(code: code, deviceName: AirlockDeviceName.current)
            } catch {
                errorMessage = error.localizedDescription
                // A device-limit refusal leaves the code unused: keep it so it can be retried
                // after a slot is freed. Any other failure means the code is spent or wrong.
                if error as? AirlockPairError != .deviceLimitReached {
                    code = ""
                }
                focusedField = .code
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
    @State private var pulseOpacity: Double = 1.0

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 38) {
                HStack(spacing: 16) {
                    LuneLockup(markSize: 56, showTagline: false, layout: .horizontal)
                    LuneGlassPill(serverURL.host() ?? serverURL.absoluteString, systemImage: "lock.shield", foregroundColor: LuneColor.inkSecondary)
                }
                .zIndex(1)

                LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 52) {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("ALMOST THERE")
                                .font(.system(size: 16, weight: .semibold))
                                .tracking(1.4)
                                .foregroundStyle(LuneColor.telemetry)

                            Text("Waiting for the server owner to approve this Apple TV")
                                .font(.system(size: 40, weight: .semibold))
                                .foregroundStyle(LuneColor.ink)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("They've been told about it. Once they approve, this screen carries on by itself — there's nothing else to type.")
                                .font(.system(size: 25, weight: .regular))
                                .foregroundStyle(LuneColor.inkSecondary)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 14) {
                            Circle()
                                .fill(LuneColor.telemetry)
                                .frame(width: 12, height: 12)
                                .opacity(pulseOpacity)
                            Text("Waiting for approval…")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(LuneColor.telemetry)
                        }

                        LuneSecondaryGlassButton(
                            "Use a Different Server",
                            systemImage: "server.rack",
                            minHeight: 60
                        ) {
                            session.cancelAirlockPairing()
                        }
                        .padding(.top, 8)
                    }
                    .frame(width: 860, alignment: .leading)
                }
            }
            .padding(60)
        }
        .task {
            await session.waitForAirlockApproval()
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                pulseOpacity = 0.35
            }
        }
    }
}
