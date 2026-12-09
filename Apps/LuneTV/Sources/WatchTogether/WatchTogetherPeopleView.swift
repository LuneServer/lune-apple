import SwiftUI
import LuneKit
import LuneUI

/// Manage Watch Together people, favourites, saved groups, and invite policy on tvOS.
struct WatchTogetherPeopleView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var data: TogetherPeople?
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var usernameInput = ""
    @State private var isAddingPerson = false

    @State private var showGroupEditor = false
    @State private var editingGroup: TogetherGroup?

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(LuneColor.danger)
                    }
                }

                if let data {
                    Section {
                        Picker("Who Can Invite You", selection: Binding(
                            get: { data.invitePolicy },
                            set: { newValue in
                                Task { await updatePolicy(newValue) }
                            }
                        )) {
                            Text("Anyone on this server").tag(TogetherInvitePolicy.everyone)
                            Text("Only my favourites").tag(TogetherInvitePolicy.favourites)
                            Text("Nobody").tag(TogetherInvitePolicy.nobody)
                        }
                    } header: {
                        Text("Invites")
                    } footer: {
                        Text("Profiles in your own household can invite you unless you choose Nobody.")
                    }

                    Section {
                        TextField("Add favourite by exact username", text: $usernameInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .submitLabel(.done)
                            .onSubmit { Task { await addPerson() } }

                        Button {
                            Task { await addPerson() }
                        } label: {
                            HStack {
                                Label(isAddingPerson ? "Adding…" : "Add Favourite", systemImage: "person.badge.plus")
                                Spacer()
                                if isAddingPerson { ProgressView() }
                            }
                        }
                        .disabled(usernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAddingPerson)

                        if data.people.isEmpty {
                            Text("People you watch with and profiles in your household appear here.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(data.people) { person in
                                Button {
                                    Task { await toggleFavourite(person) }
                                } label: {
                                    HStack(spacing: 16) {
                                        ProfileAvatarCircle(avatarURL: person.avatarURL, avatarIcon: person.avatarIcon, size: 48)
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
                    } header: {
                        Text("People & Favourites")
                    } footer: {
                        Text("Select a person to add or remove them from your favourites.")
                    }

                    Section {
                        Button {
                            editingGroup = nil
                            showGroupEditor = true
                        } label: {
                            Label("New Group", systemImage: "plus.circle.fill")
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
                    } header: {
                        Text("Saved Groups")
                    }
                } else if isLoading {
                    Section {
                        HStack(spacing: 16) {
                            ProgressView()
                            Text("Loading your people…")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("People & Groups")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showGroupEditor) {
            WatchTogetherGroupEditorSheet(
                existing: editingGroup,
                availablePeople: data?.people ?? [],
                onSaved: { Task { await load() } }
            )
        }
        .task {
            await load()
        }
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

    private func updatePolicy(_ policy: TogetherInvitePolicy) async {
        let previous = data?.invitePolicy
        if let cur = data {
            data = TogetherPeople(people: cur.people, groups: cur.groups, invitePolicy: policy)
        }
        errorMessage = nil
        do {
            try await session.client.setTogetherInvitePolicy(policy)
        } catch {
            if let cur = data, let previous {
                data = TogetherPeople(people: cur.people, groups: cur.groups, invitePolicy: previous)
            }
            errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t update invite setting.")
        }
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

private struct WatchTogetherGroupEditorSheet: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss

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

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(LuneColor.danger)
                    }
                }

                Section("Group Name") {
                    TextField("e.g. Film Club", text: $name)
                        .autocorrectionDisabled()
                }

                Section {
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
                                    .foregroundStyle(selected ? LuneColor.telemetry : .secondary)
                            }
                        }
                    }
                } header: {
                    Text("Members (\(selectedIDs.count) of 15)")
                }

                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Text(isBusy ? "Saving…" : (existing == nil ? "Create Group" : "Save Changes"))
                                .fontWeight(.semibold)
                            Spacer()
                            if isBusy { ProgressView() }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy)

                    if existing != nil {
                        Button(role: .destructive) {
                            Task { await deleteGroup() }
                        } label: {
                            Text("Delete Group")
                        }
                        .disabled(isBusy)
                    }
                }
            }
            .navigationTitle(existing == nil ? "New Group" : "Edit Group")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func save() async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let memberIDs = availablePeople.map(\.userID).filter { selectedIDs.contains($0) }
        do {
            if let existing {
                _ = try await session.client.updateTogetherGroup(id: existing.id, name: trimmed, memberIDs: memberIDs)
            } else {
                _ = try await session.client.createTogetherGroup(name: trimmed, memberIDs: memberIDs)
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
