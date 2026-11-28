import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Generates crisp, high-contrast QR codes using CoreImage `CIQRCodeGenerator`.
///
/// Called from view bodies that re-render every second (the pairing countdown), so results
/// are memoized per payload and one `CIContext` is shared: creating a context and rendering
/// a QR code on every body pass is expensive main-thread work.
@MainActor
enum QRCodeGenerator {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])
    private static var cache: [String: UIImage] = [:]
    private static let maxCachedImages = 8

    static func makeImage(from string: String, size: CGFloat = 280) -> UIImage? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return nil
        }

        let cacheKey = "\(Int(size))|\(trimmed)"
        if let cached = cache[cacheKey] {
            return cached
        }

        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")

        guard let outputImage = filter.outputImage else { return nil }
        let extent = outputImage.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }

        let scale = max(1, floor(size / max(extent.width, extent.height)))
        let scaledImage = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        guard let cgImage = context.createCGImage(scaledImage, from: scaledImage.extent) else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        if cache.count >= maxCachedImages {
            cache.removeAll(keepingCapacity: true)
        }
        cache[cacheKey] = image
        return image
    }
}
