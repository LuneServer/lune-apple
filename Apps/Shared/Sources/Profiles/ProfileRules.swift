import LuneKit

/// Household profile rules shared by the Apple TV and iPhone/iPad apps. The server enforces
/// them too; the apps mirror them only to hide controls that would be refused.
enum ProfileRules {
    /// Mirrors `auth.MaxManagedProfilesPerHousehold` on the server.
    static let maxManagedProfiles = 10

    /// Mirrors `store.DefaultKidsMaxContentRating` on the server.
    static let kidsDefaultRating = "PG"

    /// Content ratings offered for a profile's limit, least to most restrictive last.
    static let contentRatings = ["G", "PG", "PG-13", "R", "NC-17"]

    /// Longest display name the server accepts.
    static let maxNameLength = 64

    /// Household owners (not managed or Kids profiles) can add up to `maxManagedProfiles`.
    static func canAddProfile(currentUser: UserDTO?, profiles: [ProfileSummaryDTO]) -> Bool {
        guard let user = currentUser, !user.isManaged, !user.isKids else { return false }
        return profiles.filter(\.isManaged).count < maxManagedProfiles
    }

    /// "PG (Kids default)" / "No Limit" when no explicit limit is chosen.
    static func ratingLabel(maxRating: String?, isKids: Bool) -> String {
        if let maxRating { return maxRating }
        return isKids ? "\(kidsDefaultRating) (Kids default)" : "No Limit"
    }

    /// Subtitle under "Who's Watching?".
    static func switcherSubtitle(profileCount: Int, isLoading: Bool, canAddProfile: Bool) -> String {
        guard profileCount == 1, !isLoading else { return "Select a profile in your household." }
        return canAddProfile
            ? "Add a profile for everyone who watches."
            : "This is the only profile in your household."
    }
}
