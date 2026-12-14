// The ray pass: the light gathered toward each pixel from the eye's centre, drawn at half resolution
// into an r16Float texture from the light pass's.
// Joined after Light.metal, and the files before it, whose uniforms and helpers it uses.

// How many steps the ray pass takes along each line. A shader constant: the jitter hides the stepping,
// so it sets the rays' cost rather than their look.
constant int raySteps = 32;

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
    return total * (2.0 / float(raySteps));
}
