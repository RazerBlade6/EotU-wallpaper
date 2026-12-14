import CoreGraphics
import EyeCore
import EyeRender
import Foundation
import ImageIO
import Metal
import Testing
import UniformTypeIdentifiers

/// One frame rendered offscreen in `.bgr10a2Unorm`, the drawable's format, read back as 10-bit
/// channel values.
struct RenderedFrame {
    let width: Int
    let height: Int
    let pixels: [UInt32]

    struct Pixel {
        let red: Int
        let green: Int
        let blue: Int
        let alpha: Int

        /// Opaque, with every channel of `colour` as a 10-bit target stores it, to within one step.
        func has(_ colour: SIMD3<Float>) -> Bool {
            func expected(_ channel: Float) -> Int { Int((channel * 1023).rounded()) }
            return abs(red - expected(colour.x)) <= 1
                && abs(green - expected(colour.y)) <= 1
                && abs(blue - expected(colour.z)) <= 1
                && alpha == 3
        }

        var isBlack: Bool {
            red == 0 && green == 0 && blue == 0 && alpha == 3
        }
    }

    // bgr10a2Unorm packs blue in bits 0-9, green in 10-19, red in 20-29 and alpha in 30-31.
    subscript(x: Int, y: Int) -> Pixel {
        let value = pixels[y * width + x]
        return Pixel(
            red: Int((value >> 20) & 0x3ff),
            green: Int((value >> 10) & 0x3ff),
            blue: Int(value & 0x3ff),
            alpha: Int(value >> 30)
        )
    }

    /// The brightness of pixel (x, y), k, when the eye is drawn in `colour`, measured from the blue
    /// channel: the channel decoded to linear light, over the colour's own blue in linear light.
    func brightness(x: Int, y: Int, of colour: SIMD3<Float>) -> Double {
        Double(SceneUniforms.decode(Float(self[x, y].blue) / 1023)) / Double(SceneUniforms.decode(colour.z))
    }

    /// The eye's coverage of pixel (x, y) when it is drawn in `colour` without a glow: its brightness.
    func coverage(x: Int, y: Int, of colour: SIMD3<Float>) -> Double {
        brightness(x: x, y: y, of: colour)
    }

    /// Renders `scene` into a new `width` x `height` texture and reads it back.
    @MainActor
    static func render(_ renderer: Renderer, scene: SceneState, width: Int, height: Int) throws -> RenderedFrame {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgr10a2Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))

        let commandBuffer = try renderer.encodeFrame(scene: scene, into: texture)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        #expect(commandBuffer.status == .completed)
        #expect(commandBuffer.error == nil)

        var pixels = [UInt32](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            texture.getBytes(
                buffer.baseAddress!,
                bytesPerRow: width * 4,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }
        return RenderedFrame(width: width, height: height, pixels: pixels)
    }

    /// The environment variable naming the directory that rendered frames are written to, for
    /// looking at them by eye. Unset, nothing is written.
    static let dumpVariable = "EYE_RENDER_DUMP"

    /// Writes the frame as an 8-bit PNG named `name` into the directory `EYE_RENDER_DUMP` names, if
    /// it is set; does nothing otherwise. The PNG is tagged Display P3, as the drawable is.
    func dumpIfRequested(as name: String) throws {
        guard let path = ProcessInfo.processInfo.environment[Self.dumpVariable], !path.isEmpty else { return }
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func eightBit(_ value: Int) -> UInt8 { UInt8((Double(value) * 255 / 1023).rounded()) }
        for y in 0 ..< height {
            for x in 0 ..< width {
                let pixel = self[x, y]
                let index = (y * width + x) * 4
                bytes[index] = eightBit(pixel.red)
                bytes[index + 1] = eightBit(pixel.green)
                bytes[index + 2] = eightBit(pixel.blue)
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let image = try #require(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let url = directory.appending(path: name, directoryHint: .notDirectory)
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination), "could not write \(url.path(percentEncoded: false))")
    }
}
