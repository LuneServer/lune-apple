import Foundation
import Testing
@testable import LuneKit

@Suite("Anime audio preference")
struct AnimeAudioTests {
    let decoder = LuneDateCoding.makeDecoder()

    @Test("Absent means automatic and is not sent back")
    func absent() throws {
        let prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":false,"autoplay_next":true}
        """.utf8))
        #expect(prefs.animeAudio == nil)
        // The server keeps a stored choice when the PATCH omits it, so never send null.
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any]
        #expect(encoded?.keys.contains("anime_audio") == false)
    }

    @Test("Round-trips a stored choice and sends auto to clear")
    func roundTrip() throws {
        var prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":false,"autoplay_next":true,"anime_audio":"subbed"}
        """.utf8))
        #expect(prefs.animeAudio == .subbed)
        prefs.animeAudio = .auto
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any]
        #expect(encoded?["anime_audio"] as? String == "auto")
    }

    @Test("Unknown values from a newer server are ignored")
    func lenient() throws {
        let prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":false,"autoplay_next":true,"anime_audio":"both"}
        """.utf8))
        #expect(prefs.animeAudio == nil)
    }
}
