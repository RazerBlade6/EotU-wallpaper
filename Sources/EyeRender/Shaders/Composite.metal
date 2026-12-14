// The composite pass: the eye drawn into the drawable.
// Joined after Scene.metal, whose uniforms and coordinate helpers it uses.

// For now the eye alone, in one colour on black, its edge anti-aliased from the distance field. The
// colour is scaled by the coverage in linear light, which is what makes the edge look right, and
// encoded once, at the end. The glow, rays, particles and dithering come in later steps.
fragment float4 composite_fragment(FullscreenVertexOut in [[stage_in]],
                                   constant SceneUniforms &uniforms [[buffer(0)]],
                                   texture2d<float> field [[texture(0)]],
                                   sampler fieldSampler [[sampler(0)]]) {
    float coverage = eye_coverage(in.position.xy, field, fieldSampler, uniforms);
    return float4(encode_colour(uniforms.colour.rgb * coverage), 1.0);
}
