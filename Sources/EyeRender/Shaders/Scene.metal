// The scene's uniforms, the coordinate mapping and the colour helpers that every pass shares.
// Joined after Fullscreen.metal, whose include and namespace it relies on.

// Must match SceneUniforms in Renderer.swift: float2 is 8-byte aligned, uint and float 4-byte aligned
// and float4 16-byte aligned, so the offsets are 0, 8, 16, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60, 64,
// 68, 72 and 76, then 80, 96, 112, 128 and 144, the float4s, then 160, 164, 168, 172, 176, 180, 184
// and 188, then 192, a float4, then 208, 212, 216 and 220, then 224, 240, 256, 272, 288 and 304, the
// last float4s, and the struct is 320 bytes in all, a multiple of its alignment of 16, with no padding
// beyond the one unused float that brings the colour bands to a 16-byte boundary.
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
    float wobbleStrength;        // the wobble's largest displacement, in scene units; 0 is none
    float bulge;                 // the centre is magnified 1 + bulge times, 0 to 1; 0 is none
    float4 colour;               // the eye's rgb in linear light; a unused
    float4 glowColour;           // the glow's rgb in linear light; a unused
    float4 wobblePhases;         // the wobble's three layers' phases in radians, in x, y and z; w unused
    float4 ringRadii;            // the four rings' radii, in scene units
    float4 ringStrengths;        // each ring's push at its crest, in scene units; 0 is no ring
    float ringWidth;             // a ring's push falls to 1/e this far from its radius, in scene units
    float bulgeRadius;           // the bulge's extra magnification falls to 1/e here, in scene units
    float rayStrength;           // the rays' brightness for light of 1, a multiple of the glow colour; 0 is none
    float rayLength;             // how far the rays carry light, in scene units; 0 is none
    float rayOnset;              // the rays build up over this away from the edge, in source pixels; 0 is none
    float sparkStrength;         // the sparks' brightness for a spark of 1, a multiple of the glow colour; 0 is none
    float rayShimmer;            // the rays' shimmer's depth, 0 to 1, a share of their brightness; 0 is none
    float rayShimmerPhase;       // the shimmer's phase, in radians
    float4 emberColour;          // the embers' rgb in linear light; a unused
    float emberStrength;         // the embers' brightness for an ember of 1, a multiple of their colour; 0 is none
    float colourBandWidth;       // a band's share of the eye's colour falls to 1/e this far from its radius, in source pixels
    float beamStrength;          // the beams' brightness for a segment of 1, a multiple of their colour; 0 is none
    float padding0;              // unused, bringing the colour bands to a 16-byte boundary
    float4 colourBand0;          // the first colour band's rgb in linear light; a its strength, 0 to 1; 0 is no band
    float4 colourBand1;          // the second, likewise
    float4 colourBand2;          // the third, likewise
    float4 colourBand3;          // the fourth, likewise
    float4 colourBandRadii;      // the four bands' distances from the eye's centre, in source pixels
    float4 beamColour;           // the beams' rgb in linear light; a unused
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
// frame. The composite pass dithers with it and the ray pass jitters its steps with it.
static float dither_noise(uint2 pixel) {
    uint hash = lowbias32(pixel.x + lowbias32(pixel.y));
    return float(hash >> 8) * (1.0 / 16777216.0);
}
