import CoreGraphics
import EyeCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// A fresh temporary directory, removed after `body` has run.
private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appending(
        path: "AlphaMaskTests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
}

/// Writes 8-bit pixels, four bytes each, to a PNG with ImageIO. With `alphaInfo` `.last` the fourth
/// byte is straight (not premultiplied) alpha; with `.noneSkipLast` it is ignored and the PNG has no
/// alpha channel.
private func writePNG(
    to url: URL,
    width: Int,
    height: Int,
    pixels: [UInt8],
    alphaInfo: CGImageAlphaInfo
) throws {
    let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
    let image = try #require(
        CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: alphaInfo.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    )
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
}

@Test func alphaIsLoadedExactlyAndTopRowFirst() throws {
    let width = 7
    let height = 5
    var random = SplitMix64(state: 0xA1FA)
    var pixels = [UInt8]()
    var alphas = [UInt8]()
    for index in 0 ..< width * height {
        let value = random.next()
        // Every alpha value is in here at least once in some form: the extremes, values either side
        // of one half, and the rest varied.
        let fixed: [UInt8] = [0, 255, 1, 254, 127, 128, 64]
        let alpha = index < fixed.count ? fixed[index] : UInt8(truncatingIfNeeded: value >> 32)
        pixels += [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
                   UInt8(truncatingIfNeeded: value >> 16), alpha]
        alphas.append(alpha)
    }
    // The fixed values sit at the start of the top row, so a flipped image cannot pass.
    #expect(alphas[0 ..< 7] != alphas[(height - 1) * width ..< height * width])

    try withTemporaryDirectory { directory in
        let url = directory.appending(path: "mask.png", directoryHint: .notDirectory)
        try writePNG(to: url, width: width, height: height, pixels: pixels, alphaInfo: .last)
        let mask = try AlphaMask(contentsOf: url)
        #expect(mask.width == width)
        #expect(mask.height == height)
        #expect(mask.coverage == alphas)
        #expect(mask == AlphaMask(width: width, height: height, coverage: alphas))
    }
}

@Test func imageWithoutAlphaIsFullyOpaque() throws {
    let width = 6
    let height = 3
    var random = SplitMix64(state: 0x0BA0E)
    let pixels = (0 ..< width * height * 4).map { _ in UInt8(truncatingIfNeeded: random.next()) }

    try withTemporaryDirectory { directory in
        let url = directory.appending(path: "opaque.png", directoryHint: .notDirectory)
        try writePNG(to: url, width: width, height: height, pixels: pixels, alphaInfo: .noneSkipLast)
        let mask = try AlphaMask(contentsOf: url)
        #expect(mask.width == width)
        #expect(mask.height == height)
        #expect(mask.coverage == [UInt8](repeating: 255, count: width * height))
    }
}

@Test func missingFileCannotBeLoaded() throws {
    try withTemporaryDirectory { directory in
        let url = directory.appending(path: "missing.png", directoryHint: .notDirectory)
        #expect(throws: AlphaMaskError.self) { try AlphaMask(contentsOf: url) }
    }
}

@Test func fileThatIsNotAnImageCannotBeLoaded() throws {
    try withTemporaryDirectory { directory in
        let url = directory.appending(path: "text.png", directoryHint: .notDirectory)
        try Data("this is not an image".utf8).write(to: url)
        #expect(throws: AlphaMaskError.self) { try AlphaMask(contentsOf: url) }
    }
}
