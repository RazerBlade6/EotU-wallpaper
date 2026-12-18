import EyeCore
import EyeRender
import Foundation
import Metal

/// Makes the eye's distance field at launch and hands it to the renderer (PLAN 3.3), and finds the
/// points on the eye's spokes that the embers are born on.
///
/// Decoding the stencil, computing the field and finding the points take tens of milliseconds, so
/// they run off the main thread; only the texture is made on the main actor, where the renderer lives.
/// The windows exist and draw black until the field arrives, and stay black if it cannot be made.
/// The points are kept and handed to `onSpokePoints` once the field is ready.
@MainActor
final class DistanceFieldLoader {
    enum State: Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    private static let logger = AppLog(category: "render")

    private(set) var state: State = .idle
    /// The points on the eye's spokes, in eye units: empty until the field is ready.
    private(set) var spokePoints: [SIMD2<Float>] = []
    /// Called with `spokePoints` once the field is ready, on the main actor.
    var onSpokePoints: (@MainActor ([SIMD2<Float>]) -> Void)?

    private let renderer: Renderer
    private let device: any MTLDevice
    private let loadMask: @Sendable () throws -> AlphaMask
    private let printsStats: Bool
    private let launchStart: ContinuousClock.Instant
    private let output: @MainActor (String) -> Void
    private var task: Task<Void, Never>?

    /// `launchStart` is when launching began, which the stats line measures from. `loadMask` and
    /// `output` exist so that tests can feed in a failing stencil and catch the line.
    init(
        renderer: Renderer,
        device: any MTLDevice,
        loadMask: @escaping @Sendable () throws -> AlphaMask = EyeStencil.loadMask,
        printsStats: Bool = false,
        launchStart: ContinuousClock.Instant = ContinuousClock.now,
        output: @escaping @MainActor (String) -> Void = ListeningController.writeToStandardOutput
    ) {
        self.renderer = renderer
        self.device = device
        self.loadMask = loadMask
        self.printsStats = printsStats
        self.launchStart = launchStart
        self.output = output
    }

    /// Starts making the field in the background. Only the first call does anything.
    func start() {
        guard state == .idle else { return }
        state = .loading
        let loadMask = loadMask
        task = Task {
            let built = await Task.detached(priority: .userInitiated) {
                Result { try EyeStencil.makeField(loadMask: loadMask) }
            }.value
            finish(built)
        }
    }

    /// Returns once the field is ready or has failed; at once if `start()` was never called.
    func waitUntilFinished() async {
        await task?.value
    }

    /// Back on the main actor: makes the texture and hands it to the renderer, then hands the points
    /// on the spokes to `onSpokePoints`.
    private func finish(_ built: Result<StencilField, any Error>) {
        let clock = ContinuousClock()
        do {
            let stencil = try built.get()
            let textureStart = clock.now
            let texture = try DistanceFieldTexture.make(from: stencil.field, device: device)
            try renderer.setDistanceField(texture)
            let end = clock.now
            state = .ready
            spokePoints = stencil.spokePoints
            onSpokePoints?(stencil.spokePoints)
            if printsStats {
                output(Self.statsLine(
                    decode: stencil.decode,
                    transform: stencil.transform,
                    texture: textureStart.duration(to: end),
                    intoLaunch: launchStart.duration(to: end)
                ))
            }
        } catch {
            let reason = Self.describe(error)
            state = .failed(reason)
            Self.logger.error(
                "Could not make the distance field; the windows stay black: \(reason)"
            )
        }
    }

    /// The `--stats` line: the time to make the field, step by step, and how far into launch it was
    /// ready to draw.
    nonisolated static func statsLine(
        decode: Duration,
        transform: Duration,
        texture: Duration,
        intoLaunch: Duration
    ) -> String {
        func milliseconds(_ duration: Duration) -> String {
            String(format: "%.1f", duration / .milliseconds(1))
        }
        return "distance field: made in \(milliseconds(decode + transform + texture)) ms "
            + "(decode \(milliseconds(decode)), transform \(milliseconds(transform)), "
            + "texture \(milliseconds(texture))), ready \(milliseconds(intoLaunch)) ms into launch"
    }

    private static func describe(_ error: any Error) -> String {
        (error as? AlphaMaskError)?.description
            ?? (error as? EyeStencilError)?.description
            ?? (error as? DistanceFieldTextureError)?.description
            ?? (error as? RendererError)?.description
            ?? error.localizedDescription
    }
}
