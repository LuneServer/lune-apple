import SwiftUI
import LuneKit
import LuneUI

/// Step 2 of tvOS onboarding: RFC 8628 Device Pairing with high-contrast QR code,
/// large tabular pairing code (`ABCD-1234`), live polling indicator, and password fallback.
struct DevicePairingView: View {
    let pairing: DeviceStartResponse?
    let systemInfo: SystemInfo?
    let onUsePassword: () -> Void

    @Environment(AuthSession.self) private var session

    @State private var isStarting = false
    @State private var startError: String?
    @State private var expiresAt: Date?
    @State private var remainingSeconds: Int = 0
    @State private var pulseOpacity: Double = 1.0

    private var verificationBaseURLString: String {
        session.pairingWebURL?.absoluteString
            ?? session.serverURL.map { "\($0.absoluteString)/pair" }
            ?? ""
    }

    private var displayHostURL: String {
        verificationBaseURLString
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }

    private var qrPayload: String {
        guard let pairing else { return verificationBaseURLString }
        guard !verificationBaseURLString.isEmpty else { return pairing.userCode }
        var components = URLComponents(string: verificationBaseURLString)
        components?.queryItems = [URLQueryItem(name: "code", value: pairing.userCode)]
        return components?.url?.absoluteString ?? verificationBaseURLString
    }

    private var isExpired: Bool {
        if let expiresAt {
            return Date() >= expiresAt
        }
        return false
    }

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 38) {
                HStack(spacing: 16) {
                    LuneLockup(markSize: 56, showTagline: false, layout: .horizontal)
                    if let serverHost = session.serverURL?.host {
                        LuneGlassPill(serverHost, systemImage: "server.rack", foregroundColor: LuneColor.inkSecondary)
                    }
                }
                .zIndex(1)

                LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 52) {
                    HStack(alignment: .center, spacing: 64) {
                        // Left column: High-contrast QR code
                        VStack(spacing: 18) {
                            ZStack {
                                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                                    .fill(Color.white)
                                    .frame(width: 300, height: 300)

                                if let qrImage = QRCodeGenerator.makeImage(from: qrPayload, size: 520) {
                                    Image(uiImage: qrImage)
                                        .interpolation(.none)
                                        .resizable()
                                        .frame(width: 260, height: 260)
                                } else {
                                    ProgressView()
                                        .tint(LuneColor.onAccent)
                                }
                            }

                            Text("Scan with iPhone or iPad")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(LuneColor.inkSecondary)
                        }

                        // Right column: Verification URL, huge tabular code, live status & actions
                        VStack(alignment: .leading, spacing: 22) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Pair this Apple TV")
                                    .font(LuneFont.onboardingTitle)
                                    .tracking(LuneFont.Tracking.onboardingTitle)
                                    .foregroundStyle(LuneColor.ink)

                                Text("Visit this address and enter the code:")
                                    .font(.system(size: 25, weight: .regular))
                                    .foregroundStyle(LuneColor.inkSecondary)

                                if !displayHostURL.isEmpty {
                                    Text(displayHostURL)
                                        .font(.system(size: 28, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(LuneColor.ink)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                            }

                            // Huge pairing code
                            Group {
                                if let pairing {
                                    Text(pairing.userCode)
                                        .font(LuneFont.pairingCode)
                                        .tracking(LuneFont.Tracking.pairingCode)
                                        .foregroundStyle(isExpired ? LuneColor.inkMuted : LuneColor.inkStrong)
                                        .luneTabular()
                                        .minimumScaleFactor(0.7)
                                        .lineLimit(1)
                                } else if isStarting {
                                    HStack(spacing: 16) {
                                        ProgressView()
                                            .tint(LuneColor.ink)
                                        Text("Generating code…")
                                            .font(.system(size: 32, weight: .medium))
                                            .foregroundStyle(LuneColor.inkSecondary)
                                    }
                                    .frame(height: 92)
                                } else {
                                    Text("---- ----")
                                        .font(LuneFont.pairingCode)
                                        .tracking(LuneFont.Tracking.pairingCode)
                                        .foregroundStyle(LuneColor.inkMuted)
                                        .luneTabular()
                                }
                            }
                            .padding(.vertical, 6)

                            // Live polling status & countdown
                            statusRow

                            if let message = startError ?? session.lastError {
                                Text(message)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(LuneColor.danger)
                                    .lineLimit(2)
                            }

                            GlassEffectContainer(spacing: 18) {
                                HStack(spacing: 18) {
                                    if pairing == nil || isExpired {
                                        LunePrimaryButton(
                                            isStarting ? "Generating…" : "Generate New Code",
                                            systemImage: "arrow.clockwise"
                                        ) {
                                            Task { await startPairing() }
                                        }
                                        .disabled(isStarting)
                                    }

                                    LuneSecondaryGlassButton(
                                        "Sign in with Password",
                                        systemImage: "key.fill",
                                        minHeight: 60
                                    ) {
                                        onUsePassword()
                                    }

                                    LuneSecondaryGlassButton(
                                        "Switch Server",
                                        systemImage: "server.rack",
                                        minHeight: 60
                                    ) {
                                        Task {
                                            await session.signOut(disconnectServer: true)
                                        }
                                    }
                                }
                            }
                            .padding(.top, 8)
                        }
                        .frame(maxWidth: 740, alignment: .leading)
                    }
                }
                .frame(maxWidth: 1220)
            }
            .padding(60)
        }
        .task(id: pairing?.deviceCode) {
            if let pairing {
                let deadline = Date().addingTimeInterval(TimeInterval(pairing.expiresIn))
                expiresAt = deadline
                remainingSeconds = max(0, pairing.expiresIn)
                await runCountdown(until: deadline)
            } else if !isStarting && startError == nil && session.lastError == nil {
                await startPairing()
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                pulseOpacity = 0.35
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        if pairing != nil && !isExpired {
            HStack(spacing: 14) {
                Circle()
                    .fill(LuneColor.telemetry)
                    .frame(width: 12, height: 12)
                    .opacity(pulseOpacity)

                Text("Waiting for approval…")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(LuneColor.telemetry)

                if remainingSeconds > 0 {
                    Text("·")
                        .foregroundStyle(LuneColor.inkMuted)
                    Text("Expires in \(LuneShellFormat.formatCountdown(seconds: remainingSeconds))")
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                }
            }
        } else if isExpired {
            HStack(spacing: 12) {
                Image(systemName: "clock.badge.exclamationmark")
                    .foregroundStyle(LuneColor.warning)
                Text("Code expired. Generate a new code to pair.")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(LuneColor.warning)
            }
        }
    }

    private func startPairing() async {
        guard !isStarting else { return }
        isStarting = true
        startError = nil
        do {
            _ = try await session.startDevicePairing(clientName: "Lune Apple TV")
        } catch {
            startError = error.localizedDescription
        }
        isStarting = false
    }

    private func runCountdown(until deadline: Date) async {
        while !Task.isCancelled {
            let left = Int(ceil(deadline.timeIntervalSinceNow))
            remainingSeconds = max(0, left)
            if left <= 0 { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
