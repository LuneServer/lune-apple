import Foundation
import Testing
@testable import LuneKit

@Suite("ServerEvent SSE Parsing")
struct ServerEventTests {
    @Test("Decodes library.updated data line")
    func decodesLibraryUpdated() {
        let line = #"data: {"type":"library.updated","library_id":"lib-42","added":3,"updated":1,"removed":0}"#
        let event = ServerEvent.parseSSELine(line)
        #expect(event == ServerEvent(
            type: ServerEvent.libraryUpdated,
            libraryID: "lib-42",
            added: 3,
            updated: 1,
            removed: 0
        ))
    }

    @Test("Decodes user.state_changed data line")
    func decodesUserStateChanged() {
        let line = #"data: {"type":"user.state_changed","reason":"marks"}"#
        let event = ServerEvent.parseSSELine(line)
        #expect(event == ServerEvent(
            type: ServerEvent.userStateChanged,
            reason: "marks"
        ))
    }

    @Test("Decodes user.notifications data line")
    func decodesUserNotifications() {
        let line = #"data: {"type":"user.notifications"}"#
        let event = ServerEvent.parseSSELine(line)
        #expect(event == ServerEvent(type: ServerEvent.userNotifications))
    }

    @Test("Ignores comments, event headers, blank lines, and invalid JSON")
    func ignoresNonDataLines() {
        #expect(ServerEvent.parseSSELine(": connected") == nil)
        #expect(ServerEvent.parseSSELine(": keepalive") == nil)
        #expect(ServerEvent.parseSSELine("event: library.updated") == nil)
        #expect(ServerEvent.parseSSELine("") == nil)
        #expect(ServerEvent.parseSSELine("data: ") == nil)
        #expect(ServerEvent.parseSSELine("data: {not json") == nil)
    }
}
