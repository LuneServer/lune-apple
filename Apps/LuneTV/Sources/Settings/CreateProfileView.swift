import SwiftUI
import LuneKit
import LuneUI

/// Adds a managed household profile (`POST /api/v1/profiles`) from the Apple TV: a name, one of
/// the bundled avatars, Kids, and a rating limit. Laid out like Settings (summary column on the
/// left, native `Form` on the right). The server enforces the rules: household owners only, at
/// most 10 profiles, and a limit no looser than the owner's own.
struct CreateProfileView: View {
    var onCreated: (ProfileSummaryDTO) -> Void

    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var name = ""
    @State private var icon: ProfileIcon = .defaultIcon
    @State private var isKids = false
    /// `nil` means no limit (or, for Kids, the server's Kids default).
    @State private var maxRating: String?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showIconPicker = false
    @State private var showRatingDialog = false
    @FocusState private var isNameFocused: Bool

    /// Mirrors `store.DefaultKidsMaxContentRating` on the server.
    private static let kidsDefaultRating = "PG"
    private static let ratings = ["G", "PG", "PG-13", "R", "NC-17"]

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreate: Bool {
        !trimmedName.isEmpty && trimmedName.count <= 64 && !isSaving
    }

    private var ratingLabel: String {
        if let maxRating { return maxRating }
        return isKids ? "\(Self.kidsDefaultRating) (Kids default)" : "No Limit"
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            HStack(spacing: 0) {
                previewColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        width * 0.38
                    }

                form
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showIconPicker) {
            ProfileIconPickerSheet(selection: $icon)
        }
        .onAppear {
            isNameFocused = true
        }
    }

    // MARK: - Left Column (Preview)

    private var previewColumn: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)

            Image(icon.assetName)
                .resizable()
                .scaledToFill()
                .frame(width: 220, height: 220)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(LuneColor.tone.opacity(0.24), lineWidth: 2)
                )
                .shadow(color: .black.opacity(0.3), radius: 16, y: 8)

            Text(trimmedName.isEmpty ? "New Profile" : trimmedName)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(trimmedName.isEmpty ? LuneColor.inkMuted : LuneColor.ink)
                .lineLimit(1)

            HStack(spacing: 8) {
                if isKids {
                    LuneGlassPill("Kids")
                }
                if let rating = maxRating ?? (isKids ? Self.kidsDefaultRating : nil) {
                    LuneGlassPill(rating)
                }
            }
            .frame(minHeight: 30)

            Group {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                } else if isSaving {
                    HStack(spacing: 14) {
                        ProgressView()
                            .tint(LuneColor.inkSecondary)
                        Text("Creating profile…")
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                }
            }
            .frame(minHeight: 40)
            .padding(.horizontal, 48)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
    }

    // MARK: - Right Column (Native tvOS Form)

    private var form: some View {
        Form {
            Section {
                SettingsSectionHeader("Add Profile")

                TextField("Name", text: $name)
                    .textContentType(.name)
                    .autocorrectionDisabled()
                    .focused($isNameFocused)

                Button {
                    showIconPicker = true
                } label: {
                    HStack {
                        Text("Avatar")
                        Spacer()
                        Text(icon.label)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                SettingsSectionHeader("Parental Controls")

                Toggle("Kids Profile", isOn: $isKids)

                Button {
                    showRatingDialog = true
                } label: {
                    HStack {
                        Text("Maximum Rating")
                        Spacer()
                        Text(ratingLabel)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Maximum Rating",
                    isPresented: $showRatingDialog,
                    titleVisibility: .visible
                ) {
                    Button(isKids ? "\(Self.kidsDefaultRating) (Kids default)" : "No Limit") {
                        maxRating = nil
                    }
                    ForEach(Self.ratings, id: \.self) { rating in
                        Button(rating) { maxRating = rating }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Titles rated above this, and unrated titles, are hidden from this profile.")
                }

                SettingsSectionFooter(
                    "Profiles have no password and share your libraries. Add a PIN or limit libraries in the Lune web app."
                )
            }

            Section {
                Button {
                    create()
                } label: {
                    Label(isSaving ? "Creating…" : "Create Profile", systemImage: "person.crop.circle.badge.plus")
                }
                .disabled(!canCreate)

                Button(role: .cancel) {
                    dismiss()
                } label: {
                    Label("Cancel", systemImage: "xmark")
                }
                .disabled(isSaving)
            }
        }
        .modifier(LightModeFormInk(isLight: colorScheme == .light))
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
