import AppKit
import CoreGraphics
import EyeCore
import EyeRender
import Foundation
import ImageIO
import Metal
import os
import UniformTypeIdentifiers

/// Saves one PNG of the rest pose per connected display into a folder the user chooses, for the
/// user to set as the system wallpaper by hand: the app never changes the system wallpaper.
///
/// Each still is drawn at the size the wallpaper view draws at for its display, in the live view's
/// format, so it matches what the desktop shows at rest. The stills are rendered on the main actor,
/// where the renderer lives; converting, encoding and writing them happen off it, so the wallpaper
/// keeps animating meanwhile. Only plain values cross to the background and back.
///
/// With `--stats` it prints, and it always logs, one line per file saved, a cancel and a failure.
@MainActor
final class StillExporter {
    /// Where stats lines go; standard output in the app.
    typealias Output = ListeningController.Output
    /// A monotonic clock in seconds. Read on the main actor and in the background, so it is `Sendable`.
    typealias Clock = @Sendable () -> Double
    /// Writes a file's data to a URL, replacing any file there. Runs in the background.
    typealias Writer = @Sendable (Data, URL) throws -> Void
    /// Runs `work` off the main actor. Injected, so tests run it in place or fire it by hand.
    typealias Background = @MainActor (_ work: @escaping @Sendable () -> Void) -> Void
    /// Runs `work` on the main actor, from the background. Injected, as `Background` is.
    typealias MainHop = @Sendable (_ work: @escaping @MainActor @Sendable () -> Void) -> Void

    /// A connected display, as much of it as a still needs.
    struct Display: Equatable, Sendable {
        var name: String
        var pointSize: CGSize
        var scale: CGFloat

        /// The size the wallpaper view draws at for this display, in pixels: not the panel's
        /// physical pixels, which a scaled resolution does not use.
        var pixelSize: (width: Int, height: Int) {
            let size = MetalView.drawableSize(for: pointSize, scale: scale)
            return (Int(size.width), Int(size.height))
        }
    }

    /// How many bits each channel of a still has. One switch, so falling back to 8 bits is a
    /// one-line change.
    enum Depth: Equatable, Sendable {
        /// Rendered in the live view's format, so the dither is the live view's, and saved as a
        /// 16-bit-per-channel PNG that keeps all ten bits.
        case tenBit
        /// Rendered in `.bgra8Unorm` and saved as an 8-bit PNG.
        case eightBit

        var pixelFormat: MTLPixelFormat {
            switch self {
            case .tenBit: MetalView.pixelFormat
            case .eightBit: .bgra8Unorm
            }
        }
    }

    /// The depth the stills are saved at.
    nonisolated static let depth: Depth = .tenBit

    /// What the exporter asks of the app. The real ones are supplied by the app delegate; tests
    /// supply fakes, so no panel, alert or Finder window is ever shown from them.
    struct Collaborators {
        /// The connected displays.
        var displays: @MainActor () -> [Display]
        /// The rest pose for the tuning in use.
        var restScene: @MainActor () -> SceneState
        /// Asks the user for a folder, and calls back with it, or with `nil` if they cancelled.
        var chooseFolder: @MainActor (_ completion: @escaping @MainActor (URL?) -> Void) -> Void
        var write: Writer
        /// Shows the files saved, all in one folder.
        var reveal: @MainActor ([URL]) -> Void
        /// Tells the user that the save failed, and why.
        var showFailure: @MainActor (_ reason: String) -> Void
        var runInBackground: Background
        var runOnMain: MainHop
        var now: Clock
    }

    /// Why a still could not be made or saved; its description is the reason the user is shown.
    enum StillError: Error, Equatable, CustomStringConvertible {
        case noDisplays
        case noTexture(width: Int, height: Int)
        case renderFailed(String)
        case encodeFailed(String)
        case writeFailed(name: String, reason: String)

        var description: String {
            switch self {
            case .noDisplays:
                "No display is connected."
            case let .noTexture(width, height):
                "Could not make a \(width)x\(height) texture to draw the still into."
            case let .renderFailed(reason):
                "Could not draw the still: \(reason)"
            case let .encodeFailed(reason):
                "Could not make the PNG: \(reason)"
            case let .writeFailed(name, reason):
                "Could not write \"\(name)\": \(reason)"
            }
        }
    }

    /// A still rendered on the main actor and on its way to the background, with its raw pixels:
    /// little-endian `UInt32`s in the depth's format.
    struct RenderedStill: Sendable {
        var name: String
        var url: URL
        var width: Int
        var height: Int
        var depth: Depth
        var pixels: [UInt32]
        /// How long the render took, in seconds.
        var renderTime: Double
    }

    /// A file saved.
    struct SavedStill: Equatable, Sendable {
        var name: String
        var url: URL
        var width: Int
        var height: Int
        var byteCount: Int
        /// How long the render took, in seconds.
        var renderTime: Double
        /// How long converting, encoding and writing took, in seconds.
        var writeTime: Double
    }

    /// What the background hands back: the files saved, and the failure that stopped it, if any.
    /// Files saved before a failure are kept.
    struct Outcome: Sendable {
        var saved: [SavedStill]
        var failure: String?
    }

    /// The stats and log lines.
    enum StatsEvent: Equatable {
        case saved(SavedStill)
        case cancelled
        case failed(reason: String)
    }

    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "still")

    private let renderer: Renderer?
    private let collaborators: Collaborators
    private let printsStats: Bool
    private let output: Output

    /// True from the moment a save starts, when the folder is asked for, until it has finished.
    private(set) var isSaving = false

    /// Without a renderer nothing can be saved.
    init(
        renderer: Renderer?,
        collaborators: Collaborators,
        printsStats: Bool,
        output: @escaping Output = ListeningController.writeToStandardOutput
    ) {
        self.renderer = renderer
        self.collaborators = collaborators
        self.printsStats = printsStats
        self.output = output
    }

    /// Whether a save can start now: there is a renderer, it has the distance field (without it
    /// every still would be black), and no save is under way.
    var canSave: Bool {
        guard let renderer else { return false }
        return renderer.hasDistanceField && !isSaving
    }

    /// Asks for a folder, renders the rest pose once per display, and saves the stills there in the
    /// background, then shows them in Finder, or tells the user why it failed. Does nothing unless
    /// `canSave`.
    func save() {
        guard canSave else { return }
        isSaving = true
        collaborators.chooseFolder { [weak self] folder in
            self?.folderChosen(folder)
        }
    }

    private func folderChosen(_ folder: URL?) {
        guard let folder else {
            emit(.cancelled)
            isSaving = false
            return
        }
        guard let renderer else {
            fail(StillError.renderFailed("there is no renderer").description)
            return
        }
        let displays = collaborators.displays()
        guard !displays.isEmpty else {
            fail(StillError.noDisplays.description)
            return
        }
        let scene = collaborators.restScene()
        let names = Self.fileNames(for: displays)
        let now = collaborators.now
        var stills: [RenderedStill] = []
        for (display, name) in zip(displays, names) {
            let (width, height) = display.pixelSize
            let start = now()
            do {
                let pixels = try Self.render(
                    renderer: renderer, scene: scene, width: width, height: height, depth: Self.depth
                )
                stills.append(RenderedStill(
                    name: name,
                    url: folder.appending(path: name, directoryHint: .notDirectory),
                    width: width,
                    height: height,
                    depth: Self.depth,
                    pixels: pixels,
                    renderTime: now() - start
                ))
            } catch {
                fail(Self.reason(error))
                return
            }
        }

        let rendered = stills
        let write = collaborators.write
        let runOnMain = collaborators.runOnMain
        let finish: @MainActor @Sendable (Outcome) -> Void = { [weak self] outcome in self?.finish(outcome) }
        collaborators.runInBackground {
            let outcome = Self.saveAll(rendered, write: write, now: now)
            runOnMain { finish(outcome) }
        }
    }

    /// Back on the main actor: reports each file saved, then reveals them all, or reports the failure.
    private func finish(_ outcome: Outcome) {
        for still in outcome.saved {
            emit(.saved(still))
        }
        if let failure = outcome.failure {
            fail(failure)
        } else {
            isSaving = false
            collaborators.reveal(outcome.saved.map(\.url))
        }
    }

    private func fail(_ reason: String) {
        emit(.failed(reason: reason))
        isSaving = false
        collaborators.showFailure(reason)
    }

    // MARK: - Rendering

    /// Renders `scene` at `width` x `height` in the depth's format and reads it back, one
    /// little-endian `UInt32` per pixel. Waits for the GPU: one still takes a few milliseconds.
    static func render(
        renderer: Renderer, scene: SceneState, width: Int, height: Int, depth: Depth
    ) throws -> [UInt32] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: depth.pixelFormat, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        // Shared storage, read straight back by the CPU: Apple silicon only, as the app is.
        descriptor.storageMode = .shared
        guard let texture = renderer.device.makeTexture(descriptor: descriptor) else {
            throw StillError.noTexture(width: width, height: height)
        }
        let commandBuffer = try renderer.encodeFrame(scene: scene, into: texture)
        commandBuffer.label = "Still"
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else {
            let reason = commandBuffer.error?.localizedDescription ?? "the command buffer did not complete"
            throw StillError.renderFailed(reason)
        }
        var pixels = [UInt32](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            texture.getBytes(
                buffer.baseAddress!,
                bytesPerRow: width * 4,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }
        return pixels
    }

    // MARK: - Converting, encoding and writing

    /// Converts, encodes and writes each still in turn, stopping at the first failure. Runs in the
    /// background.
    nonisolated static func saveAll(_ stills: [RenderedStill], write: Writer, now: Clock) -> Outcome {
        var saved: [SavedStill] = []
        for still in stills {
            do {
                saved.append(try save(still, write: write, now: now))
            } catch {
                return Outcome(saved: saved, failure: reason(error))
            }
        }
        return Outcome(saved: saved, failure: nil)
    }

    /// Converts, encodes and writes one still, timing the three together.
    nonisolated static func save(_ still: RenderedStill, write: Writer, now: Clock) throws -> SavedStill {
        let start = now()
        let data = try encodePNG(pixels: still.pixels, width: still.width, height: still.height, depth: still.depth)
        do {
            try write(data, still.url)
        } catch {
            throw StillError.writeFailed(name: still.name, reason: error.localizedDescription)
        }
        return SavedStill(
            name: still.name,
            url: still.url,
            width: still.width,
            height: still.height,
            byteCount: data.count,
            renderTime: still.renderTime,
            writeTime: now() - start
        )
    }

    /// The app's writer: atomic, so a failed write never leaves half a file, and it replaces a file
    /// of the same name without asking.
    nonisolated static func writeAtomically(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    /// A 10-bit code value widened to 16 bits by repeating its top bits below it, so 0 stays 0 and
    /// 1023 becomes 65535, and every step is as even as 10 bits allow.
    nonisolated static func sixteenBit(_ value: UInt32) -> UInt16 {
        let value = value & 0x3ff
        return UInt16((value << 6) | (value >> 4))
    }

    /// `bgr10a2Unorm` pixels as 16-bit red, green and blue, three values per pixel; the alpha is
    /// dropped. Each pixel has blue in bits 0-9, green in 10-19, red in 20-29 and alpha in 30-31.
    nonisolated static func rgb16(fromBGR10A2 pixels: [UInt32]) -> [UInt16] {
        var result = [UInt16](repeating: 0, count: pixels.count * 3)
        result.withUnsafeMutableBufferPointer { out in
            pixels.withUnsafeBufferPointer { source in
                for index in 0 ..< source.count {
                    let pixel = source[index]
                    out[index * 3] = sixteenBit(pixel >> 20)
                    out[index * 3 + 1] = sixteenBit(pixel >> 10)
                    out[index * 3 + 2] = sixteenBit(pixel)
                }
            }
        }
        return result
    }

    /// `bgra8Unorm` pixels, read as little-endian `UInt32`s, as 8-bit red, green and blue, three
    /// bytes per pixel; the alpha is dropped. Each pixel has blue in bits 0-7, green in 8-15, red
    /// in 16-23 and alpha in 24-31.
    nonisolated static func rgb8(fromBGRA8 pixels: [UInt32]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: pixels.count * 3)
        result.withUnsafeMutableBufferPointer { out in
            pixels.withUnsafeBufferPointer { source in
                for index in 0 ..< source.count {
                    let pixel = source[index]
                    out[index * 3] = UInt8(truncatingIfNeeded: pixel >> 16)
                    out[index * 3 + 1] = UInt8(truncatingIfNeeded: pixel >> 8)
                    out[index * 3 + 2] = UInt8(truncatingIfNeeded: pixel)
                }
            }
        }
        return result
    }

    /// The raw pixels of a still, in `depth`'s format, as a PNG: RGB without alpha, 16 or 8 bits
    /// per channel, tagged Display P3 as the live view's layer is.
    nonisolated static func encodePNG(pixels: [UInt32], width: Int, height: Int, depth: Depth) throws -> Data {
        guard width > 0, height > 0, pixels.count == width * height else {
            throw StillError.encodeFailed("\(pixels.count) pixels do not make a \(width)x\(height) image")
        }
        let bytes: Data
        let bitsPerComponent: Int
        var bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
        switch depth {
        case .tenBit:
            bytes = rgb16(fromBGR10A2: pixels).withUnsafeBytes { Data($0) }
            bitsPerComponent = 16
            // The values are in the machine's order, which on Apple silicon is little-endian.
            bitmapInfo.insert(CGBitmapInfo(rawValue: CGImageByteOrderInfo.order16Little.rawValue))
        case .eightBit:
            bytes = Data(rgb8(fromBGRA8: pixels))
            bitsPerComponent = 8
        }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3) else {
            throw StillError.encodeFailed("the Display P3 colour space is unavailable")
        }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: bitsPerComponent,
                  bitsPerPixel: bitsPerComponent * 3,
                  bytesPerRow: width * bitsPerComponent / 8 * 3,
                  space: space,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              )
        else {
            throw StillError.encodeFailed("could not make the image")
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ) else {
            throw StillError.encodeFailed("could not make a PNG destination")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw StillError.encodeFailed("ImageIO could not finish the PNG")
        }
        return data as Data
    }

    // MARK: - File names

    /// The file name for each of `displays`, in order: `Eye of the Universe - <name> <width>x<height>.png`.
    /// A slash or a colon in a display's name becomes a hyphen, since neither belongs in a file name,
    /// and a name left empty becomes `Display`. Two displays that would share a name are told apart
    /// by a number: the second and later get ` 2`, ` 3` and so on.
    nonisolated static func fileNames(for displays: [Display]) -> [String] {
        var used: Set<String> = []
        return displays.map { display in
            let (width, height) = display.pixelSize
            let stem = "\(AppIdentity.name) - \(sanitised(display.name)) \(width)x\(height)"
            var name = "\(stem).png"
            var number = 2
            while used.contains(name) {
                name = "\(stem) \(number).png"
                number += 1
            }
            used.insert(name)
            return name
        }
    }

    nonisolated static func sanitised(_ displayName: String) -> String {
        let replaced = displayName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return replaced.isEmpty ? "Display" : replaced
    }

    // MARK: - Stats lines

    /// Every event is logged; with `--stats` it is printed too.
    private func emit(_ event: StatsEvent) {
        let line = Self.statsLine(event)
        switch event {
        case .failed: Self.logger.error("\(line, privacy: .public)")
        case .saved, .cancelled: Self.logger.notice("\(line, privacy: .public)")
        }
        if printsStats {
            output(line)
        }
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        switch event {
        case let .saved(still):
            return "still: saved \"\(still.name)\", \(still.width)x\(still.height), \(megabytes(still.byteCount)), "
                + "rendered in \(milliseconds(still.renderTime)), written in \(milliseconds(still.writeTime))"
        case .cancelled:
            return "still: cancelled"
        case let .failed(reason):
            return "still: failed: \(reason)"
        }
    }

    /// A size in decimal megabytes, as Finder shows it, to one decimal place.
    nonisolated static func megabytes(_ byteCount: Int) -> String {
        String(format: "%.1f MB", Double(byteCount) / 1_000_000)
    }

    /// A time in milliseconds: to one decimal place below 10 ms, where a tenth still means something,
    /// and whole from there up.
    nonisolated static func milliseconds(_ seconds: Double) -> String {
        let tenths = (seconds * 10_000).rounded()
        return tenths < 100
            ? String(format: "%.1f ms", tenths / 10)
            : String(format: "%.0f ms", (seconds * 1000).rounded())
    }

    /// A failure's reason for the user and the log.
    nonisolated static func reason(_ error: any Error) -> String {
        (error as? StillError)?.description
            ?? (error as? RendererError)?.description
            ?? error.localizedDescription
    }

    // MARK: - The app's collaborators

    /// The connected displays, from `NSScreen`.
    static func screenDisplays() -> [Display] {
        NSScreen.screens.map { screen in
            Display(name: screen.localizedName, pointSize: screen.frame.size, scale: screen.backingScaleFactor)
        }
    }

    /// Asks for a folder with an open panel that chooses folders only and can make one.
    static func chooseFolderInPanel(_ completion: @escaping @MainActor (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Save"
        panel.message = "Choose a folder for the still images"
        // An accessory app has no Dock icon and is not active when its menu is used: without this
        // the panel would open behind the frontmost app's windows.
        NSApp.activate()
        panel.begin { response in
            completion(response == .OK ? panel.url : nil)
        }
    }

    /// Shows the files saved, selected in a Finder window.
    static func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Tells the user the save failed, and why.
    static func showFailureAlert(_ reason: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The still images could not be saved"
        alert.informativeText = reason
        NSApp.activate()
        alert.runModal()
    }

    /// Runs `work` on a global queue.
    static func runOnGlobalQueue(_ work: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    /// Runs `work` on the main queue.
    nonisolated static func runOnMainQueue(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { work() }
        }
    }
}
