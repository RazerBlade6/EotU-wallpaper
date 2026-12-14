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

/// The stencil's distance field, with how long the two steps that made it took.
struct StencilField: Sendable {
    let field: DistanceField
    /// Loading and checking the mask.
    let decode: Duration
    /// Computing the field from it.
    let transform: Duration
}

extension EyeStencil {
    /// Loads the mask with `loadMask`, checks it with `validate`, and makes its distance field.
    ///
    /// Synchronous and safe to call from any thread: the self-test runs it in place and the app runs
    /// it off the main thread at launch, so both build the field the same way.
    static func makeField(loadMask: () throws -> AlphaMask = EyeStencil.loadMask) throws -> StencilField {
        let clock = ContinuousClock()
        let decodeStart = clock.now
        let mask = try validate(loadMask())
        let transformStart = clock.now
        let field = DistanceField(mask: mask)
        let end = clock.now
        return StencilField(
            field: field,
            decode: decodeStart.duration(to: transformStart),
            transform: transformStart.duration(to: end)
        )
    }
}
