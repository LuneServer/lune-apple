import SwiftUI
import LuneKit
import LuneUI

/// Adds a managed household profile (`POST /api/v1/profiles`): a name, one of the bundled
/// avatars, Kids, and a rating limit. Same fields and wording as the Apple TV form; the server
/// enforces the rules (household owners only, at most 10 profiles, and a limit no looser than
/// the owner's own).
struct CreateProfileView: View {
    var onCreated: (ProfileSummaryDTO) -> Void

    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var icon: ProfileIcon = .defaultIcon
    @State private var isKids = false
    /// `nil` means no limit (or, for Kids, the server's Kids default).
    @State private var maxRating: String?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showIconPicker = false
    @FocusState private var isNameFocused: Bool

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreate: Bool {
        !trimmedName.isEmpty && trimmedName.count <= ProfileRules.maxNameLength && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    preview
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }

                Section("Add Profile") {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .autocorrectionDisabled()
                        .focused($isNameFocused)
                        .submitLabel(.done)

                    Button {
                        showIconPicker = true
                    } label: {
                        LabeledContent("Avatar", value: icon.label)
                    }
                    .foregroundStyle(LuneColor.ink)
                }

                Section {
                    Toggle("Kids Profile", isOn: $isKids)

                    Picker("Maximum Rating", selection: $maxRating) {
                        Text(ProfileRules.ratingLabel(maxRating: nil, isKids: isKids)).tag(String?.none)
                        ForEach(ProfileRules.contentRatings, id: \.self) { rating in
                            Text(rating).tag(Optional(rating))
                        }
                    }
                } header: {
                    Text("Parental Controls")
                } footer: {
                    Text("Titles rated above this, and unrated titles, are hidden from this profile. Profiles have no password and share your libraries. Add a PIN or limit libraries in the Lune web app.")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(LuneColor.danger)
                    }
                }
            }
            .toggleStyle(.luneSwitch)
            .navigationTitle("Add Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Create Profile", action: create)
                            .disabled(!canCreate)
                    }
                }
            }
            .sheet(isPresented: $showIconPicker) {
                ProfileIconPickerSheet(selection: $icon)
            }
            .onAppear { isNameFocused = true }
        }
        .interactiveDismissDisabled(isSaving)
    }

    private var preview: some View {
        VStack(spacing: 10) {
            Image(icon.assetName)
                .resizable()
                .scaledToFill()
                .frame(width: 96, height: 96)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.24), lineWidth: 1.5))

            Text(trimmedName.isEmpty ? "New Profile" : trimmedName)
                .font(.title3.weight(.semibold))
                .foregroundStyle(trimmedName.isEmpty ? LuneColor.inkMuted : LuneColor.ink)
                .lineLimit(1)

            HStack(spacing: 8) {
                if isKids {
                    LuneGlassPill("Kids")
                }
                if let rating = maxRating ?? (isKids ? ProfileRules.kidsDefaultRating : nil) {
                    LuneGlassPill(rating)
                }
            }
            .frame(minHeight: 24)

            if isSaving {
                Text("Creating profile…")
                    .font(.footnote)
                    .foregroundStyle(LuneColor.inkSecondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func create() {
        guard canCreate else { return }
        isSaving = true
        errorMessage = nil
        let request = CreateProfileRequest(
            displayName: trimmedName,
            avatarIcon: icon.rawValue,
            isKids: isKids,
            maxContentRating: maxRating
        )
        Task {
            do {
                let created = try await session.client.createProfile(request)
                onCreated(created)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
