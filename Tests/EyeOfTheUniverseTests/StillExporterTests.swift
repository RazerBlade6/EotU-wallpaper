@testable import EyeOfTheUniverse
import CoreGraphics
import EyeCore
import EyeRender
import Foundation
import ImageIO
import Metal
import Synchronization
import Testing
import UniformTypeIdentifiers

private typealias Display = StillExporter.Display

// MARK: - Helpers

/// The real stencil's distance field, made once and shared by the tests in this file.
private let stencilField = Result<DistanceField, any Error> { try EyeStencil.makeField().field }

/// A renderer with the real stencil's distance field, so the stills show the eye.
@MainActor
private func makeStencilRenderer() throws -> Renderer {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let renderer = try Renderer(device: device)
    try renderer.setDistanceField(DistanceFieldTexture.make(from: stencilField.get(), device: device))
    return renderer
}

/// A renderer with a blank distance field of the right format and size: quick to make, and enough
/// for the flow, which looks at files and sizes rather than at the eye.
@MainActor
private func makeBlankFieldRenderer() throws -> Renderer {
    let renderer = try makeRendererWithoutField()
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: DistanceFieldTexture.pixelFormat,
        width: renderer.geometry.width,
        height: renderer.geometry.height,
        mipmapped: false
    )
    let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))
    try renderer.setDistanceField(texture)
    return renderer
}

@MainActor
private func makeRendererWithoutField() throws -> Renderer {
    try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
}

/// A new, empty directory under the temporary directory, for a test to remove when done.
private func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "StillExporterTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// A clock that moves on by a millisecond each time it is read, so every timing is 1 ms.
private final class SteppingClock: Sendable {
    private let reads = Mutex(0)

    func now() -> Double {
        reads.withLock { count in
            count += 1
            return Double(count) / 1000
        }
    }
}

/// Records every write, and fails the write numbered `failingWrite` (counting from 1), if any.
private final class WriteLog: Sendable {
    struct Failure: Error {}
    private let state = Mutex<[URL]>([])
    let failingWrite: Int?

    init(failingWrite: Int? = nil) {
        self.failingWrite = failingWrite
    }

    var urls: [URL] { state.withLock { $0 } }

    func write(_ data: Data, to url: URL) throws {
        let count = state.withLock { urls in
            urls.append(url)
            return urls.count
        }
        if count == failingWrite {
            throw NSError(domain: "StillExporterTests", code: 28, userInfo: [
                NSLocalizedDescriptionKey: "The disk is full.",
            ])
        }
        try StillExporter.writeAtomically(data, to: url)
    }
}

/// Stands in for the panel, Finder, the alert and the queues, and records what the exporter asks of them.
@MainActor
private final class FakeApp {
    /// What the chooser answers; `nil` is a cancel.
    var folder: URL?
    var displays: [Display]
    /// With false, background work is kept in `background` until a test fires it.
    var runsBackgroundInPlace = true

    var chooserCalls = 0
    var displaysCalls = 0
    var restSceneCalls = 0
    var reveals: [[URL]] = []
    var failures: [String] = []
    var lines: [String] = []
    var background: [@Sendable () -> Void] = []

    init(folder: URL?, displays: [Display]) {
        self.folder = folder
        self.displays = displays
    }

    func collaborators(
        write: @escaping StillExporter.Writer = StillExporter.writeAtomically,
        now: @escaping StillExporter.Clock = SteppingClock().now
    ) -> StillExporter.Collaborators {
        StillExporter.Collaborators(
            displays: { [unowned self] in
                displaysCalls += 1
                return displays
            },
            restScene: { [unowned self] in
                restSceneCalls += 1
                return Tuning.defaults.restScene
            },
            chooseFolder: { [unowned self] completion in
                chooserCalls += 1
                completion(folder)
            },
            write: write,
            reveal: { [unowned self] urls in reveals.append(urls) },
            showFailure: { [unowned self] reason in failures.append(reason) },
            runInBackground: { [unowned self] work in
                if runsBackgroundInPlace {
                    work()
                } else {
                    background.append(work)
                }
            },
            // Every test runs on the main actor, and fires background work from it.
            runOnMain: { work in MainActor.assumeIsolated { work() } },
            now: now
        )
    }

    func makeExporter(
        renderer: Renderer?,
        write: @escaping StillExporter.Writer = StillExporter.writeAtomically,
        now: @escaping StillExporter.Clock = SteppingClock().now,
        printsStats: Bool = true
    ) -> StillExporter {
        StillExporter(
            renderer: renderer,
            collaborators: collaborators(write: write, now: now),
            printsStats: printsStats,
            output: { [unowned self] line in lines.append(line) }
        )
    }
}

/// A PNG read back with ImageIO, with its header read by hand as well.
private struct DecodedPNG {
    let image: CGImage
    let properties: [CFString: Any]
    /// The bit depth and the colour type from the IHDR chunk: 2 is RGB without alpha.
    let bitDepth: Int
    let colourType: Int
    private let bytes: Data

    init(_ data: Data) throws {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        // The signature (8 bytes), the chunk's length and type (8), the width and height (8),
        // then the bit depth and the colour type.
        let header = [UInt8](data.prefix(26))
        try #require(header.count == 26)
        #expect(Array(header[12 ..< 16]) == Array("IHDR".utf8))
        bitDepth = Int(header[24])
        colourType = Int(header[25])
        bytes = try #require(image.dataProvider?.data as Data?)
    }

    var width: Int { image.width }
    var height: Int { image.height }

    /// The red, green and blue of pixel (x, y), as stored, whatever layout ImageIO decoded to.
    func rgb(x: Int, y: Int) throws -> [Int] {
        let componentBytes = image.bitsPerComponent / 8
        let components = image.bitsPerPixel / image.bitsPerComponent
        let alpha = image.alphaInfo
        let colourFirst = [.first, .premultipliedFirst, .noneSkipFirst].contains(alpha) ? 1 : 0
        let order = image.byteOrderInfo
        let offset = y * image.bytesPerRow + x * image.bitsPerPixel / 8
        // An 8-bit image stored as little-endian 32-bit words has its components backwards.
        let reversed = componentBytes == 1 && order == .order32Little
        func component(_ index: Int) -> Int {
            let position = reversed ? components - 1 - index : index
            let start = offset + position * componentBytes
            if componentBytes == 1 {
                return Int(bytes[start])
            }
            let first = Int(bytes[start])
            let second = Int(bytes[start + 1])
            return order == .order16Little ? first | second << 8 : first << 8 | second
        }
        try #require(componentBytes == 1 || componentBytes == 2)
        try #require(!reversed || components == 4)
        return (0 ..< 3).map { component(colourFirst + $0) }
    }
}

// MARK: - Pixel size

@Test func aStillIsTheSizeTheWallpaperViewDrawsAt() {
    let cases: [(CGSize, CGFloat, Int, Int)] = [
        (CGSize(width: 1512, height: 982), 2, 3024, 1964),
        (CGSize(width: 1920, height: 1080), 1, 1920, 1080),
        // A fractional scale and odd sizes round to the nearest pixel, as the drawable does.
        (CGSize(width: 1280.5, height: 719.5), 1.5, 1921, 1079),
        (CGSize(width: 1707, height: 1067), 1.75, 2987, 1867),
        // Never below one pixel.
        (CGSize(width: 0, height: 0.2), 2, 1, 1),
    ]
    for (points, scale, width, height) in cases {
        let display = Display(name: "Display", pointSize: points, scale: scale)
        let drawable = MetalView.drawableSize(for: points, scale: scale)
        #expect(display.pixelSize.width == width, "\(points) at \(scale)")
        #expect(display.pixelSize.height == height, "\(points) at \(scale)")
        #expect(CGFloat(display.pixelSize.width) == drawable.width)
        #expect(CGFloat(display.pixelSize.height) == drawable.height)
    }
}

// MARK: - File names

@Test func eachDisplayGetsAFileNamedForItAndItsSize() {
    let names = StillExporter.fileNames(for: [
        Display(name: "Built-in Display", pointSize: CGSize(width: 1512, height: 982), scale: 2),
        Display(name: "DELL U2720Q", pointSize: CGSize(width: 2560, height: 1440), scale: 1.5),
    ])
    #expect(names == [
        "Eye of the Universe - Built-in Display 3024x1964.png",
        "Eye of the Universe - DELL U2720Q 3840x2160.png",
    ])
}

@Test func displayNamesAreMadeSafeForAFileName() {
    #expect(StillExporter.sanitised("LG HDR 4K") == "LG HDR 4K")
    #expect(StillExporter.sanitised("Studio/Display: 2") == "Studio-Display- 2")
    #expect(StillExporter.sanitised("  Sidecar \n") == "Sidecar")
    #expect(StillExporter.sanitised("") == "Display")
    #expect(StillExporter.sanitised(" \t ") == "Display")
    #expect(StillExporter.sanitised(" a/b ") == "a-b")

    let names = StillExporter.fileNames(for: [
        Display(name: " Projector: A/B ", pointSize: CGSize(width: 800, height: 600), scale: 1),
        Display(name: "   ", pointSize: CGSize(width: 800, height: 600), scale: 1),
    ])
    #expect(names == [
        "Eye of the Universe - Projector- A-B 800x600.png",
        "Eye of the Universe - Display 800x600.png",
    ])
}

@Test func displaysThatWouldShareAFileNameAreNumbered() {
    let dell = Display(name: "DELL U2720Q", pointSize: CGSize(width: 1920, height: 1080), scale: 2)
    let names = StillExporter.fileNames(for: [
        dell,
        Display(name: "Built-in Display", pointSize: CGSize(width: 1512, height: 982), scale: 2),
        dell,
        // The same name, at another size: a different file, so no number.
        Display(name: "DELL U2720Q", pointSize: CGSize(width: 1920, height: 1080), scale: 1),
        dell,
        // Different names that clean up to the same one.
        Display(name: "DELL/U2720Q", pointSize: CGSize(width: 1920, height: 1080), scale: 1),
    ])
    #expect(names == [
        "Eye of the Universe - DELL U2720Q 3840x2160.png",
        "Eye of the Universe - Built-in Display 3024x1964.png",
        "Eye of the Universe - DELL U2720Q 3840x2160 2.png",
        "Eye of the Universe - DELL U2720Q 1920x1080.png",
        "Eye of the Universe - DELL U2720Q 3840x2160 3.png",
        "Eye of the Universe - DELL-U2720Q 1920x1080.png",
    ])
    #expect(Set(names).count == names.count)
}

// MARK: - Converting

/// A `bgr10a2Unorm` pixel.
private func tenBitPixel(red: UInt32, green: UInt32, blue: UInt32, alpha: UInt32 = 3) -> UInt32 {
    alpha << 30 | red << 20 | green << 10 | blue
}

/// A `bgra8Unorm` pixel, as a little-endian `UInt32`.
private func eightBitPixel(red: UInt32, green: UInt32, blue: UInt32, alpha: UInt32 = 255) -> UInt32 {
    alpha << 24 | red << 16 | green << 8 | blue
}

@Test func tenBitValuesAreWidenedToSixteenBits() {
    #expect(StillExporter.sixteenBit(0) == 0)
    #expect(StillExporter.sixteenBit(1) == 64)
    #expect(StillExporter.sixteenBit(512) == 0x8020)
    #expect(StillExporter.sixteenBit(1022) == 0xFFBF)
    #expect(StillExporter.sixteenBit(1023) == 0xFFFF)
    // Only the low ten bits are read.
    #expect(StillExporter.sixteenBit(0x400 | 512) == 0x8020)
    // Every value keeps its order, and the steps are even to within one.
    for value in UInt32(1) ... 1023 {
        let step = Int(StillExporter.sixteenBit(value)) - Int(StillExporter.sixteenBit(value - 1))
        #expect(step == 64 || step == 65, "\(value)")
    }
}

@Test func tenBitPixelsBecomeSixteenBitRedGreenAndBlue() {
    let pixels = [
        tenBitPixel(red: 0, green: 0, blue: 0),
        tenBitPixel(red: 1023, green: 1023, blue: 1023),
        // Each channel on its own.
        tenBitPixel(red: 1023, green: 0, blue: 0),
        tenBitPixel(red: 0, green: 1023, blue: 0),
        tenBitPixel(red: 0, green: 0, blue: 1023),
        tenBitPixel(red: 512, green: 1, blue: 300),
        // The alpha is ignored, whatever it is.
        tenBitPixel(red: 512, green: 1, blue: 300, alpha: 0),
        tenBitPixel(red: 0, green: 0, blue: 0, alpha: 2),
    ]
    let mid: [UInt16] = [0x8020, 64, StillExporter.sixteenBit(300)]
    #expect(StillExporter.sixteenBit(300) == 300 << 6 | 300 >> 4)
    #expect(StillExporter.rgb16(fromBGR10A2: pixels) == [
        0, 0, 0,
        0xFFFF, 0xFFFF, 0xFFFF,
        0xFFFF, 0, 0,
        0, 0xFFFF, 0,
        0, 0, 0xFFFF,
    ] + mid + mid + [0, 0, 0])
}

@Test func eightBitPixelsBecomeRedGreenAndBlue() {
    let pixels = [
        eightBitPixel(red: 255, green: 0, blue: 0),
        eightBitPixel(red: 0, green: 255, blue: 0),
        eightBitPixel(red: 0, green: 0, blue: 255),
        eightBitPixel(red: 12, green: 34, blue: 56, alpha: 0),
    ]
    #expect(StillExporter.rgb8(fromBGRA8: pixels) == [255, 0, 0, 0, 255, 0, 0, 0, 255, 12, 34, 56])
}

// MARK: - Encoding

/// Checks what every still's PNG must be: the size, the depth, RGB without alpha, Display P3.
private func checkPNG(_ png: DecodedPNG, width: Int, height: Int, bitDepth: Int) {
    #expect(png.width == width)
    #expect(png.height == height)
    #expect(png.bitDepth == bitDepth)
    #expect(png.colourType == 2)
    #expect(png.image.bitsPerComponent == bitDepth)
    #expect(png.properties[kCGImagePropertyDepth] as? Int == bitDepth)
    // ImageIO leaves the key out of a PNG without alpha; the colour type above is what settles it.
    #expect(png.properties[kCGImagePropertyHasAlpha] as? Bool != true)
    #expect(png.properties[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelRGB as String)
    #expect([.none, .noneSkipLast, .noneSkipFirst].contains(png.image.alphaInfo))
    let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)
    let space = png.image.colorSpace
    #expect(
        space?.name == CGColorSpace.displayP3 || space?.copyICCData() as Data? == displayP3?.copyICCData() as Data?,
        "the colour space is \(String(describing: space))"
    )
    #expect(png.properties[kCGImagePropertyProfileName] as? String == "Display P3")
}

@Test func aTenBitStillIsASixteenBitDisplayP3PNGWithItsExactValues() throws {
    let width = 5
    let height = 3
    let pixels = (0 ..< width * height).map { index in
        let value = UInt32(index * 73 % 1024)
        return tenBitPixel(red: value, green: 1023 - value, blue: UInt32(index * 211 % 1024), alpha: UInt32(index % 4))
    }
    let data = try StillExporter.encodePNG(pixels: pixels, width: width, height: height, depth: .tenBit)
    let png = try DecodedPNG(data)
    checkPNG(png, width: width, height: height, bitDepth: 16)

    let expected = StillExporter.rgb16(fromBGR10A2: pixels)
    for y in 0 ..< height {
        for x in 0 ..< width {
            let index = (y * width + x) * 3
            #expect(try png.rgb(x: x, y: y) == expected[index ..< index + 3].map(Int.init), "pixel (\(x), \(y))")
        }
    }
}

@Test func anEightBitStillIsAnEightBitDisplayP3PNGWithItsExactValues() throws {
    let width = 4
    let height = 3
    let pixels = (0 ..< width * height).map { index in
        eightBitPixel(
            red: UInt32(index * 23 % 256), green: UInt32(255 - index * 9), blue: UInt32(index * 101 % 256),
            alpha: UInt32(index * 40)
        )
    }
    let data = try StillExporter.encodePNG(pixels: pixels, width: width, height: height, depth: .eightBit)
    let png = try DecodedPNG(data)
    checkPNG(png, width: width, height: height, bitDepth: 8)

    let expected = StillExporter.rgb8(fromBGRA8: pixels)
    for y in 0 ..< height {
        for x in 0 ..< width {
            let index = (y * width + x) * 3
            #expect(try png.rgb(x: x, y: y) == expected[index ..< index + 3].map(Int.init), "pixel (\(x), \(y))")
        }
    }
}

@Test func pixelsThatDoNotMakeTheImageAreNotEncoded() {
    #expect(throws: StillExporter.StillError.self) {
        try StillExporter.encodePNG(pixels: [0, 0, 0], width: 2, height: 2, depth: .tenBit)
    }
    #expect(throws: StillExporter.StillError.self) {
        try StillExporter.encodePNG(pixels: [], width: 0, height: 0, depth: .eightBit)
    }
}

// MARK: - Rendering

@MainActor
@Test func aStillIsTheRestPoseAsTheLiveViewDrawsIt() throws {
    #expect(StillExporter.depth == .tenBit)
    #expect(StillExporter.Depth.tenBit.pixelFormat == MetalView.pixelFormat)
    #expect(StillExporter.Depth.eightBit.pixelFormat == .bgra8Unorm)

    let renderer = try makeStencilRenderer()
    let scene = Tuning.defaults.restScene
    let width = 301
    let height = 173
    let still = try StillExporter.render(renderer: renderer, scene: scene, width: width, height: height, depth: .tenBit)
    let direct = try RenderedFrame.render(renderer, scene: scene, width: width, height: height)
    #expect(still.count == width * height)
    // The dither is a function of the pixel alone, so two renders of one scene are identical.
    #expect(still == direct.pixels)
    // The eye is there: not every pixel is black.
    #expect(still.contains { $0 & 0x3fff_ffff != 0 })

    // The 8-bit still is the same picture, to within the dither and the coarser steps.
    let eightBit = try StillExporter.render(
        renderer: renderer, scene: scene, width: width, height: height, depth: .eightBit
    )
    #expect(eightBit.count == width * height)
    var worst = 0
    for (index, pixel) in eightBit.enumerated() {
        let reference = direct[index % width, index / width]
        let channels = [(pixel >> 16, reference.red), (pixel >> 8, reference.green), (pixel, reference.blue)]
        for (eight, ten) in channels {
            let expected = Double(ten) * 255 / 1023
            worst = max(worst, Int(abs(Double(eight & 0xff) - expected).rounded(.up)))
        }
        #expect(pixel >> 24 == 255)
    }
    #expect(worst <= 2, "the 8-bit still differs from the 10-bit one by up to \(worst) codes")
}

// MARK: - The flow

private let builtIn = Display(name: "Built-in Display", pointSize: CGSize(width: 16, height: 10), scale: 2)
private let external = Display(name: "DELL U2720Q", pointSize: CGSize(width: 24, height: 13.5), scale: 1.5)

@MainActor
@Test func savingWritesOneStillPerDisplayAndShowsThemInFinder() throws {
    let folder = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = FakeApp(folder: folder, displays: [builtIn, external])
    let exporter = app.makeExporter(renderer: try makeBlankFieldRenderer())
    #expect(exporter.canSave)

    exporter.save()
    #expect(app.chooserCalls == 1)
    #expect(app.displaysCalls == 1)
    #expect(app.restSceneCalls == 1)
    #expect(app.failures.isEmpty)
    #expect(!exporter.isSaving)
    #expect(exporter.canSave)

    let names = [
        "Eye of the Universe - Built-in Display 32x20.png",
        "Eye of the Universe - DELL U2720Q 36x20.png",
    ]
    let urls = names.map { folder.appending(path: $0, directoryHint: .notDirectory) }
    #expect(app.reveals == [urls])
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
    #expect(Set(files) == Set(names))

    var expectedLines: [String] = []
    for (url, (width, height)) in zip(urls, [(32, 20), (36, 20)]) {
        let data = try Data(contentsOf: url)
        let png = try DecodedPNG(data)
        checkPNG(png, width: width, height: height, bitDepth: 16)
        expectedLines.append(StillExporter.statsLine(.saved(StillExporter.SavedStill(
            name: url.lastPathComponent, url: url, width: width, height: height,
            byteCount: data.count, renderTime: 0.001, writeTime: 0.001
        ))))
    }
    #expect(app.lines.count == 2)
    #expect(app.lines == expectedLines)
    #expect(app.lines.first?.hasPrefix(
        "still: saved \"Eye of the Universe - Built-in Display 32x20.png\", 32x20, 0.0 MB, rendered in "
    ) == true)
}

@MainActor
@Test func savingReplacesAFileOfTheSameNameWithoutAsking() throws {
    let folder = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "Eye of the Universe - Built-in Display 32x20.png", directoryHint: .notDirectory)
    try Data("old".utf8).write(to: url)

    let app = FakeApp(folder: folder, displays: [builtIn])
    let exporter = app.makeExporter(renderer: try makeBlankFieldRenderer())
    exporter.save()
    #expect(app.failures.isEmpty)
    #expect(app.reveals == [[url]])
    checkPNG(try DecodedPNG(Data(contentsOf: url)), width: 32, height: 20, bitDepth: 16)
}

@MainActor
@Test func aCancelledSaveRendersAndWritesNothing() throws {
    let app = FakeApp(folder: nil, displays: [builtIn, external])
    let log = WriteLog()
    let exporter = app.makeExporter(renderer: try makeBlankFieldRenderer(), write: log.write)
    exporter.save()
    #expect(app.chooserCalls == 1)
    #expect(app.displaysCalls == 0)
    #expect(app.restSceneCalls == 0)
    #expect(log.urls.isEmpty)
    #expect(app.reveals.isEmpty)
    #expect(app.failures.isEmpty)
    #expect(app.lines == ["still: cancelled"])
    #expect(!exporter.isSaving)
    #expect(exporter.canSave)
}

@MainActor
@Test func aFailedWriteIsReportedAndKeepsTheFilesAlreadyWritten() throws {
    let folder = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = FakeApp(folder: folder, displays: [builtIn, external])
    let log = WriteLog(failingWrite: 2)
    let exporter = app.makeExporter(renderer: try makeBlankFieldRenderer(), write: log.write)
    exporter.save()

    let reason = "Could not write \"Eye of the Universe - DELL U2720Q 36x20.png\": The disk is full."
    #expect(app.failures == [reason])
    #expect(app.reveals.isEmpty)
    #expect(log.urls.map(\.lastPathComponent) == [
        "Eye of the Universe - Built-in Display 32x20.png",
        "Eye of the Universe - DELL U2720Q 36x20.png",
    ])
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
    #expect(files == ["Eye of the Universe - Built-in Display 32x20.png"])
    #expect(app.lines.count == 2)
    #expect(app.lines.first?.hasPrefix("still: saved \"Eye of the Universe - Built-in Display 32x20.png\"") == true)
    #expect(app.lines.last == "still: failed: \(reason)")
    #expect(!exporter.isSaving)
    #expect(exporter.canSave)
}

@MainActor
@Test func savingWithNoDisplaysIsReportedAsAFailure() throws {
    let app = FakeApp(folder: URL(filePath: "/nonexistent", directoryHint: .isDirectory), displays: [])
    let log = WriteLog()
    let exporter = app.makeExporter(renderer: try makeBlankFieldRenderer(), write: log.write)
    exporter.save()
    #expect(app.failures == ["No display is connected."])
    #expect(app.lines == ["still: failed: No display is connected."])
    #expect(log.urls.isEmpty)
    #expect(app.reveals.isEmpty)
    #expect(exporter.canSave)
}

@MainActor
@Test func aSaveWhileOneIsUnderWayIsIgnored() throws {
    let folder = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = FakeApp(folder: folder, displays: [builtIn])
    app.runsBackgroundInPlace = false
    let exporter = app.makeExporter(renderer: try makeBlankFieldRenderer())

    exporter.save()
    #expect(app.chooserCalls == 1)
    #expect(app.background.count == 1)
    #expect(exporter.isSaving)
    #expect(!exporter.canSave)

    exporter.save()
    #expect(app.chooserCalls == 1)
    #expect(app.displaysCalls == 1)
    #expect(app.background.count == 1)

    // The encode and the write finish, and the next save may start.
    app.background.removeFirst()()
    #expect(app.reveals.count == 1)
    #expect(!exporter.isSaving)
    #expect(exporter.canSave)

    exporter.save()
    #expect(app.chooserCalls == 2)
    #expect(app.background.count == 1)
}

@MainActor
@Test func aSaveWaitsForTheFolderAndIsUnderWayMeanwhile() throws {
    let app = FakeApp(folder: nil, displays: [builtIn])
    var pending: [@MainActor (URL?) -> Void] = []
    var collaborators = app.collaborators()
    collaborators.chooseFolder = { completion in pending.append(completion) }
    let exporter = StillExporter(
        renderer: try makeBlankFieldRenderer(), collaborators: collaborators, printsStats: false, output: { _ in }
    )
    exporter.save()
    #expect(pending.count == 1)
    #expect(!exporter.canSave)
    exporter.save()
    #expect(pending.count == 1)
    #expect(app.displaysCalls == 0)

    pending[0](nil)
    #expect(exporter.canSave)
}

@MainActor
@Test func nothingCanBeSavedWithoutARendererOrItsDistanceField() throws {
    for renderer in [nil, try makeRendererWithoutField()] {
        let app = FakeApp(folder: nil, displays: [builtIn])
        let exporter = app.makeExporter(renderer: renderer)
        #expect(!exporter.canSave)
        exporter.save()
        #expect(app.chooserCalls == 0)
        #expect(app.lines.isEmpty)
    }
}

@MainActor
@Test func aStillExporterWithoutStatsPrintsNothing() throws {
    let app = FakeApp(folder: nil, displays: [builtIn])
    let exporter = app.makeExporter(renderer: try makeBlankFieldRenderer(), printsStats: false)
    exporter.save()
    #expect(app.chooserCalls == 1)
    #expect(app.lines.isEmpty)
}

// MARK: - Stats lines

@Test func theStatsLinesSayWhatWasSavedAndWhatWentWrong() {
    let url = URL(filePath: "/tmp/Eye of the Universe - Built-in Display 3024x1964.png")
    let saved = StillExporter.SavedStill(
        name: "Eye of the Universe - Built-in Display 3024x1964.png", url: url, width: 3024, height: 1964,
        byteCount: 4_210_000, renderTime: 0.0061, writeTime: 0.48
    )
    #expect(StillExporter.statsLine(.saved(saved)) == "still: saved \"Eye of the Universe - Built-in Display "
        + "3024x1964.png\", 3024x1964, 4.2 MB, rendered in 6.1 ms, written in 480 ms")
    #expect(StillExporter.statsLine(.cancelled) == "still: cancelled")
    #expect(StillExporter.statsLine(.failed(reason: "No display is connected."))
        == "still: failed: No display is connected.")

    #expect(StillExporter.milliseconds(0.0001) == "0.1 ms")
    #expect(StillExporter.milliseconds(0.00994) == "9.9 ms")
    #expect(StillExporter.milliseconds(0.00996) == "10 ms")
    #expect(StillExporter.milliseconds(0.0125) == "13 ms")
    #expect(StillExporter.milliseconds(1.2344) == "1234 ms")
    #expect(StillExporter.megabytes(0) == "0.0 MB")
    #expect(StillExporter.megabytes(12_345_678) == "12.3 MB")
}

// MARK: - A full-size still

/// The environment variable naming a directory that the full-size still is written to and left in,
/// for looking at by eye. Unset, it goes to a temporary directory that is removed afterwards.
private let stillDumpVariable = "EYE_STILL_DUMP"

/// Renders and writes a still the size of a 14-inch MacBook Pro's display through the real encode
/// and write, at the depth the app uses and at the other one, and prints the sizes and times.
@MainActor
@Test func aFullSizeStillIsRenderedAndWritten() throws {
    let dump = ProcessInfo.processInfo.environment[stillDumpVariable].flatMap { $0.isEmpty ? nil : $0 }
    let folder: URL
    if let dump {
        folder = URL(filePath: dump, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } else {
        folder = try makeTemporaryDirectory()
    }
    defer {
        if dump == nil {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    let renderer = try makeStencilRenderer()
    let display = Display(name: "Built-in Display", pointSize: CGSize(width: 1512, height: 982), scale: 2)
    let app = FakeApp(folder: folder, displays: [display])
    let exporter = app.makeExporter(renderer: renderer, now: { ProcessInfo.processInfo.systemUptime })
    exporter.save()
    #expect(app.failures.isEmpty)
    let url = folder.appending(
        path: "Eye of the Universe - Built-in Display 3024x1964.png", directoryHint: .notDirectory
    )
    #expect(app.reveals == [[url]])
    let data = try Data(contentsOf: url)
    let png = try DecodedPNG(data)
    checkPNG(png, width: 3024, height: 1964, bitDepth: StillExporter.depth == .tenBit ? 16 : 8)
    let line = try #require(app.lines.first)
    #expect(line.hasPrefix("still: saved \"Eye of the Universe - Built-in Display 3024x1964.png\", 3024x1964, "))
    print("full-size still (\(StillExporter.depth)): \(data.count) bytes, \(line)")

    // The other depth, through the same pieces.
    let other: StillExporter.Depth = StillExporter.depth == .tenBit ? .eightBit : .tenBit
    let start = ProcessInfo.processInfo.systemUptime
    let pixels = try StillExporter.render(
        renderer: renderer, scene: Tuning.defaults.restScene, width: 3024, height: 1964, depth: other
    )
    let rendered = StillExporter.RenderedStill(
        name: "Eye of the Universe - Built-in Display 3024x1964 \(other).png",
        url: folder.appending(path: "Eye of the Universe - Built-in Display 3024x1964 \(other).png"),
        width: 3024,
        height: 1964,
        depth: other,
        pixels: pixels,
        renderTime: ProcessInfo.processInfo.systemUptime - start
    )
    let saved = try StillExporter.save(
        rendered, write: StillExporter.writeAtomically, now: { ProcessInfo.processInfo.systemUptime }
    )
    checkPNG(
        try DecodedPNG(Data(contentsOf: saved.url)), width: 3024, height: 1964, bitDepth: other == .tenBit ? 16 : 8
    )
    print("full-size still (\(other)): \(saved.byteCount) bytes, \(StillExporter.statsLine(.saved(saved)))")
}
