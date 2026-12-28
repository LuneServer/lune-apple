import Foundation

public extension UserPreferences {
    /// Copies onto `self` only what differs between `base` and `edited`, so a change made here
    /// never puts back a setting changed on the web or another device meanwhile.
    mutating func apply(changesFrom base: UserPreferences, to edited: UserPreferences) {
        func copy<Value: Equatable>(_ field: WritableKeyPath<UserPreferences, Value>) {
            if base[keyPath: field] != edited[keyPath: field] { self[keyPath: field] = edited[keyPath: field] }
        }
        copy(\.audioLanguage)
        copy(\.subtitleLanguage)
        copy(\.subtitlesEnabled)
        copy(\.autoplayNext)
        copy(\.combineNextUp)
        copy(\.posterBadges)
        copy(\.maxBitrate)
        copy(\.showChapterMarkers)
        copy(\.autoSkipIntro)
        copy(\.autoSkipRecap)
        copy(\.autoSkipCredits)
        copy(\.subtitleStyle)
        copy(\.animeAudio)
        copy(\.ratingSources)
        copy(\.notificationsEnabled)
    }

    /// Whether pages already loaded show something the server works out from these settings (the
    /// audio and subtitles a title will play with). Everything else is drawn from the settings
    /// themselves and needs no reload.
    func changesLoadedPages(from old: UserPreferences) -> Bool {
        audioLanguage != old.audioLanguage
            || subtitleLanguage != old.subtitleLanguage
            || subtitlesEnabled != old.subtitlesEnabled
            || animeAudio != old.animeAudio
    }
}

public extension AuthSession {
    /// Saves one change to the synced settings. Saves run one after another, each on top of what
    /// the server has at that moment. Throws when it couldn't be saved; the change is then dropped
    /// and `currentPreferences` is what the server still has.
    func changePreferences(from base: UserPreferences, to edited: UserPreferences) async throws {
        guard base != edited else { return }
        pendingPreferenceChanges.append(PendingPreferenceChange(base: base, edited: edited))
        let previous = preferenceSave
        let save = Task {
            _ = try? await previous?.value
            try await savePendingPreferences()
        }
        preferenceSave = save
        try await save.value
    }

    /// The settings to show: the server's, with changes still being saved on top.
    var currentPreferences: UserPreferences? {
        guard var preferences = currentUser?.preferences else { return nil }
        for change in pendingPreferenceChanges {
            preferences.apply(changesFrom: change.base, to: change.edited)
        }
        return preferences
    }

    private func savePendingPreferences() async throws {
        let batch = pendingPreferenceChanges
        guard !batch.isEmpty, let userID = currentUser?.id else { return }
        do {
            let latest = try await client.me().user
            // Another profile is signed in now: these changes weren't for them.
            guard latest.id == userID, currentUser?.id == userID else {
                pendingPreferenceChanges.removeFirst(batch.count)
                return
            }
            var preferences = latest.preferences
            for change in batch {
                preferences.apply(changesFrom: change.base, to: change.edited)
            }
            let saved = try await client.updateProfile(preferences: preferences)
            pendingPreferenceChanges.removeFirst(batch.count)
            guard currentUser?.id == userID else { return }
            applyUpdatedUser(saved.asUserDTO)
        } catch {
            pendingPreferenceChanges.removeFirst(batch.count)
            throw error
        }
    }
}

struct PendingPreferenceChange {
    let base: UserPreferences
    let edited: UserPreferences
}
