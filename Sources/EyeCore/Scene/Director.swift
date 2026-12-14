import Foundation

/// Turns the audio features into the scene to draw, using the tuning values (PLAN 4.9).
///
/// Every quantity it drives is an idle floor plus an audio-driven part, so that silence gives the
/// rest pose with a slow idle wobble. So far it is driven by the loudness, the bass and the beats.
/// The flow and the wobble's strength follow the smoothed loudness, the swell, so that the eye does
/// not jolt with every hit; the glow and the rays' length follow the loudness directly, so that they
/// pulse with the music.
///
/// The bass drives the bulge directly, the punchy, local pulse at the centre, and the eye's size
/// through the smoothed bass, the breath, a rounder swell of the whole eye. Each beat launches a
/// ring, flashes the glow and fires a burst of sparks, all scaled by its strength. There are four
/// ring slots, and when all are taken a new ring replaces the weakest only if it is stronger, so a
/// faint beat never cuts a visible ring off. In silence there is no bulge, breath, ring or spark.
///
/// The gains are the calm ceilings: what full loudness, full bass or a full-strength beat adds when
/// the music is not dramatic (drama raises them at M5.3.3).
///
/// The wobble's speed is integrated through `Phase`, so a change of loudness changes how fast the
/// wobble moves without making it jump.
public struct Director: Sendable, Equatable {
    /// Each wobble layer's share of the wobble rate. They are of different sizes and one is
    /// reversed, so that the layers never move in step.
    public static let wobbleLayerRates = SIMD3<Double>(0.9, -1.3, 1.7)

    /// The tuning values the scene is made from. Whatever is set, the value kept is the clamped one,
    /// so every value the Director reads is in range. A new tuning takes effect at the next
    /// `update(features:by:)` with a positive step; setting it does not change `scene`, though the
    /// sparks' settings change at once.
    public var tuning: Tuning {
        didSet {
            tuning = tuning.clamped()
            restScene = tuning.restScene
            particles.settings = tuning.particleSettings
        }
    }

    /// The scene to draw.
    public private(set) var scene: SceneState
    /// The flow speed, in scene units a second: how fast the wobble's layers turn and the sparks
    /// move, and what the rays' shimmer will move at (M5.3.3).
    public private(set) var flowSpeed: Double
    /// The smoothed loudness, from 0 to 1.
    public private(set) var swell: Double
    /// The smoothed bass, raised to the bass curve, from 0 to 1: how far the eye has breathed out.
    public private(set) var breath: Double
    /// The flash, from 0 to 1: the strongest recent beat, fading with the flash decay.
    public private(set) var flash: Double

    /// A shockwave ring launched by a beat.
    private struct Ring: Sendable, Equatable {
        /// The time since the ring was launched, in seconds.
        var age: Double
        /// The ring's push at its crest when it was launched, in scene units.
        var launchStrength: Double
    }

    /// The rest pose of `tuning`, kept so that it is not rebuilt every frame.
    private var restScene: SceneState
    /// The phases of the wobble's three layers, in the order of `wobbleLayerRates`.
    private var phase0 = Phase()
    private var phase1 = Phase()
    private var phase2 = Phase()
    /// The four ring slots, in the order of the scene's: each empty or holding a ring.
    private var rings: [Ring?] = [nil, nil, nil, nil]
    /// The sparks.
    private var particles: ParticleSystem

    /// A Director in silence: no swell, breath or flash, the idle flow, the wobble's layers at 0, no
    /// rings and no sparks, and the scene the rest pose of `tuning` with the idle wobble. `seed`
    /// seeds the random values of the sparks.
    public init(tuning: Tuning = .defaults, seed: UInt64 = 1) {
        let tuning = tuning.clamped()
        self.tuning = tuning
        restScene = tuning.restScene
        swell = 0
        breath = 0
        flash = 0
        flowSpeed = tuning.flowIdle
        particles = ParticleSystem(seed: seed, settings: tuning.particleSettings)
        // Every property must be set before `makeScene` can be called; the rest pose stands in.
        scene = restScene
        scene = makeScene(loud: 0, thump: 0)
    }

    /// Moves the scene on by `step`, in seconds, with `features` the latest audio features. A step
    /// that is not finite, or not greater than 0, changes nothing, and a beat in it launches nothing.
    public mutating func update(features: AudioFeatures, by step: Double) {
        guard step.isFinite, step > 0 else {
            return
        }

        let level = Self.unitValue(features.level)
        let bass = Self.unitValue(features.bass)
        let beat = Self.unitValue(features.beat)

        // Loudness.
        let loud = pow(level, tuning.loudnessCurve)

        if tuning.loudnessSmoothing > 0 {
            swell += (loud - swell) * (1 - exp(-step / tuning.loudnessSmoothing))
        } else {
            swell = loud
        }
        swell = min(max(swell, 0), 1)

        flowSpeed = tuning.flowIdle + tuning.flowGain * swell

        let rates = Director.wobbleLayerRates
        phase0.advance(rate: rates[0] * tuning.wobbleRate * flowSpeed, by: step)
        phase1.advance(rate: rates[1] * tuning.wobbleRate * flowSpeed, by: step)
        phase2.advance(rate: rates[2] * tuning.wobbleRate * flowSpeed, by: step)

        // Bass.
        let thump = pow(bass, tuning.bassCurve)

        if tuning.breathSmoothing > 0 {
            breath += (thump - breath) * (1 - exp(-step / tuning.breathSmoothing))
        } else {
            breath = thump
        }
        breath = min(max(breath, 0), 1)

        // Rings.
        for index in rings.indices {
            guard var ring = rings[index] else { continue }
            ring.age += step
            rings[index] = ring.age >= tuning.ringLifetime ? nil : ring
        }
        if beat > 0, tuning.ringStrength * beat > 0 {
            launchRing(strength: tuning.ringStrength * beat)
        }

        // Flash.
        flash *= exp(-step / tuning.flashDecay)
        flash = max(flash, beat)
        flash = min(max(flash, 0), 1)

        // Sparks. The steady stream from the highs comes at M5.3.3.
        if beat > 0 {
            particles.burst(Int((tuning.burstCount * beat).rounded()))
        }
        particles.advance(by: Float(step), flowSpeed: Float(flowSpeed), emissionRate: 0)

        scene = makeScene(loud: loud, thump: thump)
    }

    /// `value` widened to `Double` and held between 0 and 1; a value that is not finite counts as 0.
    private static func unitValue(_ value: Float) -> Double {
        let value = Double(value)
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    /// Launches a ring whose push at its crest is `strength`, in scene units: into the first empty
    /// slot or, if there is none, in place of the weakest ring (the first of equals), but only if the
    /// new ring is stronger than it; otherwise the new ring is dropped.
    private mutating func launchRing(strength: Double) {
        let ring = Ring(age: 0, launchStrength: strength)
        if let empty = rings.firstIndex(where: { $0 == nil }) {
            rings[empty] = ring
            return
        }
        var weakest = 0
        var weakestStrength = Double.infinity
        for index in rings.indices {
            guard let held = rings[index] else { continue }
            let current = currentStrength(of: held)
            if current < weakestStrength {
                weakest = index
                weakestStrength = current
            }
        }
        if strength > weakestStrength {
            rings[weakest] = ring
        }
    }

    /// The push at the crest of `ring` now, in scene units: its launch strength, faded with the
    /// square of the share of its life it has left.
    private func currentStrength(of ring: Ring) -> Double {
        let f = max(1 - ring.age / tuning.ringLifetime, 0)
        return ring.launchStrength * f * f
    }

    /// The radius of `ring` now, in scene units.
    private func radius(of ring: Ring) -> Double {
        tuning.ringStartRadius + tuning.ringSpeed * ring.age
    }

    /// The rest pose with the wobble, the glow, the rays' length, the bulge, the eye's size, the rings
    /// and the sparks set for the loudness `loud` and the bass `thump`, both raised to their curves
    /// and from 0 to 1, and the current swell, phases, breath, flash, rings and sparks.
    private func makeScene(loud: Double, thump: Double) -> SceneState {
        var scene = restScene
        scene.wobbleStrength = Float(tuning.wobbleIdle + tuning.wobbleGain * swell)
        scene.wobblePhases = SIMD3(phase0.radians, phase1.radians, phase2.radians)
        scene.haloStrength = Float(tuning.haloStrength * (1 + tuning.glowGain * loud + tuning.flashGain * flash))
        scene.hazeStrength = Float(tuning.hazeStrength * (1 + tuning.glowGain * loud + tuning.flashGain * flash))
        scene.rayLength = Float(tuning.rayLength + tuning.rayLengthGain * loud)
        scene.bulge = Float(tuning.bulgeGain * thump)
        scene.eyeScale = Float(tuning.eyeScale * (1 + tuning.breathGain * breath))
        for index in rings.indices {
            if let ring = rings[index] {
                scene.ringRadii[index] = Float(radius(of: ring))
                scene.ringStrengths[index] = Float(currentStrength(of: ring))
            } else {
                scene.ringRadii[index] = 0
                scene.ringStrengths[index] = 0
            }
        }
        scene.sparks = particles.sparks()
        return scene
    }
}
