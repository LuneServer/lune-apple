import SwiftUI
import LuneKit
import LuneUI

/// Manage Watch Together people, favourites, and saved groups on tvOS.
/// Laid out like `SettingsView` and `CreateProfileView` (summary column on the left, native
/// grouped `Form` on the right) on an opaque `LuneColor.canvas` background.
struct WatchTogetherPeopleView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var data: TogetherPeople?
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var usernameInput = ""
    @State private var isAddingPerson = false

    @State private var showGroupEditor = false
    @State private var editingGroup: TogetherGroup?

    private var favouriteCount: Int {
        data?.people.filter(\.favourite).count ?? 0
    }

    private var groupCount: Int {
        data?.groups.count ?? 0
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            HStack(spacing: 0) {
                summaryColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        width * 0.38
                    }

                rightForm
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .fullScreenCover(isPresented: $showGroupEditor) {
            WatchTogetherGroupEditorView(
                existing: editingGroup,
                availablePeople: data?.people ?? [],
                onSaved: { Task { await load() } }
            )
        }
        .task {
            await load()
        }
    }

    // MARK: - Left Column (Summary)

    private var summaryColumn: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)

            Image(systemName: "person.2.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(LuneColor.ink)
                .frame(width: 140, height: 140)
                .background(Circle().fill(LuneColor.tone.opacity(0.12)))
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.2), lineWidth: 1.5))

            VStack(spacing: 10) {
                Text("People & groups")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)

                Text("Save favourites by username and group people together for one-tap room invites.")
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            if data != nil {
                HStack(spacing: 10) {
                    LuneGlassPill(favouriteCount == 1 ? "1 favourite" : "\(favouriteCount) favourites")
                    LuneGlassPill(groupCount == 1 ? "1 group" : "\(groupCount) groups")
                }
            }

            Group {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                } else if isLoading && data == nil {
                    HStack(spacing: 14) {
                        ProgressView()
                            .tint(LuneColor.inkSecondary)
                        Text("Loading your people…")
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 48)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
    }

    // MARK: - Right Column (Native tvOS Form)

    private var rightForm: some View {
        Form {
            if let data {
                Section {
                    SettingsSectionHeader("Add favourite")

                    TextField("Exact username", text: $usernameInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .submitLabel(.done)
                        .onSubmit { Task { await addPerson() } }
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)

                    Button {
                        guard !isAddingPerson else { return }
                        Task { await addPerson() }
                    } label: {
                        HStack {
                            Label(isAddingPerson ? "Adding…" : "Add favourite", systemImage: "person.badge.plus")
                            Spacer()
                            if isAddingPerson { ProgressView() }
                        }
                    }
                    .disabled(usernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isAddingPerson)

                    SettingsSectionFooter("Enter someone’s exact username on this server to star them as a favourite.")
                }

                Section {
                    SettingsSectionHeader("People")

                    if data.people.isEmpty {
                        Text("People you watch with and profiles in your household appear here.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(data.people) { person in
                            Button {
                                Task { await toggleFavourite(person) }
                            } label: {
                                HStack(spacing: 16) {
                                    ProfileAvatarCircle(avatarURL: person.avatarURL, avatarIcon: person.avatarIcon, size: 46)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(person.displayName)
                                            .fontWeight(.semibold)
                                        Text(person.household ? "Your household" : "@\(person.username)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: person.favourite ? "star.fill" : "star")
                                        .foregroundStyle(person.favourite ? LuneColor.warning : .secondary)
                                }
                            }
                        }
                    }

                    SettingsSectionFooter("Select a person to add or remove them from your favourites.")
                }

                Section {
                    SettingsSectionHeader("Saved groups")

                    Button {
                        editingGroup = nil
                        showGroupEditor = true
                    } label: {
                        Label("New group", systemImage: "plus.circle.fill")
                    }
                    .disabled(data.people.isEmpty)

                    if data.groups.isEmpty {
                        Text(data.people.isEmpty
                             ? "Add a favourite or watch with someone first to create a group."
                             : "Save a group to invite several people at once.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(data.groups) { group in
                            Button {
                                editingGroup = group
                                showGroupEditor = true
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.name)
                                            .fontWeight(.semibold)
                                        Text(group.members.isEmpty ? "No members" : group.members.map(\.displayName).joined(separator: ", "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("Edit")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            Section {
                Button(role: .cancel) {
                    dismiss()
                } label: {
                    Label("Done", systemImage: "checkmark")
                }
            }
        }
        .formStyle(.grouped)
        .modifier(LightModeFormInk(isLight: colorScheme == .light))
        .scrollClipDisabled()
        .contentMargins(.horizontal, 40, for: .scrollContent)
        .padding(.trailing, 48)
    }

    private func load() async {
        isLoading = true
        do {
            data = try await session.client.togetherPeople()
            errorMessage = nil
        } catch {
            errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t load your people.")
        }
        isLoading = false
    }

    private func addPerson() async {
        let trimmed = usernameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        guard !cleaned.isEmpty, !isAddingPerson else { return }
        isAddingPerson = true
        errorMessage = nil
        defer { isAddingPerson = false }
        do {
            _ = try await session.client.addTogetherPerson(username: cleaned)
            usernameInput = ""
            await load()
        } catch {
            errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t add that username.")
        }
    }

    private func toggleFavourite(_ person: TogetherPerson) async {
        errorMessage = nil
        do {
            try await session.client.setTogetherFavourite(userID: person.userID, favourite: !person.favourite)
            await load()
        } catch {
            errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t update favourite.")
        }
    }
}

// MARK: - Group Editor

private struct WatchTogetherGroupEditorView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let existing: TogetherGroup?
    let availablePeople: [TogetherPerson]
    let onSaved: () -> Void

    @State private var name: String
    @State private var selectedIDs: Set<String>
    @State private var isBusy = false
    @State private var errorMessage: String?

    init(existing: TogetherGroup?, availablePeople: [TogetherPerson], onSaved: @escaping () -> Void) {
        self.existing = existing
        self.availablePeople = availablePeople
        self.onSaved = onSaved
        _name = State(initialValue: existing?.name ?? "")
        _selectedIDs = State(initialValue: Set(existing?.members.map(\.userID) ?? []))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            HStack(spacing: 0) {
                summaryColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        width * 0.38
                    }

                form
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var summaryColumn: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)

            Image(systemName: "person.3.fill")
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(LuneColor.ink)
                .frame(width: 140, height: 140)
                .background(Circle().fill(LuneColor.tone.opacity(0.12)))
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.2), lineWidth: 1.5))

            Text(trimmedName.isEmpty ? (existing == nil ? "New group" : "Edit group") : trimmedName)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(trimmedName.isEmpty ? LuneColor.inkMuted : LuneColor.ink)
                .lineLimit(1)

            LuneGlassPill("\(selectedIDs.count) of 15 Members")

            Group {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(LuneColor.danger)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(minHeight: 40)
            .padding(.horizontal, 48)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
    }

    private var form: some View {
        Form {
            Section {
                SettingsSectionHeader("Group name")

                TextField("e.g. Film Club", text: $name)
                    .autocorrectionDisabled()
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
            }

            Section {
                SettingsSectionHeader("Members (\(selectedIDs.count) of 15)")

                ForEach(availablePeople) { person in
                    let selected = selectedIDs.contains(person.userID)
                    Button {
                        if selected {
                            selectedIDs.remove(person.userID)
                        } else if selectedIDs.count < 15 {
                            selectedIDs.insert(person.userID)
                        }
                    } label: {
                        HStack(spacing: 16) {
                            ProfileAvatarCircle(avatarURL: person.avatarURL, avatarIcon: person.avatarIcon, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.displayName)
                                    .fontWeight(.semibold)
                                Text(person.household ? "Your household" : "@\(person.username)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? LuneColor.ink : .secondary)
                        }
                    }
                }
            }

            Section {
                Button {
                    guard !isBusy else { return }
                    Task { await save() }
                } label: {
                    HStack {
                        Label(isBusy ? "Saving…" : (existing == nil ? "Create group" : "Save changes"), systemImage: "checkmark.circle.fill")
                        Spacer()
                        if isBusy { ProgressView() }
                    }
                }
                .disabled(trimmedName.isEmpty && !isBusy)

                if existing != nil {
                    Button(role: .destructive) {
                        guard !isBusy else { return }
                        Task { await deleteGroup() }
                    } label: {
                        Label("Delete group", systemImage: "trash")
                    }
                }

                Button(role: .cancel) {
                    guard !isBusy else { return }
                    dismiss()
                } label: {
                    Label("Cancel", systemImage: "xmark")
                }
            }
        }
        .formStyle(.grouped)
        .modifier(LightModeFormInk(isLight: colorScheme == .light))
        .scrollClipDisabled()
        .contentMargins(.horizontal, 40, for: .scrollContent)
        .padding(.trailing, 48)
    }

    private func save() async {
        guard !trimmedName.isEmpty, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let memberIDs = availablePeople.map(\.userID).filter { selectedIDs.contains($0) }
        do {
            if let existing {
                _ = try await session.client.updateTogetherGroup(id: existing.id, name: trimmedName, memberIDs: memberIDs)
            } else {
                _ = try await session.client.createTogetherGroup(name: trimmedName, memberIDs: memberIDs)
            }
            onSaved()
            dismiss()
        } catch {
            errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t save group.")
        }
    }

    private func deleteGroup() async {
        guard let existing, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await session.client.deleteTogetherGroup(id: existing.id)
            onSaved()
            dismiss()
        } catch {
            errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t delete group.")
        }
    }
}
