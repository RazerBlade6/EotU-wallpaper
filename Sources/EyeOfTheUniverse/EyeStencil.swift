import EyeCore
import Foundation

enum EyeStencilError: Error, CustomStringConvertible {
    case missingResource
    case wrongSize(width: Int, height: Int)
    case blank

    var description: String {
        switch self {
        case .missingResource:
            "the bundled stencil \(EyeStencil.fileName) is missing"
        case .wrongSize(let width, let height):
            "the stencil is \(width) x \(height) pixels, not \(EyeArt.width) x \(EyeArt.height)"
        case .blank:
            "the stencil is blank: it has no edge"
        }
    }
}

/// The stencil image of the eye, bundled with the app, which the distance field is made from.
enum EyeStencil {
    static let fileName = "eye-of-the-universe.png"

    /// The bundled stencil, or nil if it is missing from the resource bundle.
    static var url: URL? {
        Bundle.module.url(forResource: "eye-of-the-universe", withExtension: "png", subdirectory: "Resources")
    }

    /// Loads the bundled stencil's alpha channel and checks it with `validate`.
    static func loadMask() throws -> AlphaMask {
        guard let url else {
            throw EyeStencilError.missingResource
        }
        return try validate(AlphaMask(contentsOf: url))
    }

    /// Returns `mask` if it can be the stencil: `EyeArt.width` x `EyeArt.height`, with at least one
    /// covered and one uncovered pixel. `EyeArt.centre` is in source pixels, so a stencil of another
    /// size would put the eye's centre in the wrong place.
    static func validate(_ mask: AlphaMask) throws -> AlphaMask {
        guard mask.width == EyeArt.width, mask.height == EyeArt.height else {
            throw EyeStencilError.wrongSize(width: mask.width, height: mask.height)
        }
        guard mask.coverage.contains(where: { $0 > 0 }), mask.coverage.contains(where: { $0 < 255 }) else {
            throw EyeStencilError.blank
        }
        return mask
    }
}
