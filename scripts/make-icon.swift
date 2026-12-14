// Draws the app icon from the eye artwork: the eye, with a soft glow, on a black rounded square of
// the standard macOS icon shape. Run through `scripts/make-icon.sh`, which turns the PNGs this
// writes into `support/AppIcon.icns`.
//
// Usage: make-icon <artwork.png> <output.iconset>

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// The centre of the eye's hole in the artwork, in pixels from the top left (`EyeArt.centre`).
let eyeCentre = CGPoint(x: 946, y: 858)
/// How far from the eye's centre, in artwork pixels, reaches the tile's edge. The longest spikes
/// reach further (930) and are cut by the tile, which keeps the eye's core large enough to read.
let reach: CGFloat = 640

/// The standard icon grid on a 1024 canvas: an 824 tile with a 185.4 corner radius.
let canvas: CGFloat = 1024
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let cornerRadius: CGFloat = 185.4

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("make-icon: \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fail("usage: make-icon <artwork.png> <output.iconset>") }
guard let source = NSImage(contentsOfFile: arguments[1]),
      let artwork = source.cgImage(forProposedRect: nil, context: nil, hints: nil)
else { fail("could not read \(arguments[1])") }

/// The whole icon at `pixels` x `pixels`.
func icon(pixels: Int) -> CGImage {
    let scale = CGFloat(pixels) / canvas
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else { fail("could not make a \(pixels)-pixel canvas") }
    context.interpolationQuality = .high
    context.scaleBy(x: scale, y: scale)

    let shape = CGPath(roundedRect: tile, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    // The tile, with the template's soft shadow under it.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -10 * scale), blur: 10 * scale,
        color: CGColor(gray: 0, alpha: 0.3)
    )
    context.addPath(shape)
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.fillPath()
    context.restoreGState()

    // The eye, clipped to the tile, its hole at the tile's centre. The context's y runs up and
    // the artwork's down.
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let artScale = tile.width / 2 / reach
    let width = CGFloat(artwork.width) * artScale, height = CGFloat(artwork.height) * artScale
    let frame = CGRect(
        x: tile.midX - eyeCentre.x * artScale,
        y: tile.midY - (CGFloat(artwork.height) - eyeCentre.y) * artScale,
        width: width, height: height
    )
    // The glow: the artwork blurred, drawn under the sharp eye.
    let blur = CIFilter.gaussianBlur()
    blur.inputImage = CIImage(cgImage: artwork).clampedToExtent()
    blur.radius = 28
    let extent = CGRect(x: 0, y: 0, width: artwork.width, height: artwork.height)
    if let output = blur.outputImage, let glow = CIContext().createCGImage(output, from: extent) {
        context.setAlpha(0.75)
        context.draw(glow, in: frame)
        context.setAlpha(1)
    }
    context.draw(artwork, in: frame)
    context.restoreGState()

    guard let image = context.makeImage() else { fail("could not make the \(pixels)-pixel image") }
    return image
}

let directory = URL(fileURLWithPath: arguments[2], isDirectory: true)
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
// The sizes `iconutil` expects, each at 1x and 2x.
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let representation = NSBitmapImageRep(cgImage: icon(pixels: points * factor))
        guard let data = representation.representation(using: .png, properties: [:]) else {
            fail("could not encode \(name)")
        }
        do {
            try data.write(to: directory.appendingPathComponent(name))
        } catch {
            fail("could not write \(name): \(error.localizedDescription)")
        }
    }
}
