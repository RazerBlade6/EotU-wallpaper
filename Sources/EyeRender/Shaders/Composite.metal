// The composite pass: the eye, its glow, its rays, the sparks, the embers and the beams drawn into the
// drawable.
// Joined last, after the files whose uniforms and helpers it uses.

// Black, plus the glow, the rays and the sparks, plus the eye in one colour, crossed by the colour
// bands, its edge anti-aliased from the distance field.
//
// In linear light the eye is drawn over the glow, the rays and the sparks: colour * coverage +
// (1 - coverage) * glowColour * (G + rays + sparks), with G the glow's level, so the eye's own colour
// is unchanged where it covers the pixel and the light around it, in the glow's colour, shows only
// where it does not. The pixel centre's position is warped once, and one tap there serves the
// coverage, the glow, the rays and the sparks.
//
// The rays are the ray pass's light, read from its half-resolution texture with linear filtering,
// times their strength. Like the glow they are masked off in the hole, and like the haze they build
// up over their onset moving away from the eye's edge, so the narrow gaps of the pattern and the eye's
// outline stay dark and the eye keeps its contrast. Without rays the texture is not read, and the
// pixel is what it was before there were rays.
//
// The sparks are the spark pass's light, read from its full-resolution texture at the pixel's own
// texel, times their strength, and masked off in the hole like the glow. They are not warped, as they
// are not part of the eye, but the hole's mask is taken where the eye is read, so the sparks never
// light the hole however the eye is bent. Without sparks the texture is not read, and the pixel is
// what it was before there were sparks.
//
// The embers are the spark pass's green channel, read at the same texel, and are light in their own
// colour rather than the glow's: (1 - coverage) * emberColour * emberStrength * embers, masked off in
// the hole as the sparks are, added before the shoulder, so they go through the same path as the rest
// of the light. Without embers the channel is not read, and the pixel is what it was before there were
// embers.
//
// The beams are the beam pass's light, laid over the artwork, and are read where the eye is read: at
// the warped position, in source pixels over the artwork's size, with linear filtering, so they bend
// with the warp and the eye's walls clip them, and only within the artwork's rectangle, outside which
// there is none, where a clamped read would smear the texture's border outward. They are light in
// their own colour, (1 - coverage) * beamColour * beamStrength * beams, masked off in the hole as the
// embers are and added with them, before the shoulder. Without beams the texture is not read, and the
// pixel is what it was before there were beams. They cast no rays.
//
// The colour bands change the eye's own colour and nothing else: the glow, the rays, the sparks and the
// embers keep theirs. Each band with a strength is mixed into the eye's colour in linear light, in slot
// order, by its strength times exp(-x * x), x being the distance from the eye's centre less the band's
// radius, over the bands' width. The distance is taken where the eye is read, so the bands bend with
// the warp. Without a band with a strength, or where the eye does not cover the pixel, the eye's colour
// is the scene's, and the pixel is what it was before there were colour bands.
//
// The result passes through the soft shoulder, is encoded once, and is dithered by up to half a code
// value either way (PLAN 4.12, "Banding"): the same offset in all three channels, so the dither adds
// no colour noise, and too small to move an exact code value, so black stays black.
fragment float4 composite_fragment(FullscreenVertexOut in [[stage_in]],
                                   constant SceneUniforms &uniforms [[buffer(0)]],
                                   texture2d<float> field [[texture(0)]],
                                   texture2d<float> rays [[texture(1)]],
                                   texture2d<float> sparks [[texture(2)]],
                                   texture2d<float> beams [[texture(3)]],
                                   sampler fieldSampler [[sampler(0)]]) {
    float2 pixel = in.position.xy;
    float2 p = warp(scene_position(pixel, uniforms), uniforms);
    float centre = eye_distance(p, field, fieldSampler, uniforms);
    float coverage = eye_coverage(pixel, centre, field, fieldSampler, uniforms);
    float light = eye_glow(p, centre, uniforms);
    if (uniforms.rayStrength > 0.0 && uniforms.rayLength > 0.0) {
        float outside = max(centre, 0.0);
        float onset = uniforms.rayOnset;
        float rise = onset > 0.0 ? 1.0 - exp(-outside / onset) : 1.0;
        // A drawable position P reads the half-resolution texture at P / (2 * its size).
        float2 at = pixel * (0.5 / float2(rays.get_width(), rays.get_height()));
        float gathered = rays.sample(fieldSampler, at).r;
        light += uniforms.rayStrength * gathered * hole_mask(eye_radius(p, uniforms), uniforms) * rise;
    }
    if (uniforms.sparkStrength > 0.0) {
        float summed = sparks.read(uint2(pixel)).r;
        light += uniforms.sparkStrength * summed * hole_mask(eye_radius(p, uniforms), uniforms);
    }
    float3 eye = uniforms.colour.rgb;
    float4 bands[4] = {uniforms.colourBand0, uniforms.colourBand1, uniforms.colourBand2, uniforms.colourBand3};
    bool anyBand = bands[0].a > 0.0 || bands[1].a > 0.0 || bands[2].a > 0.0 || bands[3].a > 0.0;
    if (anyBand && coverage > 0.0) {
        float r = eye_radius(p, uniforms);
        for (uint i = 0; i < 4; i++) {
            if (bands[i].a > 0.0) {
                float x = (r - uniforms.colourBandRadii[i]) / uniforms.colourBandWidth;
                eye = mix(eye, bands[i].rgb, bands[i].a * exp(-x * x));
            }
        }
    }
    float3 rgb = eye * coverage + (1.0 - coverage) * uniforms.glowColour.rgb * light;
    if (uniforms.emberStrength > 0.0) {
        float embers = sparks.read(uint2(pixel)).g * hole_mask(eye_radius(p, uniforms), uniforms);
        rgb += (1.0 - coverage) * uniforms.emberColour.rgb * (uniforms.emberStrength * embers);
    }
    if (uniforms.beamStrength > 0.0) {
        float2 source = scene_to_source(p, uniforms);
        float drawn = 0.0;
        if (all(source >= 0.0) && all(source <= uniforms.artSize)) {
            drawn = beams.sample(fieldSampler, source / uniforms.artSize).r;
        }
        float lit = drawn * hole_mask(eye_radius(p, uniforms), uniforms);
        rgb += (1.0 - coverage) * uniforms.beamColour.rgb * (uniforms.beamStrength * lit);
    }
    float3 encoded = encode_colour(shoulder(rgb));
    encoded += (dither_noise(uint2(pixel)) - 0.5) * uniforms.ditherStep;
    return float4(saturate(encoded), 1.0);
}
