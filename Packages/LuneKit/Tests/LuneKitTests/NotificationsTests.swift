import Foundation
import Testing
@testable import LuneKit

private final class NotificationsMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockClient() async -> LuneClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [NotificationsMockURLProtocol.self]
    let url = URL(string: "http://lune.local:5863")!
    let client = LuneClient(
        baseURL: url,
        tokenStore: InMemoryTokenStore(),
        sessionConfiguration: config
    )
    await client.setCredentials(
        StoredCredentials(
            serverURL: url,
            sessionID: "sess-1",
            accessToken: "test-access-token",
            refreshToken: "test-refresh-token",
            expiresAt: Date().addingTimeInterval(3600)
        )
    )
    return client
}

@Suite("User Notifications DTOs & Preferences")
struct UserNotificationModelTests {
    @Test("Decodes UserNotificationsListResponse and normalizes optional/unknown fields")
    func decodesNotificationList() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let json = """
        {
          "notifications": [
            {
              "id": "notif-1",
              "kind": "request.available",
              "title": "Now Available: Dune (2021)",
              "body": "Ready to watch",
              "severity": "success",
              "action_path": "/requests",
              "read": false,
              "created_at": "2026-12-11T12:00:00Z"
            },
            {
              "id": "notif-2",
              "kind": "future.event",
              "title": "Heads up",
              "body": "",
              "severity": "critical",
              "action_path": "",
              "read_at": "2026-12-11T12:05:00Z",
              "created_at": "2026-12-11T12:01:00Z"
            }
          ],
          "unread_count": 1
        }
        """

        let response = try decoder.decode(UserNotificationsListResponse.self, from: Data(json.utf8))
        #expect(response.unreadCount == 1)
        #expect(response.notifications.count == 2)

        let first = response.notifications[0]
        #expect(first.id == "notif-1")
        #expect(first.kind == "request.available")
        #expect(first.title == "Now Available: Dune (2021)")
        #expect(first.body == "Ready to watch")
        #expect(first.severity == .success)
        #expect(first.actionPath == "/requests")
        #expect(first.read == false)
        #expect(first.readAt == nil)

        let marked = first.markingRead()
        #expect(marked.read == true)
        #expect(marked.readAt != nil)

        let second = response.notifications[1]
        #expect(second.body == nil)
        #expect(second.actionPath == nil)
        #expect(second.severity == .info)
        #expect(second.read == true)
        #expect(second.readAt != nil)
    }

    @Test("UserPreferences notifications_enabled defaults to true and omits nil when encoded")
    func userPreferencesNotificationsEnabled() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()

        // Omitted on older server or new profile -> nil, effective true
        let omitted = try decoder.decode(UserPreferences.self, from: Data("{}".utf8))
        #expect(omitted.notificationsEnabled == nil)
        #expect(omitted.isNotificationsEnabled == true)

        // Encoding nil omits the key so PATCH preserves the server value
        let omittedEncoded = try JSONSerialization.jsonObject(with: try encoder.encode(omitted)) as? [String: Any]
        #expect(omittedEncoded?["notifications_enabled"] == nil)

        // Explicit false decodes and round-trips as false
        let disabled = try decoder.decode(
            UserPreferences.self,
            from: Data(#"{"notifications_enabled":false}"#.utf8)
        )
        #expect(disabled.notificationsEnabled == false)
        #expect(disabled.isNotificationsEnabled == false)

        let disabledRoundTrip = try decoder.decode(UserPreferences.self, from: try encoder.encode(disabled))
        #expect(disabledRoundTrip.notificationsEnabled == false)
        #expect(disabledRoundTrip.isNotificationsEnabled == false)
    }
}

@Suite("User Notifications Client Endpoints", .serialized)
struct UserNotificationClientTests {
    @Test("List, mark read, mark all read, dismiss, and clear notifications hit expected routes")
    func clientRoutes() async throws {
        let client = await makeMockClient()
        var recorded: [(method: String, path: String, query: String?)] = []

        NotificationsMockURLProtocol.handler = { request in
            let url = try #require(request.url)
            recorded.append((request.httpMethod ?? "", url.path, url.query))

            switch (request.httpMethod, url.path) {
            case ("GET", "/api/v1/notifications"):
                let body = """
                {
                  "notifications": [
                    {
                      "id": "n-1",
                      "kind": "request.approved",
                      "title": "Approved",
                      "severity": "info",
                      "action_path": "/requests",
                      "read": false,
                      "created_at": "2026-12-11T12:00:00Z"
                    }
                  ],
                  "unread_count": 1
                }
                """
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(body.utf8))

            case ("POST", "/api/v1/notifications/n-1/read"):
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"unread_count":0}"#.utf8))

            case ("POST", "/api/v1/notifications/read-all"):
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"unread_count":0}"#.utf8))

            case ("DELETE", "/api/v1/notifications/n-1"):
                let resp = HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (resp, Data())

            case ("DELETE", "/api/v1/notifications"):
                let resp = HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (resp, Data())

            default:
                let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
        }
        defer { NotificationsMockURLProtocol.handler = nil }

        let list = try await client.listUserNotifications(limit: 100)
        #expect(list.unreadCount == 1)
        #expect(list.notifications.first?.id == "n-1")

        let unreadAfterOne = try await client.markUserNotificationRead(id: "n-1")
        #expect(unreadAfterOne == 0)

        let unreadAfterAll = try await client.markAllUserNotificationsRead()
        #expect(unreadAfterAll == 0)

        try await client.deleteUserNotification(id: "n-1")
        try await client.clearUserNotifications(all: false)
        try await client.clearUserNotifications(all: true)

        #expect(recorded.count == 6)
        #expect(recorded[0].method == "GET")
        #expect(recorded[0].path == "/api/v1/notifications")
        #expect(recorded[0].query == "limit=50")
        #expect(recorded[1].method == "POST")
        #expect(recorded[1].path == "/api/v1/notifications/n-1/read")
        #expect(recorded[2].method == "POST")
        #expect(recorded[2].path == "/api/v1/notifications/read-all")
        #expect(recorded[3].method == "DELETE")
        #expect(recorded[3].path == "/api/v1/notifications/n-1")
        #expect(recorded[4].method == "DELETE")
        #expect(recorded[4].path == "/api/v1/notifications")
        #expect(recorded[4].query == nil)
        #expect(recorded[5].method == "DELETE")
        #expect(recorded[5].path == "/api/v1/notifications")
        #expect(recorded[5].query == "all=true")
    }
}
