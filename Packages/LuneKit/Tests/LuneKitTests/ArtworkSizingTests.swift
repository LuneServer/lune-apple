import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import LuneKit

@Suite("Artwork Sizing & Width-Aware Caching")
struct ArtworkSizingTests {
    // MARK: - Bucket Mapping

    @Test("Maps exact bucket boundaries and rounds up to the next bucket")
    func bucketRounding() {
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 1) == 160)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 64) == 160)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 160) == 160)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 160.1) == 360)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 348) == 360)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 360) == 360)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 361) == 720)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 500) == 720)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 720) == 720)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 721) == 1280)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 920) == 1280)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 1280) == 1280)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 1281) == 1920)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 1920) == 1920)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 1921) == 2560)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 2560) == 2560)
    }

    @Test("Caps large displays (4K heroes) at 2560 rather than omitting w")
    func capsAtMaxBucket() {
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 2561) == 2560)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 3840) == 2560)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 1920, displayScale: 2) == 2560)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 1920, displayScale: 1) == 1920)
    }

    @Test("Converts point width and display scale to server buckets")
    func pointWidthAndScale() {
        // iPhone 3x poster card (116pt -> 348px -> 360)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 116, displayScale: 3) == 360)
        // iPad 2x library preview card (360pt -> 720px -> 720)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 360, displayScale: 2) == 720)
        // tvOS 4K 2x poster card (250pt -> 500px -> 720) vs 1080p 1x (250px -> 360)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 250, displayScale: 2) == 720)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 250, displayScale: 1) == 360)
        // tvOS 4K 2x backdrop card (460pt -> 920px -> 1280) vs 1080p 1x (460px -> 720)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 460, displayScale: 2) == 1280)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 460, displayScale: 1) == 720)
        // Sub-1 displayScale clamps to 1
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 250, displayScale: 0) == 360)
    }

    @Test("Rejects non-positive and non-finite widths")
    func invalidWidths() {
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: 0) == nil)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: -100) == nil)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: .nan) == nil)
        #expect(ArtworkSizing.bucketWidth(forPixelWidth: .infinity) == nil)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 0, displayScale: 2) == nil)
        #expect(ArtworkSizing.bucketWidth(forPointWidth: 100, displayScale: .nan) == nil)
    }

    // MARK: - URL Building & Endpoint Allowlist

    @Test("Appends w to item, series, and collection poster/backdrop paths")
    func appendsWidthToSupportedEndpoints() {
        #expect(
            ArtworkSizing.sizedPath("/api/v1/items/abc/artwork/poster", pixelWidth: 500)
                == "/api/v1/items/abc/artwork/poster?w=720"
        )
        #expect(
            ArtworkSizing.sizedPath("/api/v1/items/abc/artwork/backdrop", pixelWidth: 3840)
                == "/api/v1/items/abc/artwork/backdrop?w=2560"
        )
        #expect(
            ArtworkSizing.sizedPath("/api/v1/series/artwork/ov-1/poster", pixelWidth: 300)
                == "/api/v1/series/artwork/ov-1/poster?w=360"
        )
        #expect(
            ArtworkSizing.sizedPath("/api/v1/series/artwork/ov-1/backdrop", pixelWidth: 1920)
                == "/api/v1/series/artwork/ov-1/backdrop?w=1920"
        )
        #expect(
            ArtworkSizing.sizedPath("/api/v1/collections/col-1/artwork/poster", pixelWidth: 160)
                == "/api/v1/collections/col-1/artwork/poster?w=160"
        )
        #expect(
            ArtworkSizing.sizedPath("/api/v1/collections/col-1/artwork/backdrop", pixelWidth: 920)
                == "/api/v1/collections/col-1/artwork/backdrop?w=1280"
        )
    }

    @Test("Preserves existing query parameters and fragments when appending w")
    func preservesExistingQueryStrings() {
        #expect(
            ArtworkSizing.sizedPath("/api/v1/items/abc/artwork/poster?v=1d6ukv0", pixelWidth: 348)
                == "/api/v1/items/abc/artwork/poster?v=1d6ukv0&w=360"
        )
        #expect(
            ArtworkSizing.sizedPath("/api/v1/collections/col-1/artwork/backdrop?v=abc&foo=bar#top", pixelWidth: 920)
                == "/api/v1/collections/col-1/artwork/backdrop?v=abc&foo=bar&w=1280#top"
        )
        // Different param name ("width") does not block appending "w".
        #expect(
            ArtworkSizing.sizedPath("/api/v1/items/abc/artwork/poster?width=500", pixelWidth: 500)
                == "/api/v1/items/abc/artwork/poster?width=500&w=720"
        )
    }

    @Test("Does not duplicate an existing w query parameter")
    func preservesExistingWidthParam() {
        let already1 = "/api/v1/items/abc/artwork/poster?w=360"
        let already2 = "/api/v1/items/abc/artwork/poster?v=abc&w=360"
        let already3 = "/api/v1/items/abc/artwork/poster?w=360&v=abc"
        #expect(ArtworkSizing.sizedPath(already1, pixelWidth: 1280) == already1)
        #expect(ArtworkSizing.sizedPath(already2, pixelWidth: 1280) == already2)
        #expect(ArtworkSizing.sizedPath(already3, pixelWidth: 1280) == already3)
    }

    @Test("Leaves unsupported server endpoints and external URLs untouched")
    func skipsUnsupportedEndpointsAndExternalURLs() {
        let untouched = [
            "/api/v1/items/abc/artwork/chapters/0",
            "/api/v1/items/abc/artwork/chapters/0?v=1",
            "/api/v1/artwork/people/qwbjcyDN37OHiln4a6P4LP31o7F.jpg",
            "/api/v1/users/user-1/avatar",
            "/api/v1/items/abc/trickplay/sheet-0.jpg?v=123",
            "/api/v1/items/abc/artwork/logo",
            "https://image.tmdb.org/t/p/w500/poster.jpg",
            "https://other.example/api/v1/items/abc/artwork/poster?v=1",
        ]
        for path in untouched {
            #expect(ArtworkSizing.sizedPath(path, pixelWidth: 720) == path)
        }
    }

    @Test("sizedURL rewrites resolved same-origin URLs and preserves query items")
    func sizedURLPreservesQuery() throws {
        let base = try #require(URL(string: "http://127.0.0.1:5871/api/v1/items/abc/artwork/backdrop?v=9x"))
        let sized = ArtworkSizing.sizedURL(base, pixelWidth: 3840)
        #expect(sized.absoluteString == "http://127.0.0.1:5871/api/v1/items/abc/artwork/backdrop?v=9x&w=2560")

        let chapter = try #require(URL(string: "http://127.0.0.1:5871/api/v1/items/abc/artwork/chapters/2"))
        #expect(ArtworkSizing.sizedURL(chapter, pixelWidth: 720) == chapter)

        let person = try #require(URL(string: "http://127.0.0.1:5871/api/v1/artwork/people/face.jpg"))
        #expect(ArtworkSizing.sizedURL(person, pixelWidth: 360) == person)
    }

    // MARK: - Cache Key & Network Loader Width Separation

    @Test("RAM cache keys separate width buckets even inside the same 64 px decode bucket")
    func cacheKeysIncludeWidthBucket() {
        let small = ArtworkLoader.cacheKey(
            for: "/api/v1/items/1/artwork/poster?v=a",
            pixelSize: CGSize(width: 350, height: 525),
            fill: true
        )
        let medium = ArtworkLoader.cacheKey(
            for: "/api/v1/items/1/artwork/poster?v=a",
            pixelSize: CGSize(width: 370, height: 555),
            fill: true
        )
        let hero = ArtworkLoader.cacheKey(
            for: "/api/v1/items/1/artwork/backdrop?v=a",
            pixelSize: CGSize(width: 3840, height: 1104),
            fill: true
        )
        let ambient = ArtworkLoader.cacheKey(
            for: "/api/v1/items/1/artwork/backdrop?v=a",
            pixelSize: CGSize(width: 64, height: 64),
            fill: false
        )
        #expect(small != medium)
        #expect(small.contains("#w360#"))
        #expect(medium.contains("#w720#"))
        #expect(hero.contains("#w2560#"))
        #expect(ambient.contains("#w160#"))
        #expect(hero != ambient)
    }

    @Test("ArtworkLoader fetches distinct width buckets for ambient, card, and hero without cache collision")
    func loaderRequestsAndCachesByWidth() async throws {
        let serverURL = try #require(URL(string: "http://artwork-test.local:5871"))
        let jpeg160 = try Self.makeJPEG(width: 160, height: 90)
        let jpeg720 = try Self.makeJPEG(width: 720, height: 405)
        let jpeg2560 = try Self.makeJPEG(width: 2560, height: 1440)
        let jpegOther = try Self.makeJPEG(width: 480, height: 270)

        let recorded = Mutex<[URL]>([])
        let token = ArtworkMockURLProtocol.register { request in
            let url = request.url!
            recorded.withLock { $0.append(url) }
            let w = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "w" })?.value
            let body: Data
            switch w {
            case "160": body = jpeg160
            case "720": body = jpeg720
            case "2560": body = jpeg2560
            default: body = jpegOther
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/jpeg"])!
            return (response, body)
        }
        defer { ArtworkMockURLProtocol.unregister(token) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ArtworkMockURLProtocol.self]
        let diskDir = FileManager.default.temporaryDirectory.appendingPathComponent("lune-art-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: diskDir) }

        let client = LuneClient(baseURL: serverURL, sessionConfiguration: config)
        let loader = ArtworkLoader(client: client, diskDirectory: diskDir, sessionConfiguration: config)

        let path = "/api/v1/items/movie-1/artwork/backdrop?v=abc"

        // 1. Ambient wash requests w=160
        let ambientImg = try await loader.loadImage(for: path, pixelSize: CGSize(width: 64, height: 64), fill: false)
        #expect(ambientImg.width <= 64)

        // 2. Card requests w=720 (must NOT reuse w=160 from RAM or disk)
        let cardImg = try await loader.loadImage(for: path, pixelSize: CGSize(width: 460, height: 259), fill: true)
        #expect(cardImg.width >= 460 && cardImg.width <= 462)

        // 3. 4K Hero requests w=2560 (must NOT reuse w=720 or w=160 from RAM or disk)
        let heroImg = try await loader.loadImage(for: path, pixelSize: CGSize(width: 3840, height: 2160), fill: true)
        #expect(heroImg.width == 2560)

        // 4. Unsupported server endpoints & external URLs omit w
        _ = try await loader.loadImage(for: "/api/v1/items/movie-1/artwork/chapters/0", pixelSize: CGSize(width: 384, height: 216), fill: true)
        _ = try await loader.loadImage(for: "/api/v1/artwork/people/actor.jpg", pixelSize: CGSize(width: 360, height: 360), fill: true)
        _ = try await loader.loadImage(for: "https://image.tmdb.org/t/p/w500/ext.jpg", pixelSize: CGSize(width: 360, height: 540), fill: true)

        let urls = recorded.withLock { $0 }.map(\.absoluteString)
        #expect(urls == [
            "http://artwork-test.local:5871/api/v1/items/movie-1/artwork/backdrop?v=abc&w=160",
            "http://artwork-test.local:5871/api/v1/items/movie-1/artwork/backdrop?v=abc&w=720",
            "http://artwork-test.local:5871/api/v1/items/movie-1/artwork/backdrop?v=abc&w=2560",
            "http://artwork-test.local:5871/api/v1/items/movie-1/artwork/chapters/0",
            "http://artwork-test.local:5871/api/v1/artwork/people/actor.jpg",
            "https://image.tmdb.org/t/p/w500/ext.jpg",
        ])
    }

    private static func makeJPEG(width: Int, height: Int) throws -> Data {
        let ctx = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(ctx.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return data as Data
    }
}

private final class ArtworkMockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let handlers = Mutex<[UUID: Handler]>([:])

    static func register(_ handler: @escaping Handler) -> UUID {
        let id = UUID()
        handlers.withLock { $0[id] = handler }
        return id
    }

    static func unregister(_ id: UUID) {
        handlers.withLock { _ = $0.removeValue(forKey: id) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handlers.withLock({ $0.values.first }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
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
