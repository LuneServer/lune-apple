import Foundation
import Testing
@testable import LuneKit

@Suite("Transport security")
struct TransportSecurityTests {
    @Test("Same origin needs the same scheme, host and port")
    func sameOrigin() {
        let base = URL(string: "https://lune.example.com")!
        #expect(LuneClient.isSameOrigin(URL(string: "https://lune.example.com/stream/x")!, as: base))
        #expect(LuneClient.isSameOrigin(URL(string: "https://LUNE.example.com:443/a")!, as: base))
        // Same host and port 443, but cleartext: the bearer token must not go there.
        #expect(!LuneClient.isSameOrigin(URL(string: "http://lune.example.com:443/a")!, as: base))
        #expect(!LuneClient.isSameOrigin(URL(string: "https://lune.example.com:8443/a")!, as: base))
        #expect(!LuneClient.isSameOrigin(URL(string: "https://evil.example.com/a")!, as: base))

        let lan = URL(string: "http://192.168.1.20:5863")!
        #expect(LuneClient.isSameOrigin(URL(string: "http://192.168.1.20:5863/api")!, as: lan))
        #expect(!LuneClient.isSameOrigin(URL(string: "https://192.168.1.20:5863/api")!, as: lan))
    }

    @Test("Cleartext to a public address is flagged", arguments: [
        "http://lune.example.com",
        "http://lune.example.com:5863",
        "http://203.0.113.10:5863",
        "http://8.8.8.8",
        "http://[2001:db8::1]:5863",
    ])
    func cleartextPublic(_ raw: String) {
        #expect(LuneClient.isCleartextToPublicHost(URL(string: raw)!))
    }

    @Test("HTTPS and local cleartext are not flagged", arguments: [
        "https://lune.example.com",
        "https://203.0.113.10",
        "http://192.168.1.20:5863",
        "http://10.0.0.5:5863",
        "http://172.20.1.1:5863",
        "http://127.0.0.1:5863",
        "http://100.101.102.103:5863",
        "http://169.254.10.10",
        "http://localhost:5863",
        "http://nas.local:5863",
        "http://media.lan:5863",
        "http://lune.home.arpa:5863",
        "http://media-box:5863",
        "http://lune.tail1234.ts.net:5863",
        "http://[fd00::12]:5863",
        "http://[fe80::1]:5863",
        "http://[::1]:5863",
    ])
    func notFlagged(_ raw: String) {
        #expect(!LuneClient.isCleartextToPublicHost(URL(string: raw)!))
    }

    @Test("172.x outside 16-31 is public")
    func privateRangeEdges() {
        #expect(LuneClient.isCleartextToPublicHost(URL(string: "http://172.32.0.1")!))
        #expect(LuneClient.isCleartextToPublicHost(URL(string: "http://100.128.0.1")!))
    }
}

@Suite("Device approval lookup")
struct DeviceApprovalLookupTests {
    @Test("PendingDevice decodes the lookup response")
    func decodesPendingDevice() throws {
        let json = """
        {"user_code":"K7MP-4WQX","client_name":"Living Room TV","client_ip":"192.168.1.30",
         "requested_at":"2026-12-10T12:00:00.123Z","expires_at":"2026-12-10T12:15:00Z","same_network":true}
        """
        let device = try LuneDateCoding.makeDecoder().decode(PendingDevice.self, from: Data(json.utf8))
        #expect(device.userCode == "K7MP-4WQX")
        #expect(device.clientName == "Living Room TV")
        #expect(device.clientIP == "192.168.1.30")
        #expect(device.sameNetwork)
        #expect(device.expiresAt.timeIntervalSince(device.requestedAt) > 899)
    }

    @Test("device_approval_lookup defaults to false on older servers")
    func systemInfoFlag() throws {
        let base = #"{"brand":"Lune","tagline":"t","version":"1","edge_mode":"local","setup_required":false"#
        let decoder = LuneDateCoding.makeDecoder()
        let old = try decoder.decode(SystemInfo.self, from: Data((base + "}").utf8))
        #expect(!old.deviceApprovalLookup)
        let new = try decoder.decode(SystemInfo.self, from: Data((base + #","device_approval_lookup":true}"#).utf8))
        #expect(new.deviceApprovalLookup)
    }
}
