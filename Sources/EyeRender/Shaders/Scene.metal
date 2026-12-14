// The scene's uniforms and the coordinate mapping that every pass shares.
// Joined after Fullscreen.metal, whose include and namespace it relies on.

// Must match SceneUniforms in Renderer.swift: float2 is 8-byte aligned, uint and float 4-byte aligned
// and float4 16-byte aligned, so the offsets are 0, 8, 16, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60, 64
// and 68, then 80 and 96 after padding to the float4s, and the struct is 112 bytes in all.
struct SceneUniforms {
    float2 resolution;           // drawable size in pixels
    float2 artCentre;            // the eye's centre in source pixels
    float2 artSize;              // the distance field's size in source pixels
    float pixelsPerUnit;         // drawable pixels per scene unit
    float unitsPerSourcePixel;   // scene units per source pixel
    uint edgeSamples;            // taps across and down for the edge's coverage, 1 to 4
    float ditherStep;            // one code value of the target; 0 is no dither
    float haloStrength;          // the halo at the eye's edge, a multiple of the glow colour
    float haloRadius;            // the halo falls to 1/e over this, in source pixels
    float hazeStrength;          // the haze's strength, a multiple of the glow colour
    float hazeRadius;            // the haze falls to 1/e over this away from the edge, in source pixels
    float hazeReach;             // and over this beyond rimRadius, in source pixels
    float rimRadius;             // the radius of the eye's core, in source pixels
    float holeRadius;            // the radius of the eye's hole, in source pixels; 0 is no mask
    float hazeOnset;             // the haze builds up over this away from the edge, in source pixels; 0 is none
    float4 colour;               // the eye's rgb in linear light; a unused
    float4 glowColour;           // the glow's rgb in linear light; a unused
};

// A drawable position (in.position.xy: pixel centres, top-left origin, y down) in scene units: the
// origin at the drawable's exact centre, 1.0 half its shorter side, y up. Pixels mirrored across a
// centre line get mirrored positions exactly.
static float2 scene_position(float2 pixel, constant SceneUniforms &uniforms) {
    float2 p = (pixel - 0.5 * uniforms.resolution) / uniforms.pixelsPerUnit;
    return float2(p.x, -p.y);
}

// A scene position in source pixels of the artwork: top-left origin, y down, the scene's origin
// on the eye's centre.
static float2 scene_to_source(float2 p, constant SceneUniforms &uniforms) {
    return uniforms.artCentre + float2(p.x, -p.y) / uniforms.unitsPerSourcePixel;
}

// The signed distance to the eye's edge at scene position p, in source pixels: negative inside the
// eye, positive outside. Texel i's centre is source position i + 0.5, so the field is read exactly
// where it was computed. The warp (M4.5) will displace p before this lookup.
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
// eye_distance at the pixel's centre, which the caller has taken and shares with the glow.
//
// With s drawable pixels per source pixel, the field's value times s is the distance to the edge in
// drawable pixels, and one tap's coverage is saturate(0.5 - d * s): a ramp one pixel wide however much
// the artwork is magnified. Drawn smaller than the artwork, one tap misses spikes thinner than a pixel,
// so the pixel is sampled on an N x N ordered grid (N = edgeSamples), each tap standing for a
// sub-pixel 1/N wide, and the coverage is the taps' mean. The warp (M4.5) will displace each tap's
// position, so the edge stays anti-aliased however the eye is bent.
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
            float d = eye_distance(scene_position(pixel + offset, uniforms), field, fieldSampler, uniforms);
            total += saturate(0.5 - d * s * taps);
        }
    }
    return total / (taps * taps);
}

// Where the glow comes back around the hole, as multiples of the hole's radius: nothing within the
// inner radius of the eye's centre is lit, and the glow returns smoothly by the outer one. The inner
// radius is the hole's own, so the hole stays fully black and the pattern around it keeps its glow;
// the outer one takes in the corners where the hole's outline bulges beyond its circle.
constant float glowMaskInner = 1.0;
constant float glowMaskOuter = 1.25;

// The glow at scene position p, `d` source pixels from the eye's edge (eye_distance at p), as a
// multiple of the glow colour in linear light. Two parts: a tight halo that hugs the whole outline,
// spokes included, and a wide haze. The haze builds up over its onset moving away from the edge, so
// it stays low in the narrow gaps of the eye's pattern, which would otherwise fill with light and
// wash the eye out, and it fades with distance beyond the rim of the eye's core, so it gathers
// around the core and leaves the spokes' far ends to the halo. Inside the eye d counts as 0, as at
// the edge. Within the hole the glow is masked off. Computed from the distance field and the
// position alone, it costs nothing beyond the tap the coverage takes.
//
// p is the position the centre tap reads the field at, so the glow and the eye stay together; the
// warp (M4.5) will decide which position that is.
static float eye_glow(float2 p, float d, constant SceneUniforms &uniforms) {
    if (uniforms.haloStrength <= 0.0 && uniforms.hazeStrength <= 0.0) {
        return 0.0;
    }
    float outside = max(d, 0.0);
    float r = length(scene_to_source(p, uniforms) - uniforms.artCentre);
    float halo = uniforms.haloStrength * exp(-outside / uniforms.haloRadius);
    float onset = uniforms.hazeOnset;
    float rise = onset > 0.0 ? 1.0 - exp(-outside / onset) : 1.0;
    float haze = uniforms.hazeStrength * rise * exp(-outside / uniforms.hazeRadius)
        * exp(-max(r - uniforms.rimRadius, 0.0) / uniforms.hazeReach);
    float hole = uniforms.holeRadius;
    float mask = hole > 0.0 ? smoothstep(glowMaskInner * hole, glowMaskOuter * hole, r) : 1.0;
    return (halo + haze) * mask;
}

// The soft shoulder on brightness (PLAN 4.12, "Brightness"): when the brightest channel passes a knee
// of 0.8, it is bent onto a curve that leaves the knee at the same slope and approaches 1 without
// reaching it, and all three channels are scaled by the same factor. A bright colour keeps its hue
// rather than clipping towards white, and output stays in standard dynamic range however much light
// adds up. Below the knee nothing changes. Mirrored by SceneUniforms.shoulder in Renderer.swift.
static float3 shoulder(float3 rgb) {
    float m = max(rgb.r, max(rgb.g, rgb.b));
    if (m <= 0.8) {
        return rgb;
    }
    float bent = 0.8 + 0.2 * (1.0 - exp(-(m - 0.8) / 0.2));
    return rgb * (bent / m);
}

// Linear light encoded with the sRGB transfer function, which Display P3 shares, per channel. The
// composite pass blends in linear light and encodes once, at the end.
static float3 encode_colour(float3 rgb) {
    float3 low = 12.92 * rgb;
    float3 high = 1.055 * pow(rgb, 1.0 / 2.4) - 0.055;
    return select(high, low, rgb <= 0.0031308);
}
