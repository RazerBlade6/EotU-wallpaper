// The ray pass: the light gathered toward each pixel from the eye's centre, drawn at half resolution
// into an r16Float texture from the light pass's.
// Joined after Light.metal, and the files before it, whose uniforms and helpers it uses.

// How many steps the ray pass takes along each line. A shader constant: the jitter hides the stepping,
// so it sets the rays' cost rather than their look.
constant int raySteps = 32;

// The shimmer's two layers. Shader constants rather than uniforms: they set the shimmer's character;
// only its depth and phase change from frame to frame. Each layer has its lobes, bright and dark, round
// the circle, its share of the depth and its phase multiplier. The lobe counts are whole numbers, so
// the pattern closes round the circle; the phase multipliers are whole numbers, so the pattern is
// continuous where the phase wraps at 2 pi, and they differ in sign, so the two layers drift opposite
// ways. The shares sum to 1, so with a depth of at most 1 the factor is never negative.
constant float2 shimmerLobes = float2(5.0, 8.0);
constant float2 shimmerShares = float2(0.6, 0.4);
constant float2 shimmerPhaseRates = float2(1.0, -2.0);

// The light gathered at one half-resolution pixel, which stands for the drawable position P twice its
// own. Light is carried outward along lines from the eye's centre C: the pixel gathers it from the
// line between it and C, from up to rayLength scene units away, fading linearly with the distance it
// has come. N = raySteps steps l_k = (k + jitter) / N * rayLength along the line from P toward C, as
// far as C, give
//     R = (2 / N) * sum of L(C + v (1 - l_k / r)) (1 - l_k / rayLength), v = P - C, r = |v|,
// with L the light, read from its texture with linear filtering, and r and the steps in scene units.
// The factor 2 makes light of 1 all along the line give R = 1.
//
// The jitter, the dither's noise of the pixel's own coordinates, is fixed per pixel and not animated:
// it breaks the steps up into a fine grain rather than bands, and a still scene stays the same from
// frame to frame.
//
// With a shimmer depth D above 0, R is then scaled by
//     1 + D (0.6 sin(5 theta + phase) + 0.4 sin(8 theta - 2 phase)),
// with theta P's angle about C, anticlockwise from +x with y up as in the scene, and phase the
// shimmer's. Light is moved between rays rather than switched on and off. With a depth of 0 the
// factor is skipped, and R is what it is without a shimmer, bit for bit.
fragment float rays_fragment(FullscreenVertexOut in [[stage_in]],
                             constant SceneUniforms &uniforms [[buffer(0)]],
                             texture2d<float> light [[texture(0)]],
                             sampler lightSampler [[sampler(0)]]) {
    float2 centre = 0.5 * uniforms.resolution;
    float2 v = 2.0 * in.position.xy - centre;
    float r = length(v) / uniforms.pixelsPerUnit;
    if (r <= 0.0) {
        return 0.0;
    }
    float jitter = dither_noise(uint2(in.position.xy));
    // A drawable position P reads the half-resolution texture at P / (2 * its size).
    float2 toTexture = 0.5 / float2(light.get_width(), light.get_height());
    float total = 0.0;
    for (int k = 0; k < raySteps; k++) {
        float l = (float(k) + jitter) / float(raySteps) * uniforms.rayLength;
        if (l >= r) {
            break;
        }
        float2 at = centre + v * (1.0 - l / r);
        total += light.sample(lightSampler, at * toTexture).r * (1.0 - l / uniforms.rayLength);
    }
    float R = total * (2.0 / float(raySteps));
    if (uniforms.rayShimmer > 0.0) {
        // v is in drawable pixels, y down; the angle is taken with y up, as the scene has it.
        float theta = atan2(-v.y, v.x);
        float phase = uniforms.rayShimmerPhase;
        float2 waves = sin(shimmerLobes * theta + shimmerPhaseRates * phase);
        R *= 1.0 + uniforms.rayShimmer * (shimmerShares.x * waves.x + shimmerShares.y * waves.y);
    }
    return R;
}
