// The scene's uniforms and the coordinate mapping that every pass shares.
// Joined after Fullscreen.metal, whose include and namespace it relies on.

// Must match SceneUniforms in Renderer.swift: float2 is 8-byte aligned, uint and float 4-byte aligned
// and float4 16-byte aligned, so the offsets are 0, 8, 16, 24, 28, 32, 36, 40, 44 and 48, and the
// struct is 64 bytes in all.
struct SceneUniforms {
    float2 resolution;           // drawable size in pixels
    float2 artCentre;            // the eye's centre in source pixels
    float2 artSize;              // the distance field's size in source pixels
    float pixelsPerUnit;         // drawable pixels per scene unit
    float unitsPerSourcePixel;   // scene units per source pixel
    uint edgeSamples;            // taps across and down for the edge's coverage, 1 to 4
    float ditherStep;            // one code value of the target; 0 is no dither
    float glowStrength;          // the glow at the eye's edge, a fraction of the eye's brightness
    float glowRadius;            // the glow's wide part falls to 1/e over this, in source pixels
    float4 colour;               // rgb in linear light; a unused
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

// The glow's two parts: a tight halo that hugs the outline and a wide haze. Their shares of the glow
// at the edge, and the halo's radius as a fraction of the haze's.
constant float glowHaloShare = 0.45;
constant float glowHazeShare = 0.55;
constant float glowHaloRadiusRatio = 0.15;

// The glow at a point `d` source pixels from the eye's edge (eye_distance), as a fraction of the eye's
// own brightness in linear light: glowStrength at the edge and inside, falling away outside as the sum
// of two exponentials, so it follows every spike and gap of the outline. Computed from the distance
// field alone, it costs nothing beyond the tap the coverage takes.
static float eye_glow(float d, constant SceneUniforms &uniforms) {
    float strength = uniforms.glowStrength;
    if (strength <= 0.0) {
        return 0.0;
    }
    float outside = max(d, 0.0);
    float radius = uniforms.glowRadius;
    return strength * (glowHaloShare * exp(-outside / (glowHaloRadiusRatio * radius))
                       + glowHazeShare * exp(-outside / radius));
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
