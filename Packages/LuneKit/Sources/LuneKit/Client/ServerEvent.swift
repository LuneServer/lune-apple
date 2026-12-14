import Foundation

/// A lightweight notification pushed by the server over `GET /api/v1/events` (SSE).
public struct ServerEvent: Decodable, Sendable, Equatable {
    public static let libraryUpdated = "library.updated"
    public static let libraryCreated = "library.created"
    public static let libraryDeleted = "library.deleted"
    public static let userStateChanged = "user.state_changed"
    public static let togetherInvites = "together.invites"
    public static let userNotifications = "user.notifications"

    public let type: String
    public let libraryID: String?
    public let added: Int?
    public let updated: Int?
    public let removed: Int?
    public let reason: String?

    enum CodingKeys: String, CodingKey {
        case type
        case libraryID = "library_id"
        case added
        case updated
        case removed
        case reason
    }

    public init(
        type: String,
        libraryID: String? = nil,
        added: Int? = nil,
        updated: Int? = nil,
        removed: Int? = nil,
        reason: String? = nil
    ) {
        self.type = type
        self.libraryID = libraryID
        self.added = added
        self.updated = updated
        self.removed = removed
        self.reason = reason
    }

    /// Parses a single SSE line, returning a decoded `ServerEvent` for `data:` lines and `nil`
    /// for comments (`:`), blank lines, `event:` headers, or unparseable payloads.
    public static func parseSSELine(_ line: String) -> ServerEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty, let data = payload.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ServerEvent.self, from: data)
    }
}

public extension LuneClient {
    /// Opens a reconnecting Server-Sent Events stream against `GET /api/v1/events`.
    ///
    /// Cancelling the consuming task immediately tears down the underlying HTTP stream.
    /// If the server does not implement `/api/v1/events` (`404`), the stream finishes cleanly
    /// without retrying so older servers are never hammered.
    nonisolated func eventStream() -> AsyncStream<ServerEvent> {
        AsyncStream { continuation in
            let task = Task {
                let config = URLSessionConfiguration.default
                config.httpCookieStorage = nil
                config.httpShouldSetCookies = false
                config.requestCachePolicy = .reloadIgnoringLocalCacheData
                // Heartbeats arrive every 25s; timing out at 90s catches silent Wi-Fi/NAT drops.
                config.timeoutIntervalForRequest = 90
                config.timeoutIntervalForResource = .greatestFiniteMagnitude
                let streamSession = URLSession(
                    configuration: config,
                    delegate: OriginScopedRedirectDelegate(),
                    delegateQueue: nil
                )
                defer { streamSession.invalidateAndCancel() }

                var backoffSeconds: Double = 1
                var didForceRefreshAfter401 = false

                while !Task.isCancelled {
                    do {
                        let request = try await self.makeEventsRequest(forceRefresh: didForceRefreshAfter401)
                        didForceRefreshAfter401 = false
                        let (bytes, response) = try await streamSession.bytes(for: request)
                        guard let http = response as? HTTPURLResponse else {
                            throw URLError(.badServerResponse)
                        }

                        if await Self.isAirlockDeviceRevoked(http, bytes: bytes) {
                            await self.noteAirlockDeviceRevoked(token: request.value(forHTTPHeaderField: AirlockHeader.gateToken))
                            break
                        }
                        if http.statusCode == 404 {
                            // Older server without /api/v1/events — stop cleanly. The same plain
                            // 404 is what Airlock answers once this device is revoked, so let the
                            // client confirm admission (a no-op on servers without a gate).
                            await self.noteSuspectedAirlockRejection()
                            break
                        }
                        if http.statusCode == 401 {
                            if !didForceRefreshAfter401 {
                                didForceRefreshAfter401 = true
                                continue
                            }
                            break
                        }
                        guard (200 ..< 300).contains(http.statusCode) else {
                            throw URLError(.badServerResponse)
                        }

                        backoffSeconds = 1
                        for try await line in bytes.lines {
                            if Task.isCancelled { break }
                            if let event = ServerEvent.parseSSELine(line) {
                                continuation.yield(event)
                            }
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        if Task.isCancelled { break }
                    }

                    guard !Task.isCancelled else { break }
                    try? await Task.sleep(for: .seconds(backoffSeconds))
                    backoffSeconds = min(backoffSeconds * 2, 30)
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Streamed-response twin of `LuneAPIError.isAirlockDeviceRevoked`: a `410` with the gate's
    /// `X-Lune-Gate-Error: device_revoked`, falling back to at most 1 KB of the body's `error`.
    nonisolated static func isAirlockDeviceRevoked(_ response: HTTPURLResponse, bytes: URLSession.AsyncBytes) async -> Bool {
        guard response.statusCode == 410 else { return false }
        if response.value(forHTTPHeaderField: AirlockHeader.gateError) != nil {
            return LuneAPIError.isAirlockDeviceRevoked(response, data: nil)
        }
        var body = Data()
        do {
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 1024 { break }
            }
        } catch {
            return false
        }
        return LuneAPIError.isAirlockDeviceRevoked(response, data: body)
    }

    internal func makeEventsRequest(forceRefresh: Bool) async throws -> URLRequest {
        guard let url = URL(string: baseURL.absoluteString + "/api/v1/events") else {
            throw LuneAPIError.invalidServerURL(baseURL.absoluteString)
        }
        let token = try await validAccessToken(forceRefresh: forceRefresh)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return withAirlockHeader(request)
    }
}
