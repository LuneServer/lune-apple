import Foundation
import Testing
@testable import LuneKit

@Suite("Saving one setting at a time")
struct PreferenceChangesTests {
    @Test("A change here keeps a change made elsewhere")
    func keepsOtherChanges() {
        let shown = UserPreferences(subtitlesEnabled: false, autoplayNext: true)
        var edited = shown
        edited.autoplayNext = false
        // Meanwhile the web turned subtitles on.
        var latest = shown
        latest.subtitlesEnabled = true
        latest.apply(changesFrom: shown, to: edited)
        #expect(latest.subtitlesEnabled)
        #expect(!latest.autoplayNext)
    }

    @Test("Every setting is carried over, including back to unset")
    func everyField() throws {
        let old = UserPreferences(audioLanguage: "ja", posterBadges: [])
        let new = UserPreferences(
            audioLanguage: nil, subtitleLanguage: "de", subtitlesEnabled: true, autoplayNext: false,
            combineNextUp: false, posterBadges: PosterBadge.allCases, maxBitrate: 1, showChapterMarkers: false,
            autoSkipIntro: try #require(AutoSkipMode.allCases.first { $0 != .defaultIntro }),
            autoSkipRecap: try #require(AutoSkipMode.allCases.first { $0 != .defaultRecap }),
            autoSkipCredits: try #require(AutoSkipMode.allCases.first { $0 != .defaultCredits }),
            subtitleStyle: .default, animeAudio: try #require(AnimeAudioMode.allCases.first { $0 != .defaultMode }),
            ratingSources: [], notificationsEnabled: false
        )
        var result = old
        result.apply(changesFrom: old, to: new)
        #expect(result == new)
    }

    @Test("Only the audio and subtitle choices need pages reloaded")
    func reloads() {
        let old = UserPreferences()
        #expect(!UserPreferences(autoplayNext: false, combineNextUp: false).changesLoadedPages(from: old))
        #expect(UserPreferences(audioLanguage: "ja").changesLoadedPages(from: old))
    }
}
