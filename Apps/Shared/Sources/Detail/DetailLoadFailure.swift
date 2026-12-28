import LuneKit

/// Why a title's page has nothing to show.
struct DetailLoadFailure: Equatable {
    let heading: String
    let message: String
    /// Asking again can't change the answer: this profile may not see it, or it has gone.
    let isFinal: Bool

    /// nil when the request was only cancelled.
    init?(_ error: Error, title: String?) {
        guard let plain = error.plainMessage else { return nil }
        switch error as? LuneAPIError {
        case .forbidden:
            heading = "This profile can’t watch this"
            message = "It’s above this profile’s age limit, or in a library this profile doesn’t have."
            isFinal = true
        case .notFound:
            heading = "This title is no longer here"
            message = "It may have been removed from the server."
            isFinal = true
        default:
            heading = title.map { "Couldn’t load \($0)" } ?? "Couldn’t load this title"
            message = plain
            isFinal = false
        }
    }
}
