import EyeCore
import Foundation

/// The developer command `--bake-maze-routes <path>`: finds the routes through the stencil's maze
/// and writes them, as `MazeRouteFile` encodes them, for the app to ship.
///
/// The routes depend only on the stencil, so they are baked once, whenever it changes, by
/// `scripts/bake-maze-routes.sh`, rather than searched for at every launch. The bundled file is
/// `Resources/maze-routes.bin`, which `EyeStencil.loadMazeRoutes` reads.
enum MazeBake {
    /// The flag that runs the command, followed by the path to write to.
    static let flag = "--bake-maze-routes"

    /// Loads the stencil with `loadStencil`, checks it with `EyeStencil.validate`, makes its field,
    /// finds the routes and writes them to `url`, then prints a line with their count and the time
    /// the search took. Returns the process exit status: 0 if the file was written, 1 if not, in
    /// which case nothing is written and the reason is printed on standard error. A stencil with no
    /// route through its maze is a failure: shipping no routes would leave the eye without beams.
    static func run(to url: URL, loadStencil: () throws -> AlphaMask = EyeStencil.loadMask) -> Int32 {
        do {
            let mask = try EyeStencil.validate(loadStencil())
            let field = DistanceField(mask: mask)
            let clock = ContinuousClock()
            let start = clock.now
            let routes = MazePaths.routes(in: mask, field: field, geometry: EyeArt.geometry)
            let search = start.duration(to: clock.now)
            guard !routes.isEmpty else {
                return fail("the stencil has no route through its maze")
            }
            let data = MazeRouteFile.encode(routes)
            try data.write(to: url, options: .atomic)
            let firsts = routes.count { !$0.isAlternative }
            print(
                "bake: \(routes.count) maze routes (\(firsts) first, \(routes.count - firsts) second) "
                    + "written to \(url.path(percentEncoded: false)), \(data.count) bytes; "
                    + "search took \(String(format: "%.1f", search / .milliseconds(1))) ms"
            )
            return 0
        } catch {
            return fail(
                (error as? AlphaMaskError)?.description
                    ?? (error as? EyeStencilError)?.description
                    ?? error.localizedDescription
            )
        }
    }

    private static func fail(_ reason: String) -> Int32 {
        FileHandle.standardError.write(Data("bake: failed: \(reason)\n".utf8))
        return 1
    }
}
