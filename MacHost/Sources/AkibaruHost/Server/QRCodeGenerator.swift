import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import AppKit

/// Generates crisp QR code images for `PairingPayload` URLs using `CIQRCodeGenerator`.
public enum QRCodeGenerator {
    public static func generateCGImage(from string: String, scale: CGFloat = 10) -> CGImage? {
        guard let data = string.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: nil)
        return context.createCGImage(transformed, from: transformed.extent)
    }

    public static func generateNSImage(from string: String, scale: CGFloat = 10) -> NSImage? {
        guard let cgImage = generateCGImage(from: string, scale: scale) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
