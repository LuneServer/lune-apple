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
                        LuneChip(serverHost, systemImage: "server.rack", foregroundColor: LuneColor.inkSecondary)
                    }
                }
                .zIndex(1)

                LuneSurfaceCard(padding: 52) {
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

                            if let message = errorMessage {
                                Text(message)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(LuneColor.danger)
                                    .lineLimit(2)
                            }

                            GlassEffectContainer(spacing: 18) {
                                // One row when it fits; otherwise a left-aligned stack, so no label
                                // is ever cut off or wrapped.
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 18) { actionButtons }
                                    VStack(alignment: .leading, spacing: 18) { actionButtons }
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
            } else if !isStarting && startError == nil {
                await startPairing()
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if pairing == nil || isExpired {
            LunePrimaryButton(
                isStarting ? "Generating…" : "New code",
                systemImage: "arrow.clockwise"
            ) {
                Task { await startPairing() }
            }
            .disabled(isStarting)
            .fixedSize()
        }

        LuneSecondaryGlassButton(
            "Sign in with password",
            systemImage: "key.fill",
            minHeight: 60
        ) {
            onUsePassword()
        }
        .lineLimit(1)
        .fixedSize()

        LuneSecondaryGlassButton(
            "Switch server",
            systemImage: "server.rack",
            minHeight: 60
        ) {
            Task {
                await session.signOut(disconnectServer: true)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// A friendly line for a failed code request, or the session's own message (for example an
    /// expired sign-in) while no request has failed yet.
    private var errorMessage: String? {
        if let startError { return startError }
        guard let raw = session.lastError, !raw.isEmpty else { return nil }
        return Self.friendlyMessage(forRaw: raw)
    }

    private static let genericFailure = "Couldn't get a sign-in code. Try again, or sign in with your password."

    static func friendlyMessage(for error: Error) -> String {
        switch error as? LuneAPIError {
        case .networkError?:
            return "Couldn't reach the server. Check your network, then try again."
        case .rateLimited?:
            return "Too many tries. Wait a moment, then get a new code."
        case .airlockPendingApproval?:
            return "This Apple TV is waiting for the server owner to approve it."
        case .airlockDeviceRevoked?:
            return "This Apple TV was removed from the server. Pair it again to continue."
        case .deviceExpired?:
            return "That code expired. Get a new one to sign in."
        case .deviceDenied?:
            return "Sign-in was denied. Get a new code to try again."
        default:
            return genericFailure
        }
    }

    /// Session-level messages arrive as plain strings (server `detail` text), often lowercase.
    private static func friendlyMessage(forRaw raw: String) -> String {
        let lowered = raw.lowercased()
        if lowered.contains("authentication required") || lowered.contains("not signed in") {
            return "Your sign-in expired. Scan the code or sign in with your password."
        }
        guard let first = raw.first else { return genericFailure }
        return first.uppercased() + raw.dropFirst()
    }

    @ViewBuilder
    private var statusRow: some View {
        if pairing != nil && !isExpired {
            HStack(spacing: 14) {
                // The one Lunar Blue on this screen: the live wait for the server's approval.
                LuneStatusDot("Waiting for approval…", tone: .live)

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
            startError = Self.friendlyMessage(for: error)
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
