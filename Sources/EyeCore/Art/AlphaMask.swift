import CoreGraphics
import Foundation
import ImageIO

public enum AlphaMaskError: Error, CustomStringConvertible {
    case cannotRead(String)
    case cannotDecode(String)

    public var description: String {
        switch self {
        case .cannotRead(let name):
            "the image \(name) cannot be read"
        case .cannotDecode(let name):
            "the image \(name) cannot be decoded"
        }
    }
}

/// How much of each pixel an image covers: its alpha channel and nothing else.
///
/// `coverage` holds one byte per pixel, 0 for empty and 255 for fully covered, row by row with the
/// image's top row first. Colour plays no part, so specks of colour on transparent pixels are lost.
public struct AlphaMask: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let coverage: [UInt8]

    public init(width: Int, height: Int, coverage: [UInt8]) {
        precondition(width >= 0 && height >= 0, "a mask cannot have a negative size")
        precondition(coverage.count == width * height, "coverage must hold exactly width x height values")
        self.width = width
        self.height = height
        self.coverage = coverage
    }

    /// Decodes the image at `url` with ImageIO and keeps its alpha channel, exactly.
    ///
    /// An image without an alpha channel is fully opaque, so every value is 255.
    public init(contentsOf url: URL) throws {
        let name = url.lastPathComponent
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw AlphaMaskError.cannotRead(name)
        }
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw AlphaMaskError.cannotDecode(name)
        }

        let width = image.width
        let height = image.height
        var coverage = [UInt8](repeating: 0, count: width * height)
        // Drawing into an alpha-only context keeps the alpha and drops the colour. A copy at the
        // image's own size, without interpolation, leaves every value as it was. A bitmap context's
        // first row in memory is the top of what is drawn, so the top row comes first. The grey
        // colour space only stands in for the nil that Core Graphics takes for an alpha-only context
        // but Swift does not let through: no colour is stored.
        let drawn = coverage.withUnsafeMutableBytes { bytes -> Bool in
            guard
                let context = CGContext(
                    data: bytes.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
                )
            else {
                return false
            }
            context.setBlendMode(.copy)
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else {
            throw AlphaMaskError.cannotDecode(name)
        }
        self.init(width: width, height: height, coverage: coverage)
    }
}
