import EyeCore
import Testing

@Test func restSceneIsTheArtworkAtItsRestSize() {
    let rest = SceneState.rest
    #expect(rest.eyeScale == 0.9)
    // #6644AA: 0x66, 0x44 and 0xAA are 102, 68 and 170 out of 255.
    #expect(rest.colour == SIMD3<Float>(0.4, 4.0 / 15.0, 2.0 / 3.0))
    // The static soft glow of the rest pose, in its own colour: sRGB #9C92FF in Display P3.
    #expect(rest.glowColour == SIMD3<Float>(0.605, 0.574, 0.972))
    #expect(SceneState.restGlowColour == rest.glowColour)
    #expect(rest.haloStrength == 0.035)
    #expect(rest.haloRadius == 0.018)
    #expect(rest.hazeStrength == 0.17)
    #expect(rest.hazeRadius == 0.10)
    #expect(rest.hazeOnset == 0.03)
    #expect(rest.hazeReach == 0.15)
}

@Test func sceneWithoutGlowStrengthsHasNoGlow() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1))
    #expect(scene.haloStrength == 0)
    #expect(scene.hazeStrength == 0)
    #expect(scene.glowColour == SceneState.restGlowColour)
    #expect(scene.haloRadius == 0.018)
    #expect(scene.hazeRadius == 0.10)
    #expect(scene.hazeOnset == 0)
    #expect(scene.hazeReach == 0.15)
}

@Test func artGeometryCarriesTheStencilConstants() {
    let geometry = EyeArt.geometry
    #expect(geometry.width == EyeArt.width)
    #expect(geometry.height == EyeArt.height)
    #expect(geometry.centre == EyeArt.centre)
    #expect(geometry.radius == EyeArt.radius)
    #expect(EyeArt.radius == 930)
    #expect(geometry.holeRadius == 69)
    #expect(geometry.rimRadius == 270)
    #expect(geometry.holeRadius == EyeArt.holeRadius)
    #expect(geometry.rimRadius == EyeArt.rimRadius)
}

@Test func sceneWithoutAWobbleIsUndistorted() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1))
    #expect(scene.wobbleStrength == 0)
    #expect(scene.wobblePhases == .zero)
    // The rest pose has no wobble either.
    #expect(SceneState.rest.wobbleStrength == 0)
    #expect(SceneState.rest.wobblePhases == .zero)
}

@Test func sceneWithoutRingsHasNone() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1))
    #expect(scene.ringRadii == .zero)
    #expect(scene.ringStrengths == .zero)
    #expect(scene.ringWidth == 0.07)
    // The rest pose has no rings either.
    #expect(SceneState.rest.ringRadii == .zero)
    #expect(SceneState.rest.ringStrengths == .zero)
    #expect(SceneState.rest.ringWidth == 0.07)
}

@Test func sceneWithoutABulgeHasNone() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1))
    #expect(scene.bulge == 0)
    #expect(scene.bulgeRadius == 0.3)
    // The rest pose has no bulge either.
    #expect(SceneState.rest.bulge == 0)
    #expect(SceneState.rest.bulgeRadius == 0.3)
}

@Test func sceneWithoutARayStrengthHasNoRays() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1))
    #expect(scene.rayStrength == 0)
    #expect(scene.rayLength == 0.3)
    #expect(scene.rayOnset == 0)
    // The rest pose has its rays at their minimum.
    #expect(SceneState.rest.rayStrength == 0.15)
    #expect(SceneState.rest.rayLength == 0.3)
    #expect(SceneState.rest.rayOnset == 0.03)
}

@Test func sceneWithoutSparksHasNone() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1))
    #expect(scene.sparks.isEmpty)
    #expect(scene.sparkStrength == 0)
    // The rest pose has no particles, and the strength sparks are drawn at when there are some.
    #expect(SceneState.rest.sparks.isEmpty)
    #expect(SceneState.rest.sparkStrength == 1.5)
}
