// The light pass: what the rays are made from, drawn at half resolution into an r16Float texture.
// Joined after Eye.metal, and the files before it, whose uniforms and helpers it uses.

// The core light's radius, as a share of the rim radius of the eye's core: it is widest around the
// core, where the pattern is densest.
constant float lightCoreShare = 0.75;
// The eye's own light where it covers the point, as a share of a ray's full brightness.
constant float lightEmission = 0.5;

// The light at one half-resolution pixel, which stands for the drawable position twice its own. Two
// parts: the eye's own emission where the eye is, and a soft core light, exp(-(r / (0.75 rimRadius))^2)
// with r the distance from the eye's centre, that shows only in the gaps of the pattern and is masked
// off in the hole like the glow. The point is read through the warp, as everything that reads the eye
// is, so the light, and the rays made from it, always agree with the eye.
//
// The eye's coverage takes one tap, with a ramp one half-resolution pixel wide: the rays spread the
// light along their length, so an edge any sharper would be lost on the way.
fragment float light_fragment(FullscreenVertexOut in [[stage_in]],
                              constant SceneUniforms &uniforms [[buffer(0)]],
                              texture2d<float> field [[texture(0)]],
                              sampler fieldSampler [[sampler(0)]]) {
    float2 p = warp(scene_position(2.0 * in.position.xy, uniforms), uniforms);
    float d = eye_distance(p, field, fieldSampler, uniforms);
    float s = uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel;
    float cover = saturate(0.5 - d * s * 0.5);
    float core = 0.0;
    if (uniforms.rimRadius > 0.0) {
        float r = eye_radius(p, uniforms);
        float x = r / (lightCoreShare * uniforms.rimRadius);
        core = exp(-x * x) * hole_mask(r, uniforms);
    }
    return core * (1.0 - cover) + lightEmission * cover;
}
