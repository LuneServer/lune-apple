import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LuneKit

@Suite("Artwork Downsampling")
struct ArtworkDownsampleTests {
    private func makeJPEG(width: Int, height: Int) throws -> Data {
        let ctx = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(ctx.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return data as Data
    }

    @Test("Poster decodes at the drawn pixel size, not the source size")
    func posterMatchesTarget() throws {
        let data = try makeJPEG(width: 780, height: 1170)
        let image = try #require(ArtworkLoader.downsample(data: data, targetPixelSize: CGSize(width: 512, height: 768), fill: true))
        #expect(image.width == 512)
        #expect(image.height == 768)
    }

    @Test("Fill into a mismatched aspect covers the box (backdrop used as a poster)")
    func fillCoversBox() throws {
        let data = try makeJPEG(width: 1920, height: 1080)
        let image = try #require(ArtworkLoader.downsample(data: data, targetPixelSize: CGSize(width: 512, height: 768), fill: true))
        #expect(image.height >= 768)
    }

    @Test("Never upscales beyond the source")
    func neverUpscales() throws {
        let data = try makeJPEG(width: 300, height: 200)
        let image = try #require(ArtworkLoader.downsample(data: data, targetPixelSize: CGSize(width: 3840, height: 2160), fill: true))
        #expect(image.width == 300)
    }

    @Test("Cache keys bucket nearby sizes together")
    func cacheKeyBuckets() {
        let a = ArtworkLoader.cacheKey(for: "/p", pixelSize: CGSize(width: 500, height: 750), fill: true)
        let b = ArtworkLoader.cacheKey(for: "/p", pixelSize: CGSize(width: 510, height: 760), fill: true)
        let c = ArtworkLoader.cacheKey(for: "/p", pixelSize: CGSize(width: 500, height: 750), fill: false)
        #expect(a == b)
        #expect(a != c)
    }
}
