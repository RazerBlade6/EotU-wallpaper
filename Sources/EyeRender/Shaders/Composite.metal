// The composite pass: the eye and its glow drawn into the drawable.
// Joined last, after Scene.metal, Warp.metal and Eye.metal, whose uniforms and helpers it uses.

// The lowbias32 integer hash: every bit of the input reaches every bit of the output.
static uint lowbias32(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

// Noise uniform in [0, 1), from the hash of a pixel's integer coordinates, from its top 24 bits, which
// a float holds exactly. It is fixed per pixel rather than animated, so a still scene is the same every
// frame.
static float dither_noise(uint2 pixel) {
    uint hash = lowbias32(pixel.x + lowbias32(pixel.y));
    return float(hash >> 8) * (1.0 / 16777216.0);
}

// Black, plus the glow, plus the eye in one colour, its edge anti-aliased from the distance field. The
// rays and particles come in later steps.
//
// In linear light the eye is drawn over the glow: colour * coverage + (1 - coverage) * glowColour * G,
// with G the glow's level, so the eye's own colour is unchanged where it covers the pixel and the glow,
// in its own colour, shows only where it does not. The pixel centre's position is warped once, and
// one tap there serves both. The
// result passes through the soft shoulder, is encoded once, and is dithered by up to half a code value
// either way (PLAN 4.12, "Banding"): the same offset in all three channels, so the dither adds no
// colour noise, and too small to move an exact code value, so black stays black.
fragment float4 composite_fragment(FullscreenVertexOut in [[stage_in]],
                                   constant SceneUniforms &uniforms [[buffer(0)]],
                                   texture2d<float> field [[texture(0)]],
                                   sampler fieldSampler [[sampler(0)]]) {
    float2 pixel = in.position.xy;
    float2 p = warp(scene_position(pixel, uniforms), uniforms);
    float centre = eye_distance(p, field, fieldSampler, uniforms);
    float coverage = eye_coverage(pixel, centre, field, fieldSampler, uniforms);
    float glow = eye_glow(p, centre, uniforms);
    float3 rgb = uniforms.colour.rgb * coverage + (1.0 - coverage) * uniforms.glowColour.rgb * glow;
    float3 encoded = encode_colour(shoulder(rgb));
    encoded += (dither_noise(uint2(pixel)) - 0.5) * uniforms.ditherStep;
    return float4(saturate(encoded), 1.0);
}
