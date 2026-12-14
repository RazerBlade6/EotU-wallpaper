@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

@Test func demoSceneIsTheRestPoseWithAMovingWobble() {
    let rates = [0.9, -1.3, 1.7]
    let turn = 2 * Double.pi

    let start = DemoScene.scene(at: 0)
    #expect(start.wobblePhases == .zero)

    for seconds in [0.0, 10, 1000.5] {
        let scene = DemoScene.scene(at: seconds)
        #expect(scene.wobbleStrength == 0.012)
        for layer in 0 ..< 3 {
            let phase = Double(scene.wobblePhases[layer])
            #expect(phase >= 0 && phase < turn, "\(seconds) s, layer \(layer): phase \(phase)")
            // Compared on the circle, so a value just under 2 pi and one just over 0 count as close.
            var expected = (seconds * rates[layer]).truncatingRemainder(dividingBy: turn)
            if expected < 0 { expected += turn }
            let apart = abs(phase - expected).truncatingRemainder(dividingBy: turn)
            let distance = min(apart, turn - apart)
            #expect(distance <= 1e-3, "\(seconds) s, layer \(layer): phase \(phase) against \(expected)")
        }
        // Every other field is the rest pose's.
        var others = scene
        others.wobbleStrength = SceneState.rest.wobbleStrength
        others.wobblePhases = SceneState.rest.wobblePhases
        others.ringRadii = SceneState.rest.ringRadii
        others.ringStrengths = SceneState.rest.ringStrengths
        others.ringWidth = SceneState.rest.ringWidth
        others.bulge = SceneState.rest.bulge
        others.bulgeRadius = SceneState.rest.bulgeRadius
        others.rayStrength = SceneState.rest.rayStrength
        others.rayLength = SceneState.rest.rayLength
        #expect(others == SceneState.rest, "\(seconds) s")
    }
}

@Test func demoSceneLaunchesARingEveryInterval() {
    /// Ring j's radius and strength at `seconds`, from its age.
    func expected(ring: Int, at seconds: Double) -> (radius: Float, strength: Float) {
        let age = seconds - 0.7 * Double(ring)
        return (Float(0.07 + 0.55 * age), Float(0.03 * (1 - age / 2.8) * (1 - age / 2.8)))
    }

    let start = DemoScene.scene(at: 0)
    #expect(start.ringRadii[0] == 0.07)
    #expect(start.ringStrengths[0] == 0.03)
    #expect(start.ringStrengths[1] == 0 && start.ringStrengths[2] == 0 && start.ringStrengths[3] == 0)

    // At 3 seconds rings 1 to 4 are alive, aged 2.3, 1.6, 0.9 and 0.2, in slots 1, 2, 3 and 0.
    let later = DemoScene.scene(at: 3)
    for (slot, ring) in [(0, 4), (3, 3), (2, 2), (1, 1)] {
        let ideal = expected(ring: ring, at: 3)
        #expect(abs(later.ringRadii[slot] - ideal.radius) <= 1e-5, "slot \(slot): radius \(later.ringRadii[slot]) against \(ideal.radius)")
        #expect(
            abs(later.ringStrengths[slot] - ideal.strength) <= 1e-5,
            "slot \(slot): strength \(later.ringStrengths[slot]) against \(ideal.strength)"
        )
        #expect(later.ringStrengths[slot] > 0, "slot \(slot) holds no ring")
    }

    for step in 0 ... 200 {
        let seconds = Double(step) * 0.1
        let scene = DemoScene.scene(at: seconds)
        #expect(scene.ringWidth == 0.07)
        for slot in 0 ..< 4 {
            #expect(scene.ringStrengths[slot] >= 0 && scene.ringStrengths[slot] <= 0.03, "\(seconds) s, slot \(slot): \(scene.ringStrengths)")
            #expect(scene.ringRadii[slot] >= 0.07, "\(seconds) s, slot \(slot): \(scene.ringRadii)")
        }
    }
}

@Test func demoSceneBulgesWithEachLaunch() {
    /// The bulge's formula: 0.18 exp(-a / 0.25), a the time since the newest launch.
    func expected(at seconds: Double) -> Float {
        let since = seconds - 0.7 * (seconds / 0.7).rounded(.down)
        return Float(0.18 * exp(-since / 0.25))
    }
    #expect(DemoScene.scene(at: 0).bulge == 0.18)
    for seconds in [0.35, 3.0] {
        let bulge = DemoScene.scene(at: seconds).bulge
        #expect(abs(bulge - expected(at: seconds)) <= 1e-5, "\(seconds) s: bulge \(bulge) against \(expected(at: seconds))")
    }
    for step in 0 ... 200 {
        let seconds = Double(step) * 0.1
        let scene = DemoScene.scene(at: seconds)
        #expect(scene.bulge >= 0 && scene.bulge <= 0.18, "\(seconds) s: bulge \(scene.bulge)")
        #expect(scene.bulgeRadius == 0.3)
    }
}

@Test func demoScenesRaysPulseWithEachLaunch() {
    /// The rays' formulas: 0.15 + 0.3 exp(-a / 0.4) and 0.3 + 0.25 exp(-a / 0.6), a the time since
    /// the newest launch.
    func expected(at seconds: Double) -> (strength: Float, length: Float) {
        let since = seconds - 0.7 * (seconds / 0.7).rounded(.down)
        return (Float(0.15 + 0.3 * exp(-since / 0.4)), Float(0.3 + 0.25 * exp(-since / 0.6)))
    }
    // Between launches they settle on the rest pose's.
    #expect(Float(DemoScene.rayStrengthBase) == SceneState.rest.rayStrength)
    #expect(Float(DemoScene.rayLengthBase) == SceneState.rest.rayLength)

    let start = DemoScene.scene(at: 0)
    #expect(start.rayStrength == 0.45)
    #expect(start.rayLength == 0.55)
    for seconds in [0.35, 3.0] {
        let scene = DemoScene.scene(at: seconds)
        let ideal = expected(at: seconds)
        #expect(abs(scene.rayStrength - ideal.strength) <= 1e-5, "\(seconds) s: strength \(scene.rayStrength) against \(ideal.strength)")
        #expect(abs(scene.rayLength - ideal.length) <= 1e-5, "\(seconds) s: length \(scene.rayLength) against \(ideal.length)")
    }
    for step in 0 ... 200 {
        let scene = DemoScene.scene(at: Double(step) * 0.1)
        #expect(scene.rayOnset == SceneState.rest.rayOnset)
    }
}

// MARK: - The demo animation

@MainActor
@Test func demoAnimationKeepsAStreamOfSparks() {
    let animation = DemoAnimation()
    var most = 0
    for frame in 0 ... 300 {
        _ = animation.scene(at: Double(frame) / 60)
        most = max(most, animation.particleCount)
    }
    #expect(most <= 4096)
    #expect(animation.particleCount >= 200 && animation.particleCount <= 1040, "\(animation.particleCount) sparks")
}

@MainActor
@Test func demoAnimationIsTheDemoSceneWithSparks() {
    let first = DemoAnimation(seed: 5)
    let second = DemoAnimation(seed: 5)
    var unequal = 0
    var notTheDemo = 0
    for frame in 0 ... 300 {
        let seconds = Double(frame) / 60
        let scene = first.scene(at: seconds)
        if second.scene(at: seconds) != scene { unequal += 1 }
        var bare = scene
        bare.sparks = []
        if bare != DemoScene.scene(at: seconds) { notTheDemo += 1 }
    }
    #expect(unequal == 0, "\(unequal) scenes differ")
    #expect(notTheDemo == 0, "\(notTheDemo) scenes are not the demo scene with sparks")
    #expect(DemoScene.scene(at: 1).sparkStrength == SceneState.rest.sparkStrength)
}

@MainActor
@Test func demoAnimationNeverStepsBackwardsOrTooFar() {
    /// An animation called every 1/60 s up to 0.75 s, within the second ring's interval.
    func history() -> DemoAnimation {
        let animation = DemoAnimation(seed: 3)
        for frame in 0 ... 45 {
            _ = animation.scene(at: Double(frame) / 60)
        }
        return animation
    }
    let last = 45.0 / 60

    // An earlier time changes no spark.
    let backwards = history()
    let before = backwards.scene(at: last).sparks
    #expect(!before.isEmpty)
    #expect(backwards.scene(at: last - 0.3).sparks == before)

    // Ten seconds on moves the sparks no further than a tenth of a second on. Both start from the
    // same sparks, which keep their places in storage: none is near enough the reach to die, and a
    // burst or emission only adds sparks after them.
    let short = history()
    let long = history()
    let start = short.scene(at: last).sparks
    #expect(long.scene(at: last).sparks == start)
    let shortSparks = short.scene(at: last + 0.1).sparks
    let longSparks = long.scene(at: last + 10).sparks
    #expect(shortSparks.count >= start.count && longSparks.count >= start.count)
    var further = 0
    var longest: Float = 0
    for index in start.indices {
        func moved(_ sparks: [Spark]) -> Float {
            let offset = sparks[index].head - start[index].head
            return (offset * offset).sum().squareRoot()
        }
        longest = max(longest, moved(longSparks))
        if moved(longSparks) > moved(shortSparks) + 1e-6 { further += 1 }
    }
    #expect(further == 0, "\(further) of \(start.count) sparks moved further")
    // The fastest spark at the fastest flow, for the longest step.
    #expect(longest <= 1.4 * 0.8 * 0.1 + 1e-5, "a spark moved \(longest)")
}
