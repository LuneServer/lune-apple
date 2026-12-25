import Foundation
import Testing
@testable import LuneKit

@Suite("Request words")
struct RequestWordsTests {
    private static let now = Date(timeIntervalSince1970: 1_780_000_000)

    private func request(
        _ status: String, id: String = "1", note: String? = nil, ago: TimeInterval = 7200, extra: String = ""
    ) throws -> MediaRequestDTO {
        let created = LuneDateCoding.formatRFC3339(Self.now.addingTimeInterval(-ago))
        let noteField = note.map { "\"status_note\":\"\($0)\"," } ?? ""
        let json = """
        {"id":"\(id)","user_id":"u","username":"sam","display_name":"Sam","media_type":"movie","is_anime":false,
        "tmdb_id":7,"title":"T","status":"\(status)",\(noteField)\(extra)"created_at":"\(created)","updated_at":"\(created)"}
        """
        return try LuneDateCoding.makeDecoder().decode(MediaRequestDTO.self, from: Data(json.utf8))
    }

    @Test("A failed request is never just asked for, and only an admin reads why")
    func failed() throws {
        let failed = try request("failed", note: "radarr: http 503")
        #expect(failed.requesterText(now: Self.now).label == "Couldn’t be sent to the download app")
        #expect(failed.adminText(now: Self.now).label == "Radarr didn’t answer")
        #expect(RequestWords.discoverText(status: "failed", isAdmin: false).label == "Waiting for the admin")
        #expect(RequestSection(status: "failed") == .notAdded)
    }

    @Test("Works with a server that doesn't send who reviewed it or whether it's being sent")
    func olderServer() throws {
        let pending = try request("pending")
        #expect(pending.requesterText(now: Self.now) == RequestStatusText("Waiting for approval", .warning, detail: "You asked 2 hours ago"))
        #expect(!pending.isBeingSent)
        let sending = try request("approved", extra: "\"sending\":true,")
        #expect(sending.requesterText(now: Self.now).tone == .live)
        #expect(sending.adminText(now: Self.now).label == "Being sent to Radarr")
    }

    @Test("A status from the future is on its way")
    func unknown() {
        #expect(RequestSection(status: "queued") == .onTheWay)
    }

    @Test("A declined request asked for again gives way to the newer one")
    func replaced() throws {
        let old = try request("declined", id: "old", ago: 90_000)
        let new = try request("pending", id: "new", ago: 60)
        #expect(RequestWords.withoutReplaced([new, old]).map(\.id) == ["new"])
        #expect(RequestWords.withoutReplaced([old]).map(\.id) == ["old"])
    }
}
