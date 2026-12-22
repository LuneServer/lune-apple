import Testing
@testable import LuneKit

@Suite("Episode codes")
struct EpisodeCodeTests {
    @Test("Writes season, seasonless and absolute-only codes without padding")
    func format() {
        #expect(EpisodeCode.format(season: 1, episode: 2) == "S1 E2")
        #expect(EpisodeCode.format(season: 0, episode: 12) == "S0 E12")
        #expect(EpisodeCode.format(season: nil, episode: 5) == "E5")
        #expect(EpisodeCode.format(season: nil, episode: nil, absolute: 5) == "EP 5")
        #expect(EpisodeCode.format(season: 1, episode: nil) == nil)
        #expect(EpisodeCode.unbreakable("S1 E2") == "S1\u{00A0}E2")
    }

    @Test("Recognises a title that only repeats the code, in old and new forms")
    func repeatedTitle() {
        for title in ["S01E02", "S1E2", "s01 e02", "S01:E02", "S1 E2"] {
            #expect(EpisodeCode.isRepeated(by: title, code: "S1 E2"))
        }
        #expect(EpisodeCode.isRepeated(by: "E05", code: "E5"))
        #expect(EpisodeCode.isRepeated(by: "E05", code: "EP 5"))
        #expect(EpisodeCode.isRepeated(by: "EP 05", code: "EP 5"))
        #expect(!EpisodeCode.isRepeated(by: "S01E20", code: "S1 E2"))
        #expect(!EpisodeCode.isRepeated(by: "S10E02", code: "S1 E2"))
        #expect(!EpisodeCode.isRepeated(by: "The Arrival", code: "S1 E2"))
    }
}
