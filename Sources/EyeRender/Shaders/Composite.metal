// The composite pass: the eye drawn into the drawable.
// Joined after Scene.metal, whose uniforms and coordinate helpers it uses.

// For now a flat, hard-edged silhouette in one colour on black. The edge anti-aliasing, glow,
// rays, particles and dithering come in later steps.
fragment float4 composite_fragment(FullscreenVertexOut in [[stage_in]],
                                   constant SceneUniforms &uniforms [[buffer(0)]],
                                   texture2d<float> field [[texture(0)]],
                                   sampler fieldSampler [[sampler(0)]]) {
    float2 p = scene_position(in.position.xy, uniforms);
    float distance = eye_distance(p, field, fieldSampler, uniforms);
    float3 colour = distance < 0.0 ? uniforms.colour.rgb : float3(0.0);
    return float4(colour, 1.0);
}
