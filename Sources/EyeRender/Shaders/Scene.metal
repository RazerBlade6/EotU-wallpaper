// The scene's uniforms and the coordinate mapping that every pass shares.
// Joined after Fullscreen.metal, whose include and namespace it relies on.

// Must match SceneUniforms in Renderer.swift: float2 is 8-byte aligned, uint 4-byte aligned and float4
// 16-byte aligned, so the offsets are 0, 8, 16, 24, 28, 32 and 48, and the struct is 64 bytes in all.
struct SceneUniforms {
    float2 resolution;           // drawable size in pixels
    float2 artCentre;            // the eye's centre in source pixels
    float2 artSize;              // the distance field's size in source pixels
    float pixelsPerUnit;         // drawable pixels per scene unit
    float unitsPerSourcePixel;   // scene units per source pixel
    uint edgeSamples;            // taps across and down for the edge's coverage, 1 to 4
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
static float eye_distance(float2 p,
                          texture2d<float> field,
                          sampler fieldSampler,
                          constant SceneUniforms &uniforms) {
    float2 uv = scene_to_source(p, uniforms) / uniforms.artSize;
    return field.sample(fieldSampler, uv).r;
}

// How much of the drawable pixel centred on `pixel` the eye covers, from 0 to 1.
//
// With s drawable pixels per source pixel, the field's value times s is the distance to the edge in
// drawable pixels, and one tap's coverage is saturate(0.5 - d * s): a ramp one pixel wide however much
// the artwork is magnified. Drawn smaller than the artwork, one tap misses spikes thinner than a pixel,
// so the pixel is sampled on an N x N ordered grid (N = edgeSamples), each tap standing for a
// sub-pixel 1/N wide, and the coverage is the taps' mean. The warp (M4.5) will displace each tap's
// position, so the edge stays anti-aliased however the eye is bent.
static float eye_coverage(float2 pixel,
                          texture2d<float> field,
                          sampler fieldSampler,
                          constant SceneUniforms &uniforms) {
    float s = uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel;
    float centre = eye_distance(scene_position(pixel, uniforms), field, fieldSampler, uniforms) * s;
    // At least 1.5 pixels from the edge, no tap of the pixel can reach it: the pixel is wholly inside
    // or outside. Almost every pixel stops here, after one tap.
    if (abs(centre) >= 1.5) {
        return centre < 0.0 ? 1.0 : 0.0;
    }
    uint n = uniforms.edgeSamples;
    if (n <= 1) {
        return saturate(0.5 - centre);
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

// Linear light encoded with the sRGB transfer function, which Display P3 shares, per channel. The
// composite pass blends in linear light and encodes once, at the end.
static float3 encode_colour(float3 rgb) {
    float3 low = 12.92 * rgb;
    float3 high = 1.055 * pow(rgb, 1.0 / 2.4) - 0.055;
    return select(high, low, rgb <= 0.0031308);
}
