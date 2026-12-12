// Temporary test pattern, replaced by the real renderer at M4.
// Joined after Fullscreen.metal, whose include, namespace and FullscreenVertexOut it relies on.

// Must match TestPatternUniforms in TestPatternRenderer.swift: time at offset 0,
// resolution at offset 8 (float2 is 8-byte aligned), 16 bytes in all.
struct TestPatternUniforms {
    float time;          // seconds, already wrapped to the orbit period on the CPU
    float2 resolution;   // drawable size in pixels
};

constant float kTestPatternOrbitPeriod = 4.0;   // seconds per revolution of the dot
constant float kTestPatternOrbitRadius = 0.5;
constant float kTestPatternDotRadius = 0.03;
constant float kTestPatternGlowRadius = 1.2;     // where the glow reaches zero
constant float kTestPatternGlowPeak = 0.3;       // peak of the brightest channel
// #6644AA scaled so that its brightest channel is 1.
constant float3 kTestPatternViolet = float3(0.6, 0.4, 1.0);
constant float3 kTestPatternLavender = float3(0.85, 0.8, 1.0);

// A well-mixed 32-bit integer hash (lowbias32), so the dither has no visible structure.
static uint test_pattern_hash(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

// Uniform noise in [0, 1) for one pixel.
static float test_pattern_noise(uint2 pixel) {
    uint h = test_pattern_hash(pixel.x + test_pattern_hash(pixel.y));
    return float(h >> 8) * (1.0 / 16777216.0);
}

fragment float4 test_pattern_fragment(FullscreenVertexOut in [[stage_in]],
                                      constant TestPatternUniforms &uniforms [[buffer(0)]]) {
    // Eye-centred units (PLAN 4.10): origin at the drawable's centre, 1.0 = half the shorter side,
    // y pointing up. in.position.xy is the pixel centre, so mirrored pixels get mirrored p exactly.
    float2 resolution = uniforms.resolution;
    float scale = 0.5 * min(resolution.x, resolution.y);
    float2 p = (in.position.xy - 0.5 * resolution) / scale;
    p.y = -p.y;

    // A long, dark violet gradient on black: the banding test case.
    float t = saturate(1.0 - length(p) / kTestPatternGlowRadius);
    float glow = t * t * (3.0 - 2.0 * t);
    float3 color = kTestPatternViolet * (kTestPatternGlowPeak * glow);

    // The orbiting dot, at a steady rate, so dropped or doubled frames show as stutter.
    float angle = 2.0 * M_PI_F * fract(uniforms.time / kTestPatternOrbitPeriod);
    float2 dotCentre = kTestPatternOrbitRadius * float2(cos(angle), sin(angle));
    float dotDistance = length(p - dotCentre);
    float dotCoverage = 1.0 - smoothstep(kTestPatternDotRadius * 0.6, kTestPatternDotRadius * 1.2, dotDistance);
    color = mix(color, kTestPatternLavender, dotCoverage);

    // About +-1 least significant bit of a 10-bit channel, on the right half only,
    // so that dithered and undithered gradients sit side by side.
    if (in.uv.x >= 0.5) {
        float noise = test_pattern_noise(uint2(in.position.xy));
        color += (2.0 * noise - 1.0) / 1023.0;
    }

    return float4(saturate(color), 1.0);
}
