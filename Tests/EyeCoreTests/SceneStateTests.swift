import EyeCore
import Testing

@Test func restSceneIsTheArtworkAtItsRestSize() {
    #expect(SceneState.rest.eyeScale == 0.9)
    // #6644AA: 0x66, 0x44 and 0xAA are 102, 68 and 170 out of 255.
    #expect(SceneState.rest.colour == SIMD3<Float>(0.4, 4.0 / 15.0, 2.0 / 3.0))
    // The static soft glow of the rest pose.
    #expect(SceneState.rest.glowStrength == 0.22)
    #expect(SceneState.rest.glowRadius == 0.12)
}

@Test func sceneWithoutAGlowStrengthHasNoGlow() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1))
    #expect(scene.glowStrength == 0)
    #expect(scene.glowRadius == 0.12)
}

@Test func artGeometryCarriesTheStencilConstants() {
    let geometry = EyeArt.geometry
    #expect(geometry.width == EyeArt.width)
    #expect(geometry.height == EyeArt.height)
    #expect(geometry.centre == EyeArt.centre)
    #expect(geometry.radius == EyeArt.radius)
    #expect(EyeArt.radius == 930)
}
