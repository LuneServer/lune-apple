import CoreGraphics
import Foundation
import Testing
@testable import LuneKit

@Suite("TrickplayInfo")
struct TrickplayInfoTests {
    private func decode(_ json: String) throws -> TrickplayInfo {
        try JSONDecoder().decode(TrickplayInfo.self, from: Data(json.utf8))
    }

    @Test func decodesServerShapeAndMapsIntervalTiles() throws {
        let info = try decode("""
        {"format":"jpg","interval_ms":10000,"thumb_width":320,"thumb_height":180,
         "columns":10,"rows":10,"thumb_count":150,
         "sheet_urls":["/api/v1/items/a/trickplay/0.jpg?v=1","/api/v1/items/a/trickplay/1.jpg?v=1"]}
        """)
        #expect(info.tileIndex(atMS: 0) == 0)
        #expect(info.tileIndex(atMS: 25_000) == 2)
        #expect(info.tileIndex(atMS: 99_999_999) == 149)

        let loc = try #require(info.tileLocation(123))
        #expect(loc.sheet == 1)
        #expect(loc.rect == CGRect(x: 960, y: 360, width: 320, height: 180))
        #expect(info.tileLocation(150) == nil)
    }

    @Test func usesKeyframeTimestampsWhenPresent() throws {
        let info = try decode("""
        {"format":"webp","timestamps_ms":[0,4000,12000,30000],"interval_ms":10000,
         "thumb_width":320,"thumb_height":134,"columns":2,"rows":2,"thumb_count":4,
         "sheet_urls":["/s/0.webp"]}
        """)
        #expect(info.tileIndex(atMS: 3_999) == 0)
        #expect(info.tileIndex(atMS: 12_000) == 2)
        #expect(info.tileIndex(atMS: 29_000) == 2)
        #expect(info.tileIndex(atMS: 31_000) == 3)
    }
}
