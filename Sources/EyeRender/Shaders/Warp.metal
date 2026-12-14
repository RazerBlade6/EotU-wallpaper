// The warp: where the eye is read for each point of the scene.
// Joined after Scene.metal, whose uniforms it uses, and before Eye.metal, which reads through it.

// The wobble's three layers of flowing transverse waves. Shader constants rather than uniforms: they
// set the wobble's character, which does not change from frame to frame; only its strength and the
// layers' phases do. Each layer travels along its angle (degrees, anticlockwise from +x) at its
// frequency (cycles per scene unit), and its share of the strength is the largest displacement it
// adds. The shares sum to 1, so the strength is the largest displacement of all three together.
constant float3 wobbleAngles = float3(25.0, 140.0, 265.0) * (M_PI_F / 180.0);
constant float3 wobbleFrequencies = float3(0.9, 1.7, 2.9);
constant float3 wobbleShares = float3(0.5, 0.3, 0.2);

// The wobble's displacement at scene position p, for a strength of 1. Each layer moves the shape
// sideways to its own direction of travel, n_i sin(2 pi f_i k_i . p + phase_i) with k_i the direction
// and n_i the direction turned a quarter turn anticlockwise. A displacement across its own wave has
// no divergence, so the shape shears without being squeezed, which is what makes it read as liquid.
// Each phase is its own value, so the scene clock can advance each at its own rate and wrap it at
// 2 pi without a jump.
static float2 wobble(float2 p, float3 phases) {
    float2 displacement = float2(0.0);
    for (int i = 0; i < 3; i++) {
        float2 k = float2(cos(wobbleAngles[i]), sin(wobbleAngles[i]));
        float2 n = float2(-k.y, k.x);
        displacement += wobbleShares[i] * n * sin(2.0 * M_PI_F * wobbleFrequencies[i] * dot(k, p) + phases[i]);
    }
    return displacement;
}

// How far the rings push the picture outward at distance r from the eye's centre, in scene units:
// the sum of each ring's A_i exp(-((r - R_i) / w)^2), for the rings with a strength.
static float ring_push(float r, constant SceneUniforms &uniforms) {
    float push = 0.0;
    for (int i = 0; i < 4; i++) {
        float strength = uniforms.ringStrengths[i];
        if (strength > 0.0) {
            float x = (r - uniforms.ringRadii[i]) / uniforms.ringWidth;
            push += strength * exp(-x * x);
        }
    }
    return push;
}

// The scene position at which the eye is read for scene position p (scene units, origin at the eye's
// centre, y up, as scene_position gives it). Everything that reads the eye goes through it, so the
// eye, its edge's anti-aliasing, its glow and its hole all move together. Each ingredient is skipped
// when its strength is zero, so with none set this is p itself, bit for bit, at no cost. Every
// ingredient is evaluated at p.
//
// The radial ingredients come first and set how far from the centre p is read. The bulge reads the
// picture from nearer the centre by a factor 1 + bulge exp(-(r / bulgeRadius)^2), so the centre is
// drawn 1 + bulge times larger and the magnification falls back to 1 with distance. A ring, still
// evaluated at r itself, reads the picture from nearer the centre still, so near its radius the
// picture is pushed outward. The radius read at is held at 0 or more, so a ring near the centre
// cannot fold the picture through it: such points read the eye's centre, which is the hole. The
// wobble's displacement is added to their result.
static float2 warp(float2 p, constant SceneUniforms &uniforms) {
    float2 q = p;
    bool bulges = uniforms.bulge > 0.0;
    bool rings = any(uniforms.ringStrengths > 0.0);
    if (bulges || rings) {
        float r = length(p);
        float radial = r;
        if (bulges) {
            float x = r / uniforms.bulgeRadius;
            radial = r / (1.0 + uniforms.bulge * exp(-x * x));
        }
        if (rings) {
            radial -= ring_push(r, uniforms);
        }
        if (r > 0.0) {
            q = p * (max(radial, 0.0) / r);
        }
    }
    if (uniforms.wobbleStrength > 0.0) {
        q += uniforms.wobbleStrength * wobble(p, uniforms.wobblePhases.xyz);
    }
    return q;
}
