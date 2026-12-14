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
        #expect(others == SceneState.rest, "\(seconds) s")
    }
}
