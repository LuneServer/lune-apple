import SwiftUI
import LuneKit
import LuneUI

/// Changes the signed-in person's password. What is typed lives only in this sheet: it is never
/// logged or stored, and goes with the sheet.
struct ChangePasswordView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var new = ""
    @State private var isNewShown = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    private enum Field { case current, new }
    /// The server's own limits.
    private static let allowedLength = 8...128

    private var canSave: Bool {
        !current.isEmpty && Self.allowedLength.contains(new.count) && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // So a password manager saves the new one under the right name.
                    TextField("Username", text: .constant(session.currentUser?.username ?? ""))
                        .textContentType(.username)
                        .disabled(true)
                        .foregroundStyle(LuneColor.inkSecondary)
                    SecureField("Current password", text: $current)
                        .textContentType(.password)
                        .focused($focus, equals: .current)
                        .submitLabel(.next)
                        .onSubmit { focus = .new }
                }

                Section {
                    HStack {
                        Group {
                            if isNewShown {
                                TextField("New password", text: $new)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            } else {
                                SecureField("New password", text: $new)
                            }
                        }
                        .textContentType(.newPassword)
                        .focused($focus, equals: .new)
                        .submitLabel(.done)
                        .onSubmit(save)

                        Button(isNewShown ? "Hide password" : "Show password", systemImage: isNewShown ? "eye.slash" : "eye") {
                            isNewShown.toggle()
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(LuneColor.inkSecondary)
                    }
                } footer: {
                    Text("At least 8 characters. Devices signed in as you will be signed out, except this one. Other profiles on this account stay signed in.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(LuneColor.danger)
                    }
                }
            }
            .navigationTitle("Change password")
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
                        Button("Change", action: save)
                            .disabled(!canSave)
                    }
                }
            }
            .onAppear { focus = .current }
        }
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                try await session.client.changePassword(current: current, new: new)
                router.showNotice("Password changed.")
                dismiss()
            } catch LuneClient.ChangePasswordError.wrongPassword {
                errorMessage = "That isn’t your password."
                current = ""
                focus = .current
            } catch {
                errorMessage = error.plainMessage
            }
        }
    }
}
