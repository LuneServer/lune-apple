import SwiftUI
import LuneKit
import LuneUI

/// Household profile switcher with avatar cards, customizable preset icons, Kids & PIN badges,
/// and a tvOS-native numeric PIN keypad overlay.
struct ProfileSwitcherView: View {
    var isEmbeddedInTab: Bool = false
    var onSwitched: (() -> Void)? = nil

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var profiles: [ProfileSummaryDTO] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var isSwitching = false
    @State private var pinTargetProfile: ProfileSummaryDTO?
    /// What the open prompt asks for: the profile's own PIN, or the household owner's PIN or
    /// password when a managed profile switches to one with fewer restrictions.
    @State private var authMode: ProfileSwitchRequirement = .pin
    @State private var pinError: String?
    @State private var showIconPicker = false
    @State private var showCreateProfile = false

    /// Household owners (not managed or Kids profiles) can add up to 10 managed profiles.
    private var canAddProfile: Bool {
        guard let user = session.currentUser, !user.isManaged, !user.isKids, !isLoading else { return false }
        return profiles.filter(\.isManaged).count < Self.maxManagedProfiles
    }

    /// Mirrors `auth.MaxManagedProfilesPerHousehold` on the server.
    private static let maxManagedProfiles = 10

    private var currentAvatarIcon: String? {
        session.currentUser?.avatarIcon
    }

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            if let target = pinTargetProfile, authMode == .ownerPassword {
                OwnerPasswordEntryOverlay(
                    profile: target,
                    isSubmitting: isSwitching,
                    errorMessage: pinError,
                    onSubmit: { password in
                        Task {
                            await performSwitch(to: target, password: password)
                        }
                    },
                    onCancel: cancelPrompt
                )
                .id("password-\(target.id)")
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if let target = pinTargetProfile {
                ProfilePINEntryOverlay(
                    profile: target,
                    asksOwner: authMode == .ownerPIN,
                    isSubmitting: isSwitching,
                    errorMessage: pinError,
                    onSubmit: { enteredPIN in
                        Task {
                            await performSwitch(to: target, pin: enteredPIN)
                        }
                    },
                    onCancel: cancelPrompt
                )
                .id("pin-\(target.id)-\(authMode.rawValue)")
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                profileSelectionContent
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: pinTargetProfile?.id)
        .onExitCommand(perform: exitCommandHandler)
        .sheet(isPresented: $showIconPicker) {
            ProfileIconPickerSheet { newIcon in
                updateCurrentProfileIconLocally(newIcon)
            }
        }
        .fullScreenCover(isPresented: $showCreateProfile) {
            CreateProfileView { created in
                profiles.append(created)
                Task { await loadProfiles() }
            }
        }
        .task(id: router.libraryRefreshEpoch) {
            await loadProfiles()
        }
    }

    private var exitCommandHandler: (() -> Void)? {
        if pinTargetProfile != nil {
            return cancelPrompt
        }
        if isEmbeddedInTab {
            return nil
        }
        return {
            close()
        }
    }

    private var profileSelectionContent: some View {
        VStack(spacing: 44) {
            VStack(spacing: 16) {
                LuneHorizonMark(size: 56, includeClearspace: false)

                Text("Who's Watching?")
                    .font(LuneFont.heroTitle)
                    .tracking(LuneFont.Tracking.heroTitle)
                    .foregroundStyle(LuneColor.ink)

                Text(
                    profiles.count == 1 && !isLoading
                        ? (canAddProfile
                            ? "Add a profile for everyone who watches."
                            : "This is the only profile in your household.")
                        : "Select a profile in your household."
                )
                .font(LuneFont.body)
                .foregroundStyle(LuneColor.inkSecondary)
            }

            if isLoading && profiles.isEmpty {
                ProgressView()
                    .tint(LuneColor.inkSecondary)
                    .frame(height: 260)
            } else if let errorMessage, profiles.isEmpty {
                VStack(spacing: 20) {
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 720)

                    LuneSecondaryGlassButton("Try Again", systemImage: "arrow.clockwise") {
                        Task { await loadProfiles() }
                    }
                }
                .frame(height: 260)
            } else if profiles.isEmpty {
                VStack(spacing: 16) {
                    Text("No other household profiles are available.")
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                    Text("Ask the account owner to add household profiles.")
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 720)
                }
                .frame(height: 260)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 48) {
                        ForEach(profiles) { profile in
                            let isCurrent = profile.current || profile.id == session.currentUser?.id
                            let resolvedIcon = isCurrent ? (session.currentUser?.avatarIcon ?? profile.avatarIcon) : profile.avatarIcon
                            ProfileCardButton(
                                profile: profile,
                                avatarIcon: resolvedIcon,
                                isCurrent: isCurrent,
                                isDisabled: isSwitching
                            ) {
                                handleProfileSelection(profile, isCurrent: isCurrent)
                            }
                        }

                        if canAddProfile {
                            AddProfileCardButton(isDisabled: isSwitching) {
                                showCreateProfile = true
                            }
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 28)
                }
                .scrollClipDisabled()
                .frame(maxHeight: 340)

                if profiles.count == 1, !isLoading, errorMessage == nil, !canAddProfile {
                    Text("Ask the account owner to add household profiles.")
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 760)
                }
            }

            if let errorMessage, !profiles.isEmpty {
                Text(errorMessage)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(LuneColor.danger)
            }

            if isSwitching {
                HStack(spacing: 14) {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                    Text("Switching profile…")
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else {
                GlassEffectContainer(spacing: 20) {
                    HStack(spacing: 20) {
                        LuneSecondaryGlassButton(
                            "Customize Avatar",
                            systemImage: ProfileIcon.navSymbol(for: currentAvatarIcon),
                            minHeight: 56
                        ) {
                            showIconPicker = true
                        }

                        if !isEmbeddedInTab {
                            LuneSecondaryGlassButton("Cancel", systemImage: "xmark", minHeight: 56) {
                                close()
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 60)
    }

    private func cancelPrompt() {
        pinTargetProfile = nil
        pinError = nil
    }

    private func openPrompt(for profile: ProfileSummaryDTO, mode: ProfileSwitchRequirement) {
        authMode = mode
        pinError = nil
        pinTargetProfile = profile
    }

    private func close() {
        if isEmbeddedInTab {
            onSwitched?()
        } else {
            router.showProfileSwitcher = false
            dismiss()
        }
    }

    private func updateCurrentProfileIconLocally(_ newIcon: String) {
        guard let currentID = session.currentUser?.id else { return }
        let normalized: String? = newIcon.isEmpty ? nil : newIcon
        profiles = profiles.map { profile in
            guard profile.id == currentID else { return profile }
            return ProfileSummaryDTO(
                id: profile.id,
                displayName: profile.displayName,
                avatarURL: profile.avatarURL,
                avatarIcon: normalized,
                isKids: profile.isKids,
                hasPin: profile.hasPin,
                isManaged: profile.isManaged,
                maxContentRating: profile.maxContentRating,
                current: profile.current,
                switchRequires: profile.switchRequires
            )
        }
    }

    private func loadProfiles() async {
        isLoading = true
        errorMessage = nil
        do {
            profiles = try await session.client.listProfiles()
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    private func handleProfileSelection(_ profile: ProfileSummaryDTO, isCurrent: Bool) {
        errorMessage = nil
        pinError = nil
        if isCurrent {
            close()
            return
        }
        if let requirement = profile.effectiveSwitchRequirement {
            openPrompt(for: profile, mode: requirement)
        } else {
            Task {
                await performSwitch(to: profile)
            }
        }
    }

    private func performSwitch(
        to profile: ProfileSummaryDTO,
        pin: String? = nil,
        password: String? = nil
    ) async {
        guard !isSwitching else { return }
        isSwitching = true
        errorMessage = nil
        pinError = nil
        defer { isSwitching = false }

        do {
            _ = try await session.switchProfile(profileID: profile.id, pin: pin, password: password)
            router.activePlayback = nil
            router.showProfileSwitcher = false
            router.showSettings = false
            router.notifyLibraryMutation()
            if isEmbeddedInTab {
                onSwitched?()
            } else {
                dismiss()
            }
        } catch let apiError as LuneAPIError {
            if let requirement = apiError.profileAuthChallenge?.switchRequirement
                ?? (apiError.isPINRequired ? .pin : nil) {
                // The profile list was stale or the server wants a different credential: open
                // the prompt it asked for. A repeat of the open prompt means the entry was wrong.
                if pinTargetProfile == nil || authMode != requirement {
                    openPrompt(for: profile, mode: requirement)
                } else {
                    pinError = apiError.localizedDescription
                }
            } else if pinTargetProfile != nil {
                pinError = apiError.localizedDescription
            } else {
                errorMessage = apiError.localizedDescription
            }
        } catch {
            if pinTargetProfile != nil {
                pinError = error.localizedDescription
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Profile Card Button

private struct ProfileCardButton: View {
    let profile: ProfileSummaryDTO
    let avatarIcon: String?
    let isCurrent: Bool
    let isDisabled: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                ZStack(alignment: .bottomTrailing) {
                    ProfileAvatarCircle(
                        avatarURL: profile.avatarURL,
                        avatarIcon: avatarIcon,
                        size: 168
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isFocused
                                    ? Color.white
                                    : (isCurrent ? LuneColor.tone.opacity(0.45) : LuneColor.tone.opacity(0.18)),
                                lineWidth: isFocused ? 5 : 2
                            )
                    )
                    .shadow(
                        color: .black.opacity(isFocused ? 0.55 : 0.3),
                        radius: isFocused ? 24 : 12,
                        y: isFocused ? 12 : 6
                    )

                    if profile.effectiveSwitchRequirement != nil {
                        Image(systemName: profile.effectiveSwitchRequirement == .pin ? "lock.fill" : "person.badge.key.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LuneColor.ink)
                            .frame(width: 42, height: 42)
                            .background(
                                Circle()
                                    .fill(LuneColor.elevated)
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(LuneColor.tone.opacity(0.24), lineWidth: 1.5)
                            )
                            .offset(x: 4, y: 4)
                    }
                }
                .scaleEffect(isFocused ? 1.08 : 1.0)
                .animation(.easeOut(duration: 0.16), value: isFocused)

                VStack(spacing: 8) {
                    Text(profile.displayName)
                        .font(.system(size: 26, weight: isFocused ? .semibold : .medium))
                        .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        if isCurrent {
                            LuneGlassPill("Current")
                        }
                        if profile.isKids {
                            LuneGlassPill("Kids")
                        }
                        if let rating = profile.maxContentRating, !rating.isEmpty {
                            LuneGlassPill(rating)
                        }
                    }
                    .frame(minHeight: 30)
                }
            }
            .frame(width: 210)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        .disabled(isDisabled)
    }
}

// MARK: - Add Profile Card

private struct AddProfileCardButton: View {
    let isDisabled: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                Circle()
                    .fill(isFocused ? LuneColor.elevated : LuneColor.surface.opacity(0.6))
                    .frame(width: 168, height: 168)
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: 56, weight: .medium))
                            .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.inkSecondary)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isFocused ? Color.white : LuneColor.tone.opacity(0.28),
                                style: StrokeStyle(lineWidth: isFocused ? 5 : 2, dash: isFocused ? [] : [8, 8])
                            )
                    )
                    .shadow(
                        color: .black.opacity(isFocused ? 0.45 : 0),
                        radius: isFocused ? 24 : 0,
                        y: isFocused ? 12 : 0
                    )
                    .scaleEffect(isFocused ? 1.08 : 1.0)
                    .animation(.easeOut(duration: 0.16), value: isFocused)

                VStack(spacing: 8) {
                    Text("Add Profile")
                        .font(.system(size: 26, weight: isFocused ? .semibold : .medium))
                        .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                        .lineLimit(1)
                    Color.clear.frame(height: 30)
                }
            }
            .frame(width: 210)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        .disabled(isDisabled)
    }
}

// MARK: - Profile Avatar Circle

struct ProfileAvatarCircle: View {
    let avatarURL: String?
    let avatarIcon: String?
    let size: CGFloat

    var body: some View {
        Group {
            if let avatarURL, !avatarURL.isEmpty {
                LuneArtworkImage(
                    path: avatarURL,
                    contentMode: .fill,
                    alignment: .center,
                    fallbackMarkSize: size * 0.28
                )
            } else {
                Image(ProfileIcon.assetName(for: avatarIcon))
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

// MARK: - tvOS Numeric PIN Entry Overlay

private struct ProfilePINEntryOverlay: View {
    let profile: ProfileSummaryDTO
    /// The household owner's PIN approves this switch, not the profile's own.
    var asksOwner: Bool = false
    let isSubmitting: Bool
    let errorMessage: String?
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var pin: String = ""
    @FocusState private var focusedDigit: String?

    private let minPinLength = 4
    private let maxPinLength = 8

    private let rows: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["clear", "0", "delete"]
    ]

    var body: some View {
        LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 48) {
            HStack(alignment: .center, spacing: 64) {
                VStack(spacing: 20) {
                    ProfileAvatarCircle(
                        avatarURL: profile.avatarURL,
                        avatarIcon: profile.avatarIcon,
                        size: 120
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(LuneColor.tone.opacity(0.24), lineWidth: 2)
                    )

                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(LuneColor.inkSecondary)
                            Text(profile.displayName)
                                .font(.system(size: 34, weight: .semibold))
                                .foregroundStyle(LuneColor.ink)
                        }

                        Text(asksOwner
                             ? "Ask the account owner to enter their PIN."
                             : "Enter your profile PIN to continue.")
                            .font(LuneFont.body)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .multilineTextAlignment(.center)
                    }

                    // PIN dot indicator
                    HStack(spacing: 16) {
                        let slotCount = max(minPinLength, min(maxPinLength, pin.count))
                        ForEach(0..<slotCount, id: \.self) { index in
                            let filled = index < pin.count
                            Circle()
                                .fill(filled ? LuneColor.ink : Color.clear)
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            filled ? LuneColor.ink : LuneColor.tone.opacity(0.35),
                                            lineWidth: 2
                                        )
                                )
                        }
                    }
                    .padding(.vertical, 12)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(LuneColor.danger)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    } else {
                        Color.clear.frame(height: 26)
                    }

                    GlassEffectContainer(spacing: 18) {
                        HStack(spacing: 18) {
                            LunePrimaryButton(
                                isSubmitting ? "Unlocking…" : "Unlock",
                                systemImage: "lock.open.fill"
                            ) {
                                submit()
                            }
                            .disabled(pin.count < minPinLength || isSubmitting)

                            LuneSecondaryGlassButton("Back", systemImage: "chevron.left", minHeight: 60) {
                                onCancel()
                            }
                            .disabled(isSubmitting)
                        }
                    }
                    .padding(.top, 8)
                }
                .frame(width: 420)

                // Numeric keypad
                VStack(spacing: 16) {
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: 16) {
                            ForEach(row, id: \.self) { key in
                                PINKeypadButton(
                                    key: key,
                                    isDisabled: isSubmitting
                                ) {
                                    handleKey(key)
                                }
                                .focused($focusedDigit, equals: key)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            focusedDigit = "1"
        }
        .onChange(of: errorMessage) { _, newValue in
            if newValue != nil {
                pin = ""
            }
        }
    }

    private func handleKey(_ key: String) {
        switch key {
        case "clear":
            pin = ""
        case "delete":
            if !pin.isEmpty {
                pin.removeLast()
            }
        default:
            if pin.count < maxPinLength {
                pin.append(key)
            }
        }
    }

    private func submit() {
        guard pin.count >= minPinLength, !isSubmitting else { return }
        onSubmit(pin)
    }
}

// MARK: - Owner Password Approval Overlay

/// Shown when a managed profile switches to one with fewer restrictions and the household owner
/// has no PIN: the owner approves the switch with their account password.
private struct OwnerPasswordEntryOverlay: View {
    let profile: ProfileSummaryDTO
    let isSubmitting: Bool
    let errorMessage: String?
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var password = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 48) {
            HStack(alignment: .center, spacing: 64) {
                VStack(spacing: 20) {
                    ProfileAvatarCircle(
                        avatarURL: profile.avatarURL,
                        avatarIcon: profile.avatarIcon,
                        size: 120
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(LuneColor.tone.opacity(0.24), lineWidth: 2)
                    )

                    HStack(spacing: 8) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LuneColor.inkSecondary)
                        Text(profile.displayName)
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(LuneColor.ink)
                    }
                }
                .frame(width: 300)

                VStack(alignment: .leading, spacing: 24) {
                    Text("Ask the account owner to enter their password.")
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SecureField("Owner's password", text: $password)
                        .font(.system(size: 26, weight: .regular))
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($isFieldFocused)
                        .onSubmit(submit)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(LuneColor.danger)
                    } else {
                        Color.clear.frame(height: 26)
                    }

                    GlassEffectContainer(spacing: 18) {
                        HStack(spacing: 18) {
                            LunePrimaryButton(
                                isSubmitting ? "Unlocking…" : "Unlock",
                                systemImage: "lock.open.fill"
                            ) {
                                submit()
                            }
                            .disabled(password.isEmpty || isSubmitting)

                            LuneSecondaryGlassButton("Back", systemImage: "chevron.left", minHeight: 60) {
                                onCancel()
                            }
                            .disabled(isSubmitting)
                        }
                    }
                }
                .frame(width: 560)
            }
        }
        .onAppear {
            isFieldFocused = true
        }
        .onChange(of: errorMessage) { _, newValue in
            if newValue != nil {
                password = ""
            }
        }
    }

    private func submit() {
        guard !password.isEmpty, !isSubmitting else { return }
        onSubmit(password)
    }
}

private struct PINKeypadButton: View {
    let key: String
    let isDisabled: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            Group {
                switch key {
                case "clear":
                    Text("Clear")
                        .font(.system(size: 20, weight: .semibold))
                case "delete":
                    Image(systemName: "delete.left")
                        .font(.system(size: 24, weight: .semibold))
                default:
                    Text(key)
                        .font(.system(size: 32, weight: .semibold))
                        .luneTabular()
                }
            }
            .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.ink)
            .frame(width: 96, height: 76)
            .background(
                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                    .fill(isFocused ? Color.white : LuneColor.tone.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.clear : LuneColor.tone.opacity(0.18),
                        lineWidth: 1
                    )
            )
            .scaleEffect(isFocused ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isFocused)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        .disabled(isDisabled)
    }
}

// MARK: - Profile Icon Picker Sheet

/// Liquid Glass sheet for choosing one of the 10 curated Lune celestial profile avatars.
struct ProfileIconPickerSheet: View {
    var onUpdated: ((String) -> Void)? = nil
    /// When set, the picker only chooses an avatar (for a profile being created) and saves nothing.
    var selection: Binding<ProfileIcon>? = nil

    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var isSaving = false
    @State private var errorMessage: String?

    private let columns = Array(repeating: GridItem(.fixed(240), spacing: 32), count: 5)

    private var currentIcon: ProfileIcon {
        selection?.wrappedValue ?? ProfileIcon.resolve(session.currentUser?.avatarIcon)
    }

    private var hasUploadedAvatar: Bool {
        if selection != nil { return false }
        if let url = session.currentUser?.avatarURL, !url.isEmpty {
            return true
        }
        return false
    }

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 36) {
                VStack(spacing: 12) {
                    Text(selection == nil ? "Choose Profile Avatar" : "Choose an Avatar")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(LuneColor.ink)

                    Text(
                        hasUploadedAvatar
                            ? "Your uploaded photo is shown while you have one; this avatar is used without it."
                            : (selection == nil
                                ? "Pick a Lune celestial avatar for your profile."
                                : "Pick a Lune celestial avatar for the new profile.")
                    )
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .multilineTextAlignment(.center)
                }

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 32) {
                        ForEach(ProfileIcon.allCases) { icon in
                            ProfileIconTileButton(
                                icon: icon,
                                isSelected: currentIcon == icon,
                                isDisabled: isSaving
                            ) {
                                selectIcon(icon)
                            }
                        }
                    }
                    .padding(.vertical, 24)
                    .padding(.horizontal, 40)
                }
                .scrollClipDisabled()

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                }

                if isSaving {
                    HStack(spacing: 14) {
                        ProgressView()
                            .tint(LuneColor.inkSecondary)
                        Text("Saving avatar…")
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                    .frame(height: 56)
                } else {
                    LuneSecondaryGlassButton("Cancel", systemImage: "xmark", minHeight: 56) {
                        dismiss()
                    }
                }
            }
            .padding(.vertical, 56)
            .padding(.horizontal, 60)
        }
    }

    private func selectIcon(_ icon: ProfileIcon) {
        guard !isSaving else { return }
        if let selection {
            selection.wrappedValue = icon
            dismiss()
            return
        }
        if icon == currentIcon {
            dismiss()
            return
        }
        isSaving = true
        errorMessage = nil

        Task {
            do {
                _ = try await session.updateAvatarIcon(icon.rawValue)
                onUpdated?(icon.rawValue)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}

private struct ProfileIconTileButton: View {
    let icon: ProfileIcon
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 16) {
                ZStack(alignment: .topTrailing) {
                    Image(icon.assetName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 132, height: 132)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isFocused
                                        ? LuneColor.onAccent.opacity(0.25)
                                        : (isSelected ? LuneColor.tone.opacity(0.65) : LuneColor.tone.opacity(0.22)),
                                    lineWidth: isSelected ? 3 : 1.5
                                )
                        )

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.inkStrong)
                            .background(
                                Circle()
                                    .fill(isFocused ? Color.white : LuneColor.canvas)
                                    .frame(width: 24, height: 24)
                            )
                            .offset(x: 4, y: -4)
                    }
                }

                Text(icon.label)
                    .font(.system(size: 21, weight: isFocused || isSelected ? .semibold : .medium))
                    .foregroundStyle(isFocused ? LuneColor.onAccent : (isSelected ? LuneColor.inkStrong : LuneColor.ink))
                    .lineLimit(1)
            }
            .frame(width: 240, height: 224)
            .background(
                RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous)
                    .fill(isFocused ? Color.white : Color.clear)
            )
            .glassEffect(
                isFocused ? .clear : .regular,
                in: RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous)
                    .strokeBorder(
                        isFocused
                            ? Color.clear
                            : (isSelected ? LuneColor.tone.opacity(0.45) : LuneColor.tone.opacity(0.16)),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .scaleEffect(isFocused ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isFocused)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        .disabled(isDisabled)
    }
}
