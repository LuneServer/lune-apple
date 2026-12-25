import SwiftUI
import LuneKit
import LuneUI

/// "Who's watching?" sheet. Profiles that need a credential (their own PIN, or the household
/// owner's PIN / password when a managed profile moves to a less restricted one) prompt for it,
/// following `effectiveSwitchRequirement` and the server's `profileAuthChallenge`, as on tvOS.
struct ProfileSwitcherView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var profiles: [ProfileSummaryDTO] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var isSwitching = false
    @State private var prompt: Prompt?
    @State private var promptError: String?
    @State private var showIconPicker = false
    @State private var showCreateProfile = false

    /// Whose credential is asked for, and which. One value, so that the sheet can't open with the
    /// kind asked for the last time.
    private struct Prompt: Identifiable {
        let profile: ProfileSummaryDTO
        let mode: ProfileSwitchRequirement
        var id: String { "\(profile.id)|\(mode)" }
    }

    private var canAddProfile: Bool {
        !isLoading && ProfileRules.canAddProfile(currentUser: session.currentUser, profiles: profiles)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        LuneHorizonMark(size: 40, includeClearspace: false)
                        Text("Who's watching?")
                            .font(.title.weight(.semibold))
                        Text(ProfileRules.switcherSubtitle(
                            profileCount: profiles.count,
                            isLoading: isLoading,
                            canAddProfile: canAddProfile
                        ))
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    if isLoading && profiles.isEmpty {
                        ProgressView().padding(.top, 40)
                    } else if let errorMessage, profiles.isEmpty {
                        VStack(spacing: 14) {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(LuneColor.danger)
                                .multilineTextAlignment(.center)
                            Button {
                                Task { await loadProfiles() }
                            } label: {
                                Label("Try again", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.glass)
                        }
                    } else if profiles.isEmpty {
                        VStack(spacing: 6) {
                            Text("No other household profiles are available.")
                                .font(.headline)
                            Text("Ask the account owner to add household profiles.")
                                .font(.subheadline)
                                .foregroundStyle(LuneColor.inkSecondary)
                        }
                        .multilineTextAlignment(.center)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 20)], spacing: 24) {
                            ForEach(profiles) { profile in
                                profileButton(profile)
                            }
                            if canAddProfile {
                                addProfileButton
                            }
                        }

                        if profiles.count == 1, !isLoading, errorMessage == nil, !canAddProfile {
                            Text("Ask the account owner to add household profiles.")
                                .font(.footnote)
                                .foregroundStyle(LuneColor.inkSecondary)
                                .multilineTextAlignment(.center)
                        }
                    }

                    if let errorMessage, !profiles.isEmpty {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(LuneColor.danger)
                            .multilineTextAlignment(.center)
                    }

                    if isSwitching && prompt == nil {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Switching profile…")
                                .font(.subheadline)
                                .foregroundStyle(LuneColor.inkSecondary)
                        }
                    } else {
                        Button {
                            showIconPicker = true
                        } label: {
                            Label("Customize avatar", systemImage: ProfileIcon.navSymbol(for: session.currentUser?.avatarIcon))
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(24)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }
                }
            }
            .sheet(isPresented: $showIconPicker) {
                ProfileIconPickerSheet()
            }
            .sheet(isPresented: $showCreateProfile) {
                CreateProfileView { created in
                    profiles.append(created)
                    Task { await loadProfiles() }
                }
            }
            .sheet(item: $prompt) { prompt in
                ProfileCredentialPrompt(
                    profile: prompt.profile,
                    mode: prompt.mode,
                    isSubmitting: isSwitching,
                    errorMessage: promptError,
                    onSubmit: { secret in
                        Task {
                            if prompt.mode == .ownerPassword {
                                await performSwitch(to: prompt.profile, password: secret)
                            } else {
                                await performSwitch(to: prompt.profile, pin: secret)
                            }
                        }
                    },
                    onCancel: {
                        self.prompt = nil
                        promptError = nil
                    }
                )
            }
        }
        .task(id: router.libraryRefreshEpoch) { await loadProfiles() }
    }

    private var addProfileButton: some View {
        Button {
            showCreateProfile = true
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(LuneColor.ink)
                    .frame(width: 88, height: 88)
                    .glassEffect(.regular, in: Circle())
                Text("Add profile")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(LuneColor.ink)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSwitching)
    }

    private func profileButton(_ profile: ProfileSummaryDTO) -> some View {
        let isCurrent = profile.current || profile.id == session.currentUser?.id
        let icon = isCurrent ? (session.currentUser?.avatarIcon ?? profile.avatarIcon) : profile.avatarIcon
        return Button {
            select(profile, isCurrent: isCurrent)
        } label: {
            VStack(spacing: 8) {
                ProfileAvatarView(avatarURL: profile.avatarURL, avatarIcon: icon, size: 88)
                    .overlay(
                        Circle().strokeBorder(isCurrent ? LuneColor.ink : .clear, lineWidth: 2.5)
                            .padding(-4)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if profile.effectiveSwitchRequirement != nil && !isCurrent {
                            Image(systemName: "lock.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LuneColor.ink)
                                .padding(6)
                                .glassEffect(.regular, in: Circle())
                        }
                    }
                HStack(spacing: 4) {
                    Text(profile.displayName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if profile.isKids {
                        Text("Kids")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                }
                .foregroundStyle(LuneColor.ink)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSwitching)
        .accessibilityLabel(isCurrent ? "\(profile.displayName), current profile" : profile.displayName)
    }

    private func close() {
        router.showProfileSwitcher = false
        dismiss()
    }

    private func loadProfiles() async {
        isLoading = true
        errorMessage = nil
        do {
            profiles = try await session.client.listProfiles()
        } catch {
            errorMessage = error.plainMessage
        }
        isLoading = false
    }

    private func select(_ profile: ProfileSummaryDTO, isCurrent: Bool) {
        errorMessage = nil
        promptError = nil
        if isCurrent {
            close()
            return
        }
        if let requirement = profile.effectiveSwitchRequirement {
            openPrompt(for: profile, mode: requirement)
        } else {
            Task { await performSwitch(to: profile) }
        }
    }

    private func openPrompt(for profile: ProfileSummaryDTO, mode: ProfileSwitchRequirement) {
        promptError = nil
        prompt = Prompt(profile: profile, mode: mode)
    }

    private func performSwitch(to profile: ProfileSummaryDTO, pin: String? = nil, password: String? = nil) async {
        guard !isSwitching else { return }
        isSwitching = true
        errorMessage = nil
        promptError = nil
        defer { isSwitching = false }

        do {
            _ = try await session.switchProfile(profileID: profile.id, pin: pin, password: password, clientName: LuneDevice.clientName)
            router.activePlayback = nil
            router.notifyLibraryMutation()
            prompt = nil
            close()
        } catch let apiError as LuneAPIError {
            if let requirement = apiError.profileAuthChallenge?.switchRequirement ?? (apiError.isPINRequired ? .pin : nil) {
                // The list was stale or the server wants a different credential: ask for it.
                // A repeat of the open prompt means the entry was wrong.
                if prompt?.mode != requirement {
                    openPrompt(for: profile, mode: requirement)
                } else {
                    promptError = apiError.plainMessage
                }
            } else if prompt != nil {
                promptError = apiError.plainMessage
            } else {
                errorMessage = apiError.plainMessage
            }
        } catch {
            if prompt != nil {
                promptError = error.plainMessage
            } else {
                errorMessage = error.plainMessage
            }
        }
    }
}

/// PIN or owner-password entry for a profile switch.
private struct ProfileCredentialPrompt: View {
    let profile: ProfileSummaryDTO
    let mode: ProfileSwitchRequirement
    let isSubmitting: Bool
    let errorMessage: String?
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var secret = ""
    @FocusState private var isFocused: Bool

    private var title: String {
        switch mode {
        case .pin: return "Enter \(profile.displayName)'s PIN"
        case .ownerPIN: return "Enter the owner's PIN"
        case .ownerPassword: return "Enter the owner's password"
        }
    }

    private var message: String {
        switch mode {
        case .pin: return "This profile is protected with a PIN."
        case .ownerPIN, .ownerPassword:
            return "\(profile.displayName) has fewer restrictions than this profile, so the household owner needs to approve the switch."
        }
    }

    private var isPIN: Bool { mode != .ownerPassword }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                ProfileAvatarView(avatarURL: profile.avatarURL, avatarIcon: profile.avatarIcon, size: 72)

                VStack(spacing: 6) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SecureField(isPIN ? "PIN" : "Password", text: $secret)
                    .textContentType(isPIN ? .oneTimeCode : .password)
                    .keyboardType(isPIN ? .numberPad : .default)
                    .font(isPIN ? .title2.monospacedDigit() : .body)
                    .multilineTextAlignment(.center)
                    .focused($isFocused)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .onChange(of: secret) { _, newValue in
                        if isPIN {
                            let digits = String(newValue.filter(\.isNumber).prefix(8))
                            if digits != newValue { secret = digits }
                        }
                    }
                    .padding(.vertical, 12)
                    .background(LuneColor.tone.opacity(0.06), in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                }

                Button(action: submit) {
                    if isSubmitting {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Switch profile").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(LunePrimaryCTAStyle())
                .disabled(secret.isEmpty || isSubmitting)

                Spacer()
            }
            .padding(24)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            .onAppear { isFocused = true }
            .onChange(of: errorMessage) { _, newValue in
                if newValue != nil { secret = "" }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isSubmitting)
    }

    private func submit() {
        guard !secret.isEmpty, !isSubmitting else { return }
        onSubmit(secret)
    }
}

/// Avatar picker: the Lune celestial icons, saved to the account.
struct ProfileIconPickerSheet: View {
    /// When set, the pick is written here (a profile being created) instead of saved to the account.
    var selection: Binding<ProfileIcon>? = nil

    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var isSaving = false
    @State private var errorMessage: String?

    private var currentIcon: ProfileIcon {
        selection?.wrappedValue ?? ProfileIcon.resolve(session.currentUser?.avatarIcon)
    }

    private var hasUploadedAvatar: Bool {
        selection == nil && session.currentUser?.avatarURL?.isEmpty == false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if hasUploadedAvatar {
                        Text("Your uploaded photo is shown while you have one; this avatar is used without it.")
                            .font(.footnote)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 16)], spacing: 20) {
                        ForEach(ProfileIcon.allCases) { icon in
                            Button {
                                select(icon)
                            } label: {
                                VStack(spacing: 6) {
                                    ProfileAvatarView(avatarURL: nil, avatarIcon: icon.rawValue, size: 76)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(currentIcon == icon ? LuneColor.ink : .clear, lineWidth: 2.5)
                                                .padding(-4)
                                        )
                                    Text(icon.label)
                                        .font(.caption)
                                        .foregroundStyle(LuneColor.inkSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(isSaving)
                            .accessibilityAddTraits(currentIcon == icon ? .isSelected : [])
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(LuneColor.danger)
                    }
                }
                .padding(20)
            }
            .navigationTitle(selection == nil ? "Profile avatar" : "Choose an avatar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .overlay {
                if isSaving { ProgressView().controlSize(.large) }
            }
        }
    }

    private func select(_ icon: ProfileIcon) {
        guard !isSaving else { return }
        if let selection {
            selection.wrappedValue = icon
            dismiss()
            return
        }
        guard icon != currentIcon else {
            dismiss()
            return
        }
        isSaving = true
        errorMessage = nil
        Task {
            do {
                _ = try await session.updateAvatarIcon(icon.rawValue)
                dismiss()
            } catch {
                errorMessage = error.plainMessage
            }
            isSaving = false
        }
    }
}
