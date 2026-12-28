import Foundation
import Testing
@testable import LuneKit

@Suite("Plain error sentences")
struct PlainMessagesTests {
    private func http(_ status: Int, _ detail: String) -> String? {
        LuneAPIError.httpError(status: status, title: nil, detail: detail, retryAfter: nil, totpRequired: false).plainMessage
    }

    @Test("Known server messages become sentences, whatever their case or full stop")
    func known() {
        #expect(LuneAPIError.unauthorized(detail: "Invalid username or password.").plainMessage
            == "That username and password don’t match. Check both and try again.")
        #expect(LuneAPIError.forbidden(detail: "forbidden: access to this library is restricted").plainMessage
            == "You don’t have access to this library.")
    }

    @Test("A server fault is never quoted, unless it has a sentence")
    func faults() {
        #expect(http(500, "failed to list series") == "Something went wrong on the server. Try again.")
        #expect(http(502, "<html><h1>Bad Gateway</h1></html>") == "The server isn’t answering right now. Try again in a moment.")
        #expect(http(503, "server is busy; try again shortly") == "The server is busy. Try again in a moment.")
    }

    @Test("Other messages are tidied, and empty ones replaced")
    func others() {
        #expect(http(422, "collection name is required") == "Collection name is required.")
        #expect(http(400, "") == "That didn’t work. Try again.")
        #expect(LuneAPIError.decodingError("keyNotFound").plainMessage?.contains("keyNotFound") == false)
    }

    @Test("Says how long to wait")
    func waits() {
        #expect(LuneAPIError.rateLimited(retryAfter: 872, detail: "rate limited").plainMessage
            == "Too many attempts. Wait 15 minutes and try again.")
    }

    @Test("A cancelled request has nothing to say")
    func cancelled() {
        #expect(CancellationError().plainMessage == nil)
        #expect(URLError(.cancelled).plainMessage == nil)
        #expect(URLError(.cannotConnectToHost).plainMessage == PlainMessages.cannotReachServer)
    }
}
