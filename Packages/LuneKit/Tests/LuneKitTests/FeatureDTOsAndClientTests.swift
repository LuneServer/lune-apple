import Foundation
import Testing
@testable import LuneKit

private final class FeatureMockURLProtocol: URLProtocol, @unchecked Sendable {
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

private func requestBodyData(_ request: URLRequest) -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else {
        return Data()
    }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

private func makeFeatureMockSessionConfiguration() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FeatureMockURLProtocol.self]
    return config
}

@Suite("Feature DTO Decoding & Encoding")
struct FeatureDTOTests {
    @Test("SystemInfo decodes collections_enabled and defaults to false when omitted")
    func systemInfoCollectionsEnabled() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()

        let withFieldJSON = """
        {
          "brand": "Lune",
          "tagline": "Your universe. Your media.",
          "version": "0.8.0",
          "edge_mode": "local",
          "setup_required": false,
          "requests_enabled": true,
          "collections_enabled": true,
          "auth_methods": ["password", "device_code"]
        }
        """
        let withField = try decoder.decode(SystemInfo.self, from: Data(withFieldJSON.utf8))
        #expect(withField.collectionsEnabled == true)
        let roundTrip = try decoder.decode(SystemInfo.self, from: try encoder.encode(withField))
        #expect(roundTrip == withField)

        let legacyJSON = """
        {
          "brand": "Lune",
          "tagline": "Your universe. Your media.",
          "version": "0.7.8",
          "edge_mode": "local",
          "setup_required": false,
          "requests_enabled": false,
          "auth_methods": ["password"]
        }
        """
        let legacy = try decoder.decode(SystemInfo.self, from: Data(legacyJSON.utf8))
        #expect(legacy.collectionsEnabled == false)
    }

    @Test("MediaItemSummaryDTO and MediaItemDetailDTO decode versions and collections with backward-compatible defaults")
    func mediaVersionsAndCollections() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()

        let fullDetailJSON = """
        {
          "id": "mov-4k",
          "library_id": "lib-movies",
          "kind": "movie",
          "title": "Dune",
          "year": 2021,
          "edition": "IMAX",
          "version_label": "4K Dolby Vision · HEVC · 48.2 Mbps",
          "version_count": 2,
          "container": "mkv",
          "duration_ms": 9300000,
          "video_codec": "hevc",
          "video_width": 3840,
          "video_height": 2160,
          "video_hdr": "dolby_vision",
          "created_at": "2026-11-26T20:24:41Z",
          "versions": [
            {
              "id": "mov-4k",
              "edition": "IMAX",
              "version_label": "4K Dolby Vision · HEVC · 48.2 Mbps",
              "container": "mkv",
              "video_codec": "hevc",
              "video_width": 3840,
              "video_height": 2160,
              "video_hdr": "dolby_vision",
              "audio_codec": "truehd",
              "audio_channels": 8,
              "bitrate": 48200000,
              "file_size": 56000000000,
              "duration_ms": 9300000
            },
            {
              "id": "mov-1080p",
              "version_label": "1080p · H.264 · 12.0 Mbps",
              "container": "mp4",
              "video_codec": "h264",
              "video_width": 1920,
              "video_height": 1080
            }
          ],
          "collections": [
            {
              "id": "col-dune",
              "name": "Dune Collection",
              "poster_url": "/api/v1/collections/col-dune/artwork/poster?v=abc",
              "item_count": 2
            }
          ]
        }
        """

        let detail = try decoder.decode(MediaItemDetailDTO.self, from: Data(fullDetailJSON.utf8))
        #expect(detail.edition == "IMAX")
        #expect(detail.versionLabel == "4K Dolby Vision · HEVC · 48.2 Mbps")
        #expect(detail.versionCount == 2)
        #expect(detail.versions.count == 2)
        #expect(detail.versions[0].id == "mov-4k")
        #expect(detail.versions[0].edition == "IMAX")
        #expect(detail.versions[0].audioChannels == 8)
        #expect(detail.versions[1].edition == nil)
        #expect(detail.versions[1].bitrate == nil)
        #expect(detail.collections.count == 1)
        #expect(detail.collections[0].id == "col-dune")
        #expect(detail.collections[0].itemCount == 2)

        let summary = detail.summary
        #expect(summary.edition == "IMAX")
        #expect(summary.versionLabel == "4K Dolby Vision · HEVC · 48.2 Mbps")
        #expect(summary.versionCount == 2)

        let reencoded = try decoder.decode(MediaItemDetailDTO.self, from: try encoder.encode(detail))
        #expect(reencoded == detail)

        // Legacy server omitting edition, version_label, version_count, versions, collections
        let legacyDetailJSON = """
        {
          "id": "mov-old",
          "library_id": "lib-movies",
          "kind": "movie",
          "title": "Arrival",
          "duration_ms": 6960000,
          "created_at": "2026-11-26T20:24:41Z"
        }
        """
        let legacyDetail = try decoder.decode(MediaItemDetailDTO.self, from: Data(legacyDetailJSON.utf8))
        #expect(legacyDetail.edition == nil)
        #expect(legacyDetail.versionLabel == nil)
        #expect(legacyDetail.versionCount == nil)
        #expect(legacyDetail.versions.isEmpty)
        #expect(legacyDetail.collections.isEmpty)

        let legacySummary = try decoder.decode(MediaItemSummaryDTO.self, from: Data(legacyDetailJSON.utf8))
        #expect(legacySummary.edition == nil)
        #expect(legacySummary.versionLabel == nil)
        #expect(legacySummary.versionCount == nil)
    }

    @Test("CollectionDTO and CollectionDetailDTO decode full and minimal payloads")
    func collectionDTOs() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()

        let listJSON = """
        {
          "collections": [
            {
              "id": "col-1",
              "name": "The Lord of the Rings Collection",
              "sort_name": "Lord of the Rings Collection",
              "overview": "Middle-earth trilogy.",
              "poster_url": "/api/v1/collections/col-1/artwork/poster?v=1",
              "backdrop_url": "/api/v1/collections/col-1/artwork/backdrop?v=1",
              "tmdb_collection_id": 119,
              "source": "tmdb",
              "item_count": 3,
              "created_at": "2026-11-26T20:24:41Z",
              "updated_at": "2026-11-26T20:25:00Z"
            }
          ],
          "total": 1,
          "limit": 50,
          "offset": 0
        }
        """
        let list = try decoder.decode(ListCollectionsResponse.self, from: Data(listJSON.utf8))
        #expect(list.total == 1)
        #expect(list.collections.count == 1)
        #expect(list.collections[0].tmdbCollectionID == 119)
        #expect(list.collections[0].source == "tmdb")
        #expect(list.collections[0].itemCount == 3)

        let detailJSON = """
        {
          "id": "col-1",
          "name": "The Lord of the Rings Collection",
          "source": "tmdb",
          "item_count": 1,
          "created_at": "2026-11-26T20:24:41Z",
          "updated_at": "2026-11-26T20:25:00Z",
          "items": [
            {
              "id": "mov-fotr",
              "library_id": "lib-movies",
              "kind": "movie",
              "title": "The Fellowship of the Ring",
              "year": 2001,
              "edition": "Extended Edition",
              "version_count": 2,
              "duration_ms": 13680000,
              "created_at": "2026-11-26T20:24:41Z"
            }
          ]
        }
        """
        let detail = try decoder.decode(CollectionDetailDTO.self, from: Data(detailJSON.utf8))
        #expect(detail.items.count == 1)
        #expect(detail.items[0].edition == "Extended Edition")
        #expect(detail.collection.id == "col-1")

        let roundTrip = try decoder.decode(CollectionDetailDTO.self, from: try encoder.encode(detail))
        #expect(roundTrip == detail)

        // Minimal collection payload with omitted optional fields
        let minimalJSON = #"{"id":"col-min","name":"Favorites"}"#
        let minimal = try decoder.decode(CollectionDetailDTO.self, from: Data(minimalJSON.utf8))
        #expect(minimal.source == "manual")
        #expect(minimal.itemCount == 0)
        #expect(minimal.items.isEmpty)
        #expect(minimal.createdAt == nil)
    }

    @Test("UserDTO, UserProfileDTO, ProfileSummaryDTO, and SwitchProfileRequest decode and encode with defaults")
    func profileAndUserDTOs() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()

        let fullUserJSON = """
        {
          "id": "u-kids",
          "username": "sam",
          "display_name": "Sam",
          "role": "member",
          "avatar_url": "/api/v1/users/u-kids/avatar",
          "all_libraries": false,
          "can_request": false,
          "auto_approve_requests": false,
          "totp_enabled": false,
          "totp_required": false,
          "max_content_rating": "PG",
          "is_kids": true,
          "has_pin": true,
          "is_managed": true,
          "household_visible": true,
          "preferences": {}
        }
        """
        let user = try decoder.decode(UserDTO.self, from: Data(fullUserJSON.utf8))
        #expect(user.maxContentRating == "PG")
        #expect(user.isKids == true)
        #expect(user.hasPin == true)
        #expect(user.isManaged == true)
        #expect(user.householdVisible == true)

        // Legacy user JSON omitting new profile fields
        let legacyUserJSON = """
        {
          "id": "u-legacy",
          "username": "dan",
          "display_name": "Dan",
          "role": "admin",
          "all_libraries": true,
          "can_request": true,
          "auto_approve_requests": true,
          "totp_enabled": false,
          "totp_required": false,
          "preferences": {}
        }
        """
        let legacyUser = try decoder.decode(UserDTO.self, from: Data(legacyUserJSON.utf8))
        #expect(legacyUser.maxContentRating == nil)
        #expect(legacyUser.isKids == false)
        #expect(legacyUser.hasPin == false)
        #expect(legacyUser.isManaged == false)
        #expect(legacyUser.householdVisible == false)

        let fullUserProfileJSON = """
        {
          "id": "u-kids",
          "username": "sam",
          "display_name": "Sam",
          "role": "member",
          "all_libraries": false,
          "can_request": false,
          "auto_approve_requests": false,
          "totp_enabled": false,
          "totp_required": false,
          "max_content_rating": "PG",
          "is_kids": true,
          "has_pin": true,
          "is_managed": true,
          "household_visible": true,
          "library_ids": ["lib-1"],
          "preferences": {},
          "active_sessions": 1,
          "created_at": "2026-12-01T12:00:00Z",
          "updated_at": "2026-12-01T12:00:00Z"
        }
        """
        let userProfile = try decoder.decode(UserProfileDTO.self, from: Data(fullUserProfileJSON.utf8))
        #expect(userProfile.isManaged == true)
        #expect(userProfile.asUserDTO.isManaged == true)

        let legacyUserProfileJSON = """
        {
          "id": "u-legacy",
          "username": "dan",
          "display_name": "Dan",
          "role": "admin",
          "created_at": "2026-12-01T12:00:00Z",
          "updated_at": "2026-12-01T12:00:00Z"
        }
        """
        let legacyUserProfile = try decoder.decode(UserProfileDTO.self, from: Data(legacyUserProfileJSON.utf8))
        #expect(legacyUserProfile.isManaged == false)
        #expect(legacyUserProfile.asUserDTO.isManaged == false)

        let profileJSON = """
        {
          "id": "u-kids",
          "display_name": "Sam",
          "is_kids": true,
          "has_pin": true,
          "is_managed": true,
          "max_content_rating": "PG",
          "current": false
        }
        """
        let profile = try decoder.decode(ProfileSummaryDTO.self, from: Data(profileJSON.utf8))
        #expect(profile.id == "u-kids")
        #expect(profile.isKids == true)
        #expect(profile.hasPin == true)
        #expect(profile.isManaged == true)
        #expect(profile.maxContentRating == "PG")
        #expect(profile.current == false)

        let legacyProfileJSON = """
        {
          "id": "u-owner",
          "display_name": "Dan",
          "current": true
        }
        """
        let legacyProfile = try decoder.decode(ProfileSummaryDTO.self, from: Data(legacyProfileJSON.utf8))
        #expect(legacyProfile.isManaged == false)

        let createReq = CreateProfileRequest(
            displayName: "Sam",
            isKids: true,
            maxContentRating: "PG",
            pin: "1234",
            allLibraries: false,
            libraryIDs: ["lib-1"]
        )
        let encodedCreate = try encoder.encode(createReq)
        let decodedCreate = try decoder.decode(CreateProfileRequest.self, from: encodedCreate)
        #expect(decodedCreate == createReq)
        let createJSONObj = try JSONSerialization.jsonObject(with: encodedCreate) as? [String: Any]
        #expect(createJSONObj?["display_name"] as? String == "Sam")
        #expect(createJSONObj?["is_kids"] as? Bool == true)
        #expect(createJSONObj?["max_content_rating"] as? String == "PG")
        #expect(createJSONObj?["pin"] as? String == "1234")
        #expect(createJSONObj?["all_libraries"] as? Bool == false)
        #expect(createJSONObj?["library_ids"] as? [String] == ["lib-1"])

        let updateReq = UpdateProfileRequest(
            displayName: "Sammy",
            isKids: false,
            maxContentRating: "PG-13",
            pin: "",
            allLibraries: true,
            libraryIDs: []
        )
        let encodedUpdate = try encoder.encode(updateReq)
        let decodedUpdate = try decoder.decode(UpdateProfileRequest.self, from: encodedUpdate)
        #expect(decodedUpdate == updateReq)
        let updateJSONObj = try JSONSerialization.jsonObject(with: encodedUpdate) as? [String: Any]
        #expect(updateJSONObj?["display_name"] as? String == "Sammy")
        #expect(updateJSONObj?["is_kids"] as? Bool == false)
        #expect(updateJSONObj?["max_content_rating"] as? String == "PG-13")
        #expect(updateJSONObj?["pin"] as? String == "")
        #expect(updateJSONObj?["all_libraries"] as? Bool == true)
        #expect(updateJSONObj?["library_ids"] as? [String] == [])

        let switchReq = SwitchProfileRequest(profileID: "u-kids", pin: "1234", clientKind: "app", clientName: "Living Room TV")
        let encodedSwitch = try encoder.encode(switchReq)
        let decodedSwitch = try decoder.decode(SwitchProfileRequest.self, from: encodedSwitch)
        #expect(decodedSwitch == switchReq)
        let switchJSONObj = try JSONSerialization.jsonObject(with: encodedSwitch) as? [String: Any]
        #expect(switchJSONObj?["profile_id"] as? String == "u-kids")
        #expect(switchJSONObj?["pin"] as? String == "1234")
        #expect(switchJSONObj?["client_kind"] as? String == "app")
        #expect(switchJSONObj?["client_name"] as? String == "Living Room TV")

        let setPINReq = SetPINRequest(pin: "4321", currentPassword: "secret", currentPIN: "1234")
        let encodedPIN = try encoder.encode(setPINReq)
        let pinJSONObj = try JSONSerialization.jsonObject(with: encodedPIN) as? [String: Any]
        #expect(pinJSONObj?["pin"] as? String == "4321")
        #expect(pinJSONObj?["current_password"] as? String == "secret")
        #expect(pinJSONObj?["current_pin"] as? String == "1234")
    }

    @Test("Watch-state export and import DTOs round-trip cleanly")
    func watchStateDTOs() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()

        let exportJSON = """
        {
          "version": 1,
          "exported_at": "2026-12-01T12:00:00Z",
          "server_version": "0.8.0",
          "username": "dan",
          "items": [
            {
              "kind": "movie",
              "title": "Dune",
              "year": 2021,
              "tmdb_id": "438631",
              "position_ms": 1200000,
              "duration_ms": 9300000,
              "completed": false,
              "play_count": 1,
              "is_favorite": true,
              "in_watchlist": false
            }
          ]
        }
        """
        let exported = try decoder.decode(WatchStateExport.self, from: Data(exportJSON.utf8))
        #expect(exported.version == 1)
        #expect(exported.items.count == 1)
        #expect(exported.items[0].tmdbID == "438631")
        #expect(exported.items[0].isFavorite == true)

        let roundTrip = try decoder.decode(WatchStateExport.self, from: try encoder.encode(exported))
        #expect(roundTrip == exported)

        let resultJSON = """
        {
          "source": "json",
          "dry_run": true,
          "overwrite": false,
          "total_source_items": 1,
          "matched": 1,
          "unmatched": 0,
          "applied": 1,
          "skipped": 0,
          "progress_updated": 1,
          "favorites_added": 1,
          "watchlist_added": 0,
          "details": [
            {
              "kind": "movie",
              "title": "Dune",
              "year": 2021,
              "status": "would_apply",
              "matched_item_id": "mov-4k",
              "matched_title": "Dune",
              "matched_by": "tmdb_id"
            }
          ]
        }
        """
        let result = try decoder.decode(ImportWatchStateResult.self, from: Data(resultJSON.utf8))
        #expect(result.dryRun == true)
        #expect(result.matched == 1)
        #expect(result.details.count == 1)
        #expect(result.details[0].matchedBy == "tmdb_id")
        #expect(result.detailsTruncated == false)
    }

    @Test("LuneAPIError parses X-Lune-PIN-Required header as .pinRequired")
    func pinRequiredError() {
        let url = URL(string: "https://lune.example.com/api/v1/profiles/switch")!
        let resp = HTTPURLResponse(
            url: url,
            statusCode: 401,
            httpVersion: "HTTP/1.1",
            headerFields: ["X-Lune-PIN-Required": "true"]
        )!
        let body = Data(#"{"status":401,"title":"Unauthorized","detail":"profile PIN required"}"#.utf8)
        let err = LuneAPIError.from(response: resp, data: body)
        #expect(err.isPINRequired == true)
        #expect(err.httpStatus == 401)
        #expect(err.errorDescription == "Type this profile’s PIN.")
    }
}

@Suite("LuneClient Feature Endpoints", .serialized)
struct LuneClientFeatureTests {
    private func makeAuthenticatedClient() async -> (LuneClient, InMemoryTokenStore) {
        let baseURL = URL(string: "https://lune.test")!
        let store = InMemoryTokenStore(
            credentials: StoredCredentials(
                serverURL: baseURL,
                sessionID: "sess-1",
                accessToken: "token-1",
                refreshToken: "refresh-1",
                expiresAt: Date().addingTimeInterval(3600)
            )
        )
        let client = LuneClient(
            baseURL: baseURL,
            tokenStore: store,
            sessionConfiguration: makeFeatureMockSessionConfiguration()
        )
        _ = await client.loadStoredCredentials()
        return (client, store)
    }

    @Test("listCollections and getCollection call expected routes and decode responses")
    func collectionsEndpoints() async throws {
        let (client, _) = await makeAuthenticatedClient()

        FeatureMockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/api/v1/collections" {
                let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let q = components?.queryItems?.first(where: { $0.name == "q" })?.value
                #expect(q == "dune")
                let body = """
                {
                  "collections": [
                    {"id": "col-dune", "name": "Dune Collection", "source": "tmdb", "item_count": 2, "created_at": "2026-11-26T20:24:41Z", "updated_at": "2026-11-26T20:24:41Z"}
                  ],
                  "total": 1,
                  "limit": 20,
                  "offset": 0
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/collections/col-dune" {
                let body = """
                {
                  "id": "col-dune",
                  "name": "Dune Collection",
                  "source": "tmdb",
                  "item_count": 1,
                  "created_at": "2026-11-26T20:24:41Z",
                  "updated_at": "2026-11-26T20:24:41Z",
                  "items": [
                    {"id": "mov-1", "library_id": "lib-1", "kind": "movie", "title": "Dune", "duration_ms": 9300000, "created_at": "2026-11-26T20:24:41Z"}
                  ]
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let listed = try await client.listCollections(query: "dune", limit: 20, offset: 0)
        #expect(listed.collections.count == 1)
        #expect(listed.collections[0].id == "col-dune")

        let detail = try await client.getCollection(id: "col-dune")
        #expect(detail.items.count == 1)
        #expect(detail.items[0].title == "Dune")
    }

    @Test("approveDevice posts the user code with Bearer auth and decodes approval")
    func approveDeviceEndpoint() async throws {
        let (client, _) = await makeAuthenticatedClient()

        FeatureMockURLProtocol.handler = { request in
            let url = request.url!
            #expect(url.path == "/api/v1/auth/device/approve")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            let json = try JSONSerialization.jsonObject(with: requestBodyData(request)) as? [String: Any]
            #expect(json?["user_code"] as? String == "ABCD-1234")
            let body = #"{"approved": true}"#
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }

        let response = try await client.approveDevice(userCode: "ABCD-1234")
        #expect(response.approved)
    }

    @Test("listProfiles, switchProfile, PIN challenge, and setPin work as expected")
    func profilesEndpoints() async throws {
        let (client, store) = await makeAuthenticatedClient()

        FeatureMockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/api/v1/profiles", request.httpMethod == "GET" {
                let body = """
                {
                  "profiles": [
                    {"id": "u-1", "display_name": "Dan", "is_kids": false, "has_pin": true, "current": true},
                    {"id": "u-2", "display_name": "Sam", "is_kids": true, "has_pin": true, "max_content_rating": "PG", "current": false}
                  ]
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/profiles/switch", request.httpMethod == "POST" {
                let bodyData = requestBodyData(request)
                let obj = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                if obj["pin"] as? String != "1234" {
                    let resp = HTTPURLResponse(
                        url: url,
                        statusCode: 401,
                        httpVersion: nil,
                        headerFields: ["X-Lune-PIN-Required": "true"]
                    )!
                    return (resp, Data(#"{"status":401,"detail":"profile PIN required"}"#.utf8))
                }
                let body = """
                {
                  "user": {
                    "id": "u-2",
                    "username": "sam",
                    "display_name": "Sam",
                    "role": "member",
                    "all_libraries": false,
                    "can_request": false,
                    "auto_approve_requests": false,
                    "totp_enabled": false,
                    "totp_required": false,
                    "max_content_rating": "PG",
                    "is_kids": true,
                    "has_pin": true,
                    "household_visible": true,
                    "preferences": {}
                  },
                  "session_id": "sess-2",
                  "access_token": "token-sam",
                  "refresh_token": "refresh-sam",
                  "expires_at": "2099-01-01T00:00:00Z"
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/users/me/pin", request.httpMethod == "PUT" {
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(#"{"has_pin":true}"#.utf8))
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let profiles = try await client.listProfiles()
        #expect(profiles.count == 2)
        #expect(profiles[1].isKids == true)

        // Missing PIN returns .pinRequired without triggering token refresh
        do {
            _ = try await client.switchProfile(profileID: "u-2")
            Issue.record("Expected .pinRequired error")
        } catch let error as LuneAPIError {
            #expect(error.isPINRequired == true)
        }

        // Valid PIN switches profile and rotates stored credentials
        let switched = try await client.switchProfile(profileID: "u-2", pin: "1234", clientName: "Apple TV")
        #expect(switched.user.id == "u-2")
        #expect(switched.user.isKids == true)
        let creds = await store.load()
        #expect(creds?.accessToken == "token-sam")
        #expect(creds?.sessionID == "sess-2")

        let pinResp = try await client.setPin(pin: "5678", currentPIN: "1234")
        #expect(pinResp.hasPin == true)
    }

    @Test("Owner approval challenges decode switch_requires, send password, and never refresh tokens")
    func ownerApprovalChallenge() async throws {
        let (client, store) = await makeAuthenticatedClient()
        let refreshCalls = FeatureCounter()

        FeatureMockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/api/v1/auth/refresh" {
                refreshCalls.increment()
                return (HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!, Data())
            }
            if url.path == "/api/v1/profiles", request.httpMethod == "GET" {
                let body = """
                {
                  "profiles": [
                    {"id": "owner", "display_name": "Dan", "is_kids": false, "has_pin": false, "current": false, "switch_requires": "owner_password"},
                    {"id": "teen", "display_name": "Teen", "is_kids": false, "has_pin": false, "current": false, "switch_requires": "owner_pin"},
                    {"id": "kid", "display_name": "Kid", "is_kids": true, "has_pin": false, "current": true},
                    {"id": "future", "display_name": "Future", "is_kids": false, "has_pin": false, "current": false, "switch_requires": "retina_scan"}
                  ]
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/profiles/switch", request.httpMethod == "POST" {
                let obj = (try? JSONSerialization.jsonObject(with: requestBodyData(request)) as? [String: Any]) ?? [:]
                guard let password = obj["password"] as? String else {
                    let resp = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: [
                        "X-Lune-Profile-Auth-Error": "owner_password_required",
                        "X-Lune-Owner-Auth-Required": "password"
                    ])!
                    return (resp, Data(#"{"status":401,"detail":"household owner password required"}"#.utf8))
                }
                if password != "owner-secret" {
                    // No "pin" anywhere in the body: the header alone must stop a token refresh.
                    let resp = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: [
                        "X-Lune-Profile-Auth-Error": "invalid_owner_password"
                    ])!
                    return (resp, Data(#"{"status":401,"detail":"invalid household owner password"}"#.utf8))
                }
                let body = """
                {
                  "user": {"id": "owner", "username": "dan", "display_name": "Dan", "role": "admin",
                           "all_libraries": true, "can_request": true, "auto_approve_requests": true,
                           "totp_enabled": false, "totp_required": false, "is_kids": false, "has_pin": false,
                           "household_visible": true, "preferences": {}},
                  "session_id": "sess-owner",
                  "access_token": "token-owner",
                  "refresh_token": "refresh-owner",
                  "expires_at": "2099-01-01T00:00:00Z"
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let profiles = try await client.listProfiles()
        #expect(profiles.map(\.effectiveSwitchRequirement) == [.ownerPassword, .ownerPIN, nil, nil])

        do {
            _ = try await client.switchProfile(profileID: "owner")
            Issue.record("Expected an owner password challenge")
        } catch let error as LuneAPIError {
            #expect(error.profileAuthChallenge == .ownerPasswordRequired)
            #expect(error.profileAuthChallenge?.switchRequirement == .ownerPassword)
            #expect(error.isPINRequired == false)
        }

        do {
            _ = try await client.switchProfile(profileID: "owner", password: "wrong")
            Issue.record("Expected an invalid owner password error")
        } catch let error as LuneAPIError {
            #expect(error.profileAuthChallenge == .invalidOwnerPassword)
        }
        #expect(refreshCalls.value == 0)

        let switched = try await client.switchProfile(profileID: "owner", password: "owner-secret")
        #expect(switched.user.id == "owner")
        #expect(await store.load()?.accessToken == "token-owner")
    }

    @Test("createProfile, updateProfile, and deleteProfile hit expected endpoints")
    func managedProfileCRUD() async throws {
        let (client, _) = await makeAuthenticatedClient()

        FeatureMockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/api/v1/profiles", request.httpMethod == "POST" {
                let bodyData = requestBodyData(request)
                let obj = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                #expect(obj["display_name"] as? String == "Sam")
                #expect(obj["is_kids"] as? Bool == true)
                #expect(obj["max_content_rating"] as? String == "PG")
                let body = """
                {
                  "id": "u-managed-1",
                  "display_name": "Sam",
                  "is_kids": true,
                  "has_pin": true,
                  "is_managed": true,
                  "max_content_rating": "PG",
                  "current": false
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/profiles/u-managed-1", request.httpMethod == "PATCH" {
                let bodyData = requestBodyData(request)
                let obj = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                #expect(obj["display_name"] as? String == "Sammy")
                #expect(obj["max_content_rating"] as? String == "PG-13")
                let body = """
                {
                  "id": "u-managed-1",
                  "display_name": "Sammy",
                  "is_kids": true,
                  "has_pin": false,
                  "is_managed": true,
                  "max_content_rating": "PG-13",
                  "current": false
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/profiles/u-managed-1", request.httpMethod == "DELETE" {
                return (HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!, Data())
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let created = try await client.createProfile(
            CreateProfileRequest(displayName: "Sam", isKids: true, maxContentRating: "PG", pin: "1234")
        )
        #expect(created.id == "u-managed-1")
        #expect(created.isManaged == true)
        #expect(created.hasPin == true)

        let updated = try await client.updateProfile(
            id: "u-managed-1",
            UpdateProfileRequest(displayName: "Sammy", maxContentRating: "PG-13", pin: "")
        )
        #expect(updated.displayName == "Sammy")
        #expect(updated.maxContentRating == "PG-13")
        #expect(updated.hasPin == false)
        #expect(updated.isManaged == true)

        try await client.deleteProfile(id: "u-managed-1")
    }

    @Test("exportWatchState and importWatchState hit expected endpoints")
    func watchStateEndpoints() async throws {
        let (client, _) = await makeAuthenticatedClient()

        FeatureMockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/api/v1/users/me/watch-state/export", request.httpMethod == "GET" {
                let body = """
                {
                  "version": 1,
                  "exported_at": "2026-12-01T12:00:00Z",
                  "username": "dan",
                  "items": []
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/users/me/import/watch-state", request.httpMethod == "POST" {
                let body = """
                {
                  "source": "json",
                  "dry_run": true,
                  "overwrite": false,
                  "total_source_items": 0,
                  "matched": 0,
                  "unmatched": 0,
                  "applied": 0,
                  "skipped": 0,
                  "progress_updated": 0,
                  "favorites_added": 0,
                  "watchlist_added": 0,
                  "details": []
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let exported = try await client.exportWatchState()
        #expect(exported.version == 1)
        #expect(exported.username == "dan")

        let imported = try await client.importWatchState(
            ImportWatchStateRequest(source: "json", data: exported, dryRun: true)
        )
        #expect(imported.source == "json")
        #expect(imported.dryRun == true)
    }

    @Test("avatar_icon decodes on user/profile DTOs, encodes on requests, and updates AuthSession live")
    @MainActor
    func avatarIconDTOsAndSessionUpdate() async throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()

        let userJSON = """
        {
          "id": "u-icon",
          "username": "dan",
          "display_name": "Dan",
          "role": "admin",
          "avatar_icon": "lunar_horizon",
          "all_libraries": true,
          "can_request": true,
          "auto_approve_requests": true,
          "totp_enabled": false,
          "totp_required": false,
          "preferences": {}
        }
        """
        let decodedUser = try decoder.decode(UserDTO.self, from: Data(userJSON.utf8))
        #expect(decodedUser.avatarIcon == "lunar_horizon")

        let profileJSON = """
        {
          "id": "u-icon",
          "username": "dan",
          "display_name": "Dan",
          "role": "admin",
          "avatar_icon": "aurora",
          "created_at": "2026-12-01T12:00:00Z",
          "updated_at": "2026-12-01T12:00:00Z"
        }
        """
        let decodedProfile = try decoder.decode(UserProfileDTO.self, from: Data(profileJSON.utf8))
        #expect(decodedProfile.avatarIcon == "aurora")
        #expect(decodedProfile.asUserDTO.avatarIcon == "aurora")

        let summaryJSON = """
        {
          "id": "u-icon",
          "display_name": "Dan",
          "avatar_icon": "saturn",
          "current": true
        }
        """
        let decodedSummary = try decoder.decode(ProfileSummaryDTO.self, from: Data(summaryJSON.utf8))
        #expect(decodedSummary.avatarIcon == "saturn")

        let selfReq = UpdateSelfProfileRequest(avatarIcon: "cosmic_cat")
        let selfObj = try JSONSerialization.jsonObject(with: try encoder.encode(selfReq)) as? [String: Any]
        #expect(selfObj?["avatar_icon"] as? String == "cosmic_cat")

        let createReq = CreateProfileRequest(displayName: "Sam", avatarIcon: "starlight_fox", isKids: true)
        let createObj = try JSONSerialization.jsonObject(with: try encoder.encode(createReq)) as? [String: Any]
        #expect(createObj?["avatar_icon"] as? String == "starlight_fox")

        let updateReq = UpdateProfileRequest(avatarIcon: "")
        let updateObj = try JSONSerialization.jsonObject(with: try encoder.encode(updateReq)) as? [String: Any]
        #expect(updateObj?["avatar_icon"] as? String == "")

        let (client, store) = await makeAuthenticatedClient()
        let session = AuthSession(client: client, tokenStore: store)

        FeatureMockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/api/v1/auth/me", request.httpMethod == "GET" {
                let body = """
                {
                  "user": {
                    "id": "u-1",
                    "username": "dan",
                    "display_name": "Dan",
                    "role": "admin",
                    "avatar_icon": "lunar_horizon",
                    "all_libraries": true,
                    "can_request": true,
                    "auto_approve_requests": true,
                    "totp_enabled": false,
                    "totp_required": false,
                    "preferences": {}
                  },
                  "session": {
                    "id": "sess-1",
                    "client_name": "Apple TV",
                    "client_kind": "app",
                    "ip_address": "127.0.0.1",
                    "expires_at": "2027-01-01T00:00:00Z",
                    "last_seen_at": "2026-12-01T12:00:00Z",
                    "current": true
                  }
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            if url.path == "/api/v1/users/me", request.httpMethod == "PATCH" {
                let bodyData = requestBodyData(request)
                let obj = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                let icon = obj["avatar_icon"] as? String ?? ""
                let iconField = icon.isEmpty ? "" : "\"avatar_icon\": \"\(icon)\","
                let body = """
                {
                  "id": "u-1",
                  "username": "dan",
                  "display_name": "Dan",
                  "role": "admin",
                  \(iconField)
                  "all_libraries": true,
                  "can_request": true,
                  "auto_approve_requests": true,
                  "totp_enabled": false,
                  "totp_required": false,
                  "library_ids": [],
                  "preferences": {},
                  "active_sessions": 1,
                  "created_at": "2026-12-01T12:00:00Z",
                  "updated_at": "2026-12-01T12:05:00Z"
                }
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        try await session.refreshUser()
        #expect(session.currentUser?.avatarIcon == "lunar_horizon")
        if case let .signedIn(user) = session.state {
            #expect(user.avatarIcon == "lunar_horizon")
        } else {
            Issue.record("Expected signedIn state after refreshUser")
        }

        let updated = try await session.updateAvatarIcon("cosmic_cat")
        #expect(updated.avatarIcon == "cosmic_cat")
        #expect(session.currentUser?.avatarIcon == "cosmic_cat")
        if case let .signedIn(user) = session.state {
            #expect(user.avatarIcon == "cosmic_cat")
        } else {
            Issue.record("Expected signedIn state after updateAvatarIcon")
        }

        let reset = try await session.updateAvatarIcon("")
        #expect(reset.avatarIcon == nil)
        #expect(session.currentUser?.avatarIcon == nil)
    }
}

/// Thread-safe call counter for mock URL handlers.
final class FeatureCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
