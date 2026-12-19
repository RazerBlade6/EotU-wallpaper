import EyeCore
import EyeRender
import Foundation
import Metal

/// Makes the eye's distance field at launch and hands it to the renderer (PLAN 3.3), finds the
/// points on the eye's spokes that the embers are born on, and loads the routes through its maze
/// that the beams travel along.
///
/// Decoding the stencil, computing the field and finding the points take tens of milliseconds, so
/// they run off the main thread; only the texture is made on the main actor, where the renderer lives.
/// The windows exist and draw black until the field arrives, and stay black if it cannot be made.
/// The points are kept and handed to `onSpokePoints` once the field is ready.
///
/// The routes are baked into a bundled file, which is loaded off the main thread after the field
/// is made, outside its timings. They are kept and handed to `onMazeRoutes` with the points. If the
/// file is missing or does not decode, the routes stay empty and the field is delivered all the same.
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
    /// The routes through the eye's maze, in eye units: empty until the field is ready, and empty
    /// for good if they could not be loaded.
    private(set) var mazeRoutes: [MazeRoute] = []
    /// Called with `mazeRoutes` once the field is ready and the routes are loaded, on the main actor.
    var onMazeRoutes: (@MainActor ([MazeRoute]) -> Void)?

    private let renderer: Renderer
    private let device: any MTLDevice
    private let loadMask: @Sendable () throws -> AlphaMask
    private let loadMazeRoutes: @Sendable () throws -> [MazeRoute]
    private let printsStats: Bool
    private let launchStart: ContinuousClock.Instant
    private let output: @MainActor (String) -> Void
    private var task: Task<Void, Never>?

    /// `launchStart` is when launching began, which the stats line measures from. `loadMask`,
    /// `loadMazeRoutes` and `output` exist so that tests can feed in a failing stencil or routes file
    /// and catch the line.
    init(
        renderer: Renderer,
        device: any MTLDevice,
        loadMask: @escaping @Sendable () throws -> AlphaMask = EyeStencil.loadMask,
        loadMazeRoutes: @escaping @Sendable () throws -> [MazeRoute] = EyeStencil.loadMazeRoutes,
        printsStats: Bool = false,
        launchStart: ContinuousClock.Instant = ContinuousClock.now,
        output: @escaping @MainActor (String) -> Void = ListeningController.writeToStandardOutput
    ) {
        self.renderer = renderer
        self.device = device
        self.loadMask = loadMask
        self.loadMazeRoutes = loadMazeRoutes
        self.printsStats = printsStats
        self.launchStart = launchStart
        self.output = output
    }

    /// Starts making the field in the background. Only the first call does anything.
    func start() {
        guard state == .idle else { return }
        state = .loading
        let loadMask = loadMask
        let loadMazeRoutes = loadMazeRoutes
        task = Task {
            let (built, routes) = await Task.detached(priority: .userInitiated) {
                // The routes after the field, outside the field's own timings; a failure to load
                // them is kept apart from the field's.
                let built = Result { try EyeStencil.makeField(loadMask: loadMask) }
                let routes = Result { try loadMazeRoutes() }
                return (built, routes)
            }.value
            finish(built, routes: routes)
        }
    }

    /// Returns once the field is ready or has failed; at once if `start()` was never called.
    func waitUntilFinished() async {
        await task?.value
    }

    /// Back on the main actor: makes the texture and hands it to the renderer, then hands the points
    /// on the spokes to `onSpokePoints` and the routes through the maze to `onMazeRoutes`.
    private func finish(_ built: Result<StencilField, any Error>, routes: Result<[MazeRoute], any Error>) {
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
            deliver(routes)
        } catch {
            let reason = Self.describe(error)
            state = .failed(reason)
            Self.logger.error(
                "Could not make the distance field; the windows stay black: \(reason)"
            )
        }
    }

    /// Keeps the routes and hands them to `onMazeRoutes`; if they could not be loaded, logs why and
    /// leaves them empty. The app carries on without them either way.
    private func deliver(_ routes: Result<[MazeRoute], any Error>) {
        do {
            mazeRoutes = try routes.get()
            onMazeRoutes?(mazeRoutes)
        } catch {
            Self.logger.error("Could not load the maze routes; the eye has no beams: \(Self.describe(error))")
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
            ?? (error as? MazeRouteFileError)?.description
            ?? (error as? DistanceFieldTextureError)?.description
            ?? (error as? RendererError)?.description
            ?? error.localizedDescription
    }
}
