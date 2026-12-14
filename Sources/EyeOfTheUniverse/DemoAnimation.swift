import EyeCore
import Foundation

/// The demo scene with particles: `DemoScene`, which is a pure function of the time, plus sparks that
/// a `ParticleSystem` moves on from call to call, so that the sparks can be seen in motion with
/// `--demo` before the Director exists. Each ring's launch sends out a burst, a steady stream flows
/// between launches, and the flow surges with each launch and settles back. Temporary: the Director
/// replaces it at M5.4.
@MainActor
final class DemoAnimation {
    /// The steady stream's rate, in sparks a second.
    static let emissionRate: Float = 80
    /// How many sparks each ring's launch sends out at once.
    static let burstCount = 80
    /// The longest step the particles are moved on by, in seconds, so that a long pause, such as the
    /// app being hidden, does not throw every spark off the screen at once.
    static let maximumStep = 0.1

    /// The flow speed, in scene units a second, `sinceLaunch` seconds after the newest ring's launch:
    /// 0.8 at the launch, settling to 0.4.
    static func flowSpeed(sinceLaunch: Double) -> Float {
        Float(0.4 + 0.4 * exp(-sinceLaunch / 0.4))
    }

    private var particles: ParticleSystem
    /// The time and the ring launch index of the last call, `nil` before the first.
    private var last: (seconds: Double, launch: Int)?

    /// How many sparks are alive.
    var particleCount: Int { particles.count }

    init(seed: UInt64 = 1) {
        particles = ParticleSystem(seed: seed)
    }

    /// The scene `seconds` after launch: `DemoScene.scene(at:)` with the sparks.
    ///
    /// The particles are moved on by the time since the last call, but by no more than `maximumStep`,
    /// and not at all on the first call or when the time has gone backwards. A ring launched since the
    /// last call, or the first call, sends out a burst first.
    func scene(at seconds: Double) -> SceneState {
        let launch = DemoScene.launchIndex(at: seconds)
        var step = 0.0
        if let last {
            step = min(max(seconds - last.seconds, 0), Self.maximumStep)
        }
        if last.map({ launch > $0.launch }) ?? true {
            particles.burst(Self.burstCount)
        }
        if step > 0 {
            particles.advance(
                by: Float(step),
                flowSpeed: Self.flowSpeed(sinceLaunch: DemoScene.sinceLaunch(at: seconds)),
                emissionRate: Self.emissionRate
            )
        }
        last = (seconds, launch)

        var scene = DemoScene.scene(at: seconds)
        scene.sparks = particles.sparks()
        return scene
    }
}
