import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Generates QR codes for clipboard items (matching Klipper's built-in Barcode/QR generator).
public enum QRCodeGenerator {
    private static let context = CIContext()

    /// Generates a crisp, scaled `CGImage` QR code for the given string.
    public static func generateQRCode(from string: String, scale: CGFloat = 10.0) -> CGImage? {
        guard !string.isEmpty, let data = string.data(using: .utf8) else {
            return nil
        }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else {
            return nil
        }

        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let scaled = outputImage.transformed(by: transform)
        return context.createCGImage(scaled, from: scaled.extent)
    }

    /// Generates PNG data for sharing or saving a QR code.
    public static func generatePNGData(from string: String, scale: CGFloat = 10.0) -> Data? {
        guard let cgImage = generateQRCode(from: string, scale: scale) else {
            return nil
        }
        let ciImage = CIImage(cgImage: cgImage)
        return context.pngRepresentation(
            of: ciImage,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            options: [:]
        )
    }
}
