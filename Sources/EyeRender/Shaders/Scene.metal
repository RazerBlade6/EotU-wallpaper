// The scene's uniforms and the coordinate mapping that every pass shares.
// Joined after Fullscreen.metal, whose include and namespace it relies on.

// Must match SceneUniforms in Renderer.swift: float2 is 8-byte aligned and float4 16-byte aligned,
// so the offsets are 0, 8, 16, 24, 28 and 32, and the struct is 48 bytes in all.
struct SceneUniforms {
    float2 resolution;           // drawable size in pixels
    float2 artCentre;            // the eye's centre in source pixels
    float2 artSize;              // the distance field's size in source pixels
    float pixelsPerUnit;         // drawable pixels per scene unit
    float unitsPerSourcePixel;   // scene units per source pixel
    float4 colour;               // rgb; a unused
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
