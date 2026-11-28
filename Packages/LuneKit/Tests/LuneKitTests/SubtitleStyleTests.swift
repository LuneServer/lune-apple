import Foundation
import Testing
@testable import LuneKit

@Suite("Synced subtitle style")
struct SubtitleStyleTests {
    let decoder = LuneDateCoding.makeDecoder()

    @Test("Absent until first saved, and not sent back when absent")
    func absent() throws {
        let prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":true,"autoplay_next":true}
        """.utf8))
        #expect(prefs.subtitleStyle == nil)
        #expect(prefs.effectiveSubtitleStyle == .default)

        // The server keeps a stored style when the PATCH omits it, so never send null.
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any]
        #expect(encoded?.keys.contains("subtitle_style") == false)
    }

    @Test("Round-trips a stored style")
    func roundTrip() throws {
        let prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":false,"autoplay_next":true,
         "subtitle_style":{"size":"large","color":"yellow","background":false,"outline":true}}
        """.utf8))
        let want = SubtitleStyle(size: .large, color: .yellow, background: false, outline: true)
        #expect(prefs.subtitleStyle == want)

        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any]
        let style = encoded?["subtitle_style"] as? [String: Any]
        #expect(style?["size"] as? String == "large")
        #expect(style?["color"] as? String == "yellow")
        #expect(style?["background"] as? Bool == false)
        #expect(style?["outline"] as? Bool == true)
    }

    @Test("Unknown values from a newer server fall back to the default")
    func lenient() throws {
        let style = try decoder.decode(SubtitleStyle.self, from: Data("""
        {"size":"huge","color":"orange","background":false}
        """.utf8))
        #expect(style == SubtitleStyle(size: .medium, color: .white, background: false, outline: false))
    }
}
