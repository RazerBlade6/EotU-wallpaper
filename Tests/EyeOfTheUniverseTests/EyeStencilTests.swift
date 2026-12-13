@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

private struct Stencil: Sendable {
    var mask: AlphaMask
    var field: DistanceField
}

/// The real stencil and its distance field, made once and shared by the tests in this file.
private let stencil = Result<Stencil, any Error> {
    let mask = try EyeStencil.loadMask()
    return Stencil(mask: mask, field: DistanceField(mask: mask))
}

@Test func bundledStencilLoadsAtTheArtworkSize() throws {
    let url = try #require(EyeStencil.url)
    #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    let mask = try stencil.get().mask
    #expect(mask.width == EyeArt.width)
    #expect(mask.height == EyeArt.height)
}

@Test func bundledStencilIsTheArtworkInImages() throws {
    // The bundled copy must be the source image, byte for byte.
    let source = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "../../images/eye-of-the-universe.png", directoryHint: .notDirectory)
        .standardized
    let url = try #require(EyeStencil.url)
    #expect(try Data(contentsOf: url) == Data(contentsOf: source))
}

@Test func eyeCentreIsTheCentreOfTheLargestEmptyDiscNearTheMiddle() throws {
    let stencil = try stencil.get()
    let mask = stencil.mask
    let field = stencil.field

    // The coverage-weighted centroid of the eye, as pixel centres.
    var total = 0.0
    var sumX = 0.0
    var sumY = 0.0
    for y in 0 ..< mask.height {
        for x in 0 ..< mask.width {
            let weight = Double(mask.coverage[y * mask.width + x])
            total += weight
            sumX += weight * (Double(x) + 0.5)
            sumY += weight * (Double(y) + 0.5)
        }
    }
    let centroidX = sumX / total
    let centroidY = sumY / total

    // The pixel within 200 px of it that lies furthest from the eye: the centre of the hole.
    var best: (x: Int, y: Int, value: Float) = (0, 0, -.infinity)
    for y in 0 ..< field.height {
        for x in 0 ..< field.width {
            let dx = Double(x) + 0.5 - centroidX
            let dy = Double(y) + 0.5 - centroidY
            guard dx * dx + dy * dy <= 200 * 200 else { continue }
            let value = field[x: x, y: y]
            if value > best.value { best = (x, y, value) }
        }
    }

    let offsetX = Float(best.x) + 0.5 - EyeArt.centre.x
    let offsetY = Float(best.y) + 0.5 - EyeArt.centre.y
    #expect((offsetX * offsetX + offsetY * offsetY).squareRoot() <= 3)
    #expect(abs(best.value - EyeArt.holeRadius) <= 1)
}

@Test func wrongSizeStencilIsRejected() {
    let mask = AlphaMask(width: 4, height: 3, coverage: [0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255])
    #expect(throws: EyeStencilError.self) { try EyeStencil.validate(mask) }
}

@Test func blankStencilIsRejected() {
    let count = EyeArt.width * EyeArt.height
    let empty = AlphaMask(width: EyeArt.width, height: EyeArt.height, coverage: [UInt8](repeating: 0, count: count))
    let full = AlphaMask(width: EyeArt.width, height: EyeArt.height, coverage: [UInt8](repeating: 255, count: count))
    #expect(throws: EyeStencilError.self) { try EyeStencil.validate(empty) }
    #expect(throws: EyeStencilError.self) { try EyeStencil.validate(full) }
}
