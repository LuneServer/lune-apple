import Testing
@testable import LuneKit

@Suite("Quality limit")
struct QualityLimitTests {
    @Test("A quality limit only converts what is above it, or unknown")
    func quality() {
        #expect(!QualityLimit.needsConversion(limit: nil, sourceBitrate: 80_000_000))
        #expect(!QualityLimit.needsConversion(limit: 10_000_000, sourceBitrate: 8_000_000))
        #expect(QualityLimit.needsConversion(limit: 10_000_000, sourceBitrate: 12_000_000))
        #expect(QualityLimit.needsConversion(limit: 10_000_000, sourceBitrate: 0))
        #expect(QualityLimit.needsConversion(limit: 10_000_000, sourceBitrate: nil))
    }
}
