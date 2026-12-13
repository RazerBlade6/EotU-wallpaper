import Accelerate
import EyeCore
import Metal

public enum DistanceFieldTextureError: Error, CustomStringConvertible {
    case cannotConvert(vImage_Error)
    case cannotCreateTexture(width: Int, height: Int)

    public var description: String {
        switch self {
        case .cannotConvert(let code):
            "could not convert the distance field to half floats (vImage error \(code))"
        case .cannotCreateTexture(let width, let height):
            "could not create a \(width) x \(height) distance field texture"
        }
    }
}

public enum DistanceFieldTexture {
    public static let pixelFormat = MTLPixelFormat.r16Float

    /// An `r16Float` texture holding `field`, at its size, for shaders to sample.
    ///
    /// Half floats keep about three significant figures, which is a small fraction of a pixel
    /// anywhere near the eye. The texture is shared storage and written once from the CPU; its
    /// top row is the field's top row.
    public static func make(from field: DistanceField, device: any MTLDevice) throws -> any MTLTexture {
        let width = field.width
        let height = field.height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard width > 0, height > 0, let texture = device.makeTexture(descriptor: descriptor) else {
            throw DistanceFieldTextureError.cannotCreateTexture(width: width, height: height)
        }
        texture.label = "Distance field"

        var halves = [UInt16](repeating: 0, count: width * height)
        let status = field.distances.withUnsafeBufferPointer { distances in
            halves.withUnsafeMutableBufferPointer { halves in
                // vImage only reads the source, despite the mutable pointer its buffer type takes.
                var source = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: distances.baseAddress),
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: width * MemoryLayout<Float>.stride
                )
                var destination = vImage_Buffer(
                    data: halves.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: width * MemoryLayout<UInt16>.stride
                )
                return vImageConvert_PlanarFtoPlanar16F(&source, &destination, vImage_Flags(kvImageNoFlags))
            }
        }
        guard status == kvImageNoError else {
            throw DistanceFieldTextureError.cannotConvert(status)
        }

        halves.withUnsafeBytes { bytes in
            // Never nil: the size is at least 1 x 1.
            guard let base = bytes.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: width * MemoryLayout<UInt16>.stride
            )
        }
        return texture
    }
}
