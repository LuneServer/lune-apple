import Foundation
import Testing
@testable import LuneKit

@Suite("Anime audio preference")
struct AnimeAudioTests {
    let decoder = LuneDateCoding.makeDecoder()

    @Test("Missing means Subbed")
    func missing() throws {
        let prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":false,"autoplay_next":true}
        """.utf8))
        #expect(prefs.animeAudio == .subbed)
    }

    @Test("Round-trips a stored choice")
    func roundTrip() throws {
        let prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":false,"autoplay_next":true,"anime_audio":"dubbed"}
        """.utf8))
        #expect(prefs.animeAudio == .dubbed)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any]
        #expect(encoded?["anime_audio"] as? String == "dubbed")
    }

    @Test("Unknown values (including the retired auto) fall back to Subbed")
    func lenient() throws {
        for raw in ["auto", "both"] {
            let prefs = try decoder.decode(UserPreferences.self, from: Data("""
            {"subtitles_enabled":false,"autoplay_next":true,"anime_audio":"\(raw)"}
            """.utf8))
            #expect(prefs.animeAudio == .subbed)
        }
    }
}
