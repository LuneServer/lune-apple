import Foundation

/// A minimal Server-Sent Events line parser that keeps the `event:` name (the `/api/v1/events`
/// helper only needs `data:`). Feed it lines without their terminator; a blank line dispatches.
public struct SSEMessageParser: Sendable {
    public struct Message: Sendable, Equatable {
        public let event: String
        public let data: String
    }

    private var eventName = ""
    private var dataLines: [String] = []

    public init() {}

    /// Returns a message when `line` completes one.
    public mutating func feed(_ line: String) -> Message? {
        if line.isEmpty {
            defer {
                eventName = ""
                dataLines = []
            }
            guard !dataLines.isEmpty else { return nil }
            return Message(event: eventName.isEmpty ? "message" : eventName, data: dataLines.joined(separator: "\n"))
        }
        if line.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": eventName = String(value)
        case "data": dataLines.append(String(value))
        default: break
        }
        return nil
    }
}

/// An update from `GET /api/v1/together/{id}/events`.
public enum TogetherStreamEvent: Sendable, Equatable {
    /// The stream is open (the server's `: connected` comment arrived or the response began).
    case connected
    /// `together.state`: the full room snapshot.
    case state(TogetherRoom)
    /// `together.closed`: this membership's stream ended for good.
    case closed(TogetherCloseReason)
    /// The server refused the stream (403 not a member / 404 room gone). The stream finishes.
    case refused(status: Int)

    /// Decodes one SSE message; nil for unknown events or malformed payloads.
    public static func decode(_ message: SSEMessageParser.Message, decoder: JSONDecoder) -> TogetherStreamEvent? {
        switch message.event {
        case "together.state":
            guard let data = message.data.data(using: .utf8),
                  let room = try? decoder.decode(TogetherRoom.self, from: data) else { return nil }
            return .state(room)
        case "together.closed":
            struct Payload: Decodable { let reason: String? }
            let reason = message.data.data(using: .utf8)
                .flatMap { try? decoder.decode(Payload.self, from: $0) }?
                .reason
                .flatMap(TogetherCloseReason.init(rawValue:))
            if let reason, reason == .left || reason == .removed || reason == .replaced {
                return .closed(reason)
            }
            return .closed(.roomEnded)
        default:
            return nil
        }
    }
}

public extension LuneClient {
    /// Opens the room's Server-Sent Events stream, reconnecting after network drops (1 s, backing
    /// off to 8 s). It finishes after `together.closed`, after a 403 / 404 refusal (`.refused`), or
    /// when the consuming task is cancelled. A reconnect may miss snapshots; the session's heartbeat
    /// ack (`seq`) spots that and refetches the room.
    nonisolated func togetherEvents(roomID: String) -> AsyncStream<TogetherStreamEvent> {
        AsyncStream { continuation in
            let task = Task {
                let config = URLSessionConfiguration.default
                config.httpCookieStorage = nil
                config.httpShouldSetCookies = false
                config.requestCachePolicy = .reloadIgnoringLocalCacheData
                // Keepalives arrive every 25 s; a silent 60 s means the connection is gone.
                config.timeoutIntervalForRequest = 60
                config.timeoutIntervalForResource = .greatestFiniteMagnitude
                let streamSession = URLSession(
                    configuration: config,
                    delegate: OriginScopedRedirectDelegate(),
                    delegateQueue: nil
                )
                defer { streamSession.invalidateAndCancel() }
                let decoder = LuneDateCoding.makeDecoder()

                var backoffSeconds: Double = 1
                var forceRefresh = false
                var finished = false

                while !Task.isCancelled && !finished {
                    do {
                        let request = try await self.makeTogetherEventsRequest(roomID: roomID, forceRefresh: forceRefresh)
                        let (bytes, response) = try await streamSession.bytes(for: request)
                        guard let http = response as? HTTPURLResponse else {
                            throw URLError(.badServerResponse)
                        }
                        if await Self.isAirlockDeviceRevoked(status: http.statusCode, bytes: bytes) {
                            await self.noteAirlockDeviceRevoked(token: request.value(forHTTPHeaderField: AirlockHeader.gateToken))
                            continuation.yield(.refused(status: http.statusCode))
                            break
                        }
                        if http.statusCode == 401 && !forceRefresh {
                            forceRefresh = true
                            continue
                        }
                        forceRefresh = false
                        if http.statusCode == 404 {
                            await self.noteSuspectedAirlockRejection()
                        }
                        if http.statusCode == 403 || http.statusCode == 404 || http.statusCode == 401 {
                            continuation.yield(.refused(status: http.statusCode))
                            break
                        }
                        guard (200 ..< 300).contains(http.statusCode) else {
                            throw URLError(.badServerResponse)
                        }

                        backoffSeconds = 1
                        continuation.yield(.connected)
                        var parser = SSEMessageParser()
                        // `bytes.lines` drops blank lines, which delimit SSE messages; split by hand.
                        var lineBuffer: [UInt8] = []
                        lineBuffer.reserveCapacity(1024)
                        for try await byte in bytes {
                            if Task.isCancelled { break }
                            if byte == 0x0D { continue }
                            guard byte == 0x0A else {
                                lineBuffer.append(byte)
                                continue
                            }
                            let line = String(decoding: lineBuffer, as: UTF8.self)
                            lineBuffer.removeAll(keepingCapacity: true)
                            guard let message = parser.feed(line),
                                  let event = TogetherStreamEvent.decode(message, decoder: decoder) else { continue }
                            continuation.yield(event)
                            if case .closed = event {
                                finished = true
                                break
                            }
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        if Task.isCancelled { break }
                    }

                    guard !Task.isCancelled, !finished else { break }
                    try? await Task.sleep(for: .seconds(backoffSeconds))
                    backoffSeconds = min(backoffSeconds * 2, 8)
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    internal func makeTogetherEventsRequest(roomID: String, forceRefresh: Bool) async throws -> URLRequest {
        let segment = roomID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? roomID
        guard let url = URL(string: baseURL.absoluteString + "/api/v1/together/\(segment)/events") else {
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
