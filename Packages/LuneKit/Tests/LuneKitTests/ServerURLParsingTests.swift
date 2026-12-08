import Foundation
import Testing
@testable import LuneKit

@Suite("Server address parsing")
struct ServerURLParsingTests {
    @Test("LAN addresses without a scheme default to http", arguments: [
        ("192.168.1.20:5863", "http://192.168.1.20:5863"),
        ("127.0.0.1:5899", "http://127.0.0.1:5899"),
        ("localhost:5863", "http://localhost:5863"),
        ("nas.local:5863", "http://nas.local:5863"),
        ("media-box:5863", "http://media-box:5863"),
        ("[fd00::12]:5863", "http://[fd00::12]:5863"),
    ])
    func lanDefaultsToHTTP(input: String, expected: String) throws {
        #expect(try LuneClient.parseServerURL(input).absoluteString == expected)
    }

    @Test("Domains and Tailscale names without a scheme default to https", arguments: [
        ("lune.example.com", "https://lune.example.com"),
        ("lune.tail1234.ts.net", "https://lune.tail1234.ts.net"),
        ("media-box", "https://media-box"),
    ])
    func domainsDefaultToHTTPS(input: String, expected: String) throws {
        #expect(try LuneClient.parseServerURL(input).absoluteString == expected)
    }

    @Test("An explicit scheme is kept")
    func explicitScheme() throws {
        #expect(try LuneClient.parseServerURL("https://192.168.1.20:5863/").absoluteString == "https://192.168.1.20:5863")
        #expect(try LuneClient.parseServerURL("http://lune.example.com").absoluteString == "http://lune.example.com")
    }
}
