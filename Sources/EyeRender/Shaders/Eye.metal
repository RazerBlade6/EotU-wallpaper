// The eye: its distance, its edge's coverage and its glow, read through the warp.
// Joined after Warp.metal, and Scene.metal before it, whose uniforms and helpers it uses.

// The signed distance to the eye's edge at scene position p, in source pixels: negative inside the
// eye, positive outside. p is the position to read at, already warped by the caller. Texel i's centre
// is source position i + 0.5, so the field is read exactly where it was computed.
//
// The display is larger than the artwork, so the glow asks for distances well beyond the field. There
// the position is clamped to the outermost texel centres, and the field's value at the clamped point
// grows by how far the position lies beyond it. That is continuous across the border and, by the
// triangle inequality, never understates how far the eye is, so the glow fades cleanly rather than
// repeating the border's value out to the screen's edge in streaks. Within the outermost texel
// centres it is the field's value alone.
static float eye_distance(float2 p,
                          texture2d<float> field,
                          sampler fieldSampler,
                          constant SceneUniforms &uniforms) {
    float2 source = scene_to_source(p, uniforms);
    float2 clamped = clamp(source, float2(0.5), uniforms.artSize - 0.5);
    return field.sample(fieldSampler, clamped / uniforms.artSize).r + length(source - clamped);
}

// How much of the drawable pixel centred on `pixel` the eye covers, from 0 to 1, given `centre`, the
// eye_distance at the pixel's centre's warped position, which the caller has taken and shares with
// the glow.
//
// With s drawable pixels per source pixel, the field's value times s is the distance to the edge in
// drawable pixels, and one tap's coverage is saturate(0.5 - d * s): a ramp one pixel wide however much
// the artwork is magnified. Drawn smaller than the artwork, one tap misses spikes thinner than a pixel,
// so the pixel is sampled on an N x N ordered grid (N = edgeSamples), each tap standing for a
// sub-pixel 1/N wide, and the coverage is the taps' mean. Each tap's position is warped before the
// field is read, so the edge stays anti-aliased however the eye is bent.
//
// The ramp keeps the one global s rather than the warp's local stretch: where the warp stretches or
// squeezes the eye a little, the ramp is a little wider or narrower than a pixel. That is accepted:
// the error is a fraction of a pixel's ramp, and taking the local stretch would cost more taps.
static float eye_coverage(float2 pixel,
                          float centre,
                          texture2d<float> field,
                          sampler fieldSampler,
                          constant SceneUniforms &uniforms) {
    float s = uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel;
    float edge = centre * s;
    // At least 1.5 pixels from the edge, no tap of the pixel can reach it: the pixel is wholly inside
    // or outside. Almost every pixel stops here, after one tap.
    if (abs(edge) >= 1.5) {
        return edge < 0.0 ? 1.0 : 0.0;
    }
    uint n = uniforms.edgeSamples;
    if (n <= 1) {
        return saturate(0.5 - edge);
    }
    float taps = float(n);
    float total = 0.0;
    for (uint j = 0; j < n; j++) {
        for (uint i = 0; i < n; i++) {
            float2 offset = (float2(float(i), float(j)) + 0.5) / taps - 0.5;
            float2 p = warp(scene_position(pixel + offset, uniforms), uniforms);
            float d = eye_distance(p, field, fieldSampler, uniforms);
            total += saturate(0.5 - d * s * taps);
        }
    }
    return total / (taps * taps);
}

// The distance from the eye's centre to where scene position p reads the eye, in source pixels. p is
// already warped, so whatever is masked or shaped by this distance moves with the eye.
static float eye_radius(float2 p, constant SceneUniforms &uniforms) {
    return length(scene_to_source(p, uniforms) - uniforms.artCentre);
}

// Where the glow comes back around the hole, as multiples of the hole's radius: nothing within the
// inner radius of the eye's centre is lit, and the glow returns smoothly by the outer one. The inner
// radius is the hole's own, so the hole stays fully black and the pattern around it keeps its glow;
// the outer one takes in the corners where the hole's outline bulges beyond its circle.
constant float glowMaskInner = 1.0;
constant float glowMaskOuter = 1.25;

// The hole's mask at distance r from the eye's centre, in source pixels: 0 within the hole, rising
// smoothly to 1 between glowMaskInner and glowMaskOuter hole radii, and 1 everywhere without a hole.
// The glow, the light the rays are made from and the rays themselves all take it, so none of them
// lights the hole.
static float hole_mask(float r, constant SceneUniforms &uniforms) {
    float hole = uniforms.holeRadius;
    return hole > 0.0 ? smoothstep(glowMaskInner * hole, glowMaskOuter * hole, r) : 1.0;
}

// The glow at scene position p, `d` source pixels from the eye's edge (eye_distance at p), as a
// multiple of the glow colour in linear light. Two parts: a tight halo that hugs the whole outline,
// spokes included, and a wide haze. The haze builds up over its onset moving away from the edge, so
// it stays low in the narrow gaps of the eye's pattern, which would otherwise fill with light and
// wash the eye out, and it fades with distance beyond the rim of the eye's core, so it gathers
// around the core and leaves the spokes' far ends to the halo. Inside the eye d counts as 0, as at
// the edge. Within the hole the glow is masked off. Computed from the distance field and the
// position alone, it costs nothing beyond the tap the coverage takes.
//
// p is the warped position the centre tap reads the field at, so the distance from the eye's centre,
// r, which sets the haze's reach and the hole's mask, is taken where the eye is read: the glow and
// the black hole move with the eye.
static float eye_glow(float2 p, float d, constant SceneUniforms &uniforms) {
    if (uniforms.haloStrength <= 0.0 && uniforms.hazeStrength <= 0.0) {
        return 0.0;
    }
    float outside = max(d, 0.0);
    float r = eye_radius(p, uniforms);
    float halo = uniforms.haloStrength * exp(-outside / uniforms.haloRadius);
    float onset = uniforms.hazeOnset;
    float rise = onset > 0.0 ? 1.0 - exp(-outside / onset) : 1.0;
    float haze = uniforms.hazeStrength * rise * exp(-outside / uniforms.hazeRadius)
        * exp(-max(r - uniforms.rimRadius, 0.0) / uniforms.hazeReach);
    return (halo + haze) * hole_mask(r, uniforms);
}
