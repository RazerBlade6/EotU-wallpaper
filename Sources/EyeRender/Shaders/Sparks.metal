// The spark pass: the sparks and the embers summed into a full-resolution rg16Float texture, the sparks
// into its red channel and the embers into its green, which the composite pass adds to the light.
// Both are drawn with these shaders, through two pipelines that differ only in the channel they write.
//
// The beam pass: the beams' segments drawn into an r16Float texture laid over the artwork at half its
// resolution, keeping the greatest of their lights at each texel rather than their sum, which the
// composite pass reads where it reads the eye. It has a vertex function of its own, which places the
// segments over the artwork, and the sparks' fragment function.
// Joined after Rays.metal, and the files before it, whose uniforms it uses.

// One spark as the CPU hands it over. Must match Spark in EyeCore's Spark.swift: float2 is
// 8-byte aligned, so the offsets are 0, 8, 16 and 20, and the struct is 24 bytes, a multiple of 8.
// The beam pass reads the same struct with its positions and size in source pixels.
struct Spark {
    float2 head;        // the streak's leading end, in scene units
    float2 tail;        // where the streak starts, in scene units
    float size;         // the distance from the centre line at which the light falls to 1/e, in scene units
    float brightness;   // 0 to 1
};

// The smallest a spark is drawn, in pixels: a spark any narrower would fall between pixel centres and
// flicker as it moves. A shader constant, as it sets how a spark is drawn rather than how it looks.
constant float sparkSmallestSigma = 0.8;

// How far a spark's quad reaches beyond its segment, in multiples of sigma: its light is taken down to
// exactly 0 there, so nothing is cut off at the quad's edge.
constant float sparkReach = 3.0;

struct SparkVertexOut {
    float4 position [[position]];
    // Pixels, y down, as in.position.xy has them.
    float2 head [[flat]];
    float2 tail [[flat]];
    float sigma [[flat]];
    float brightness [[flat]];
};

// One corner of spark `instanceID`'s quad: the segment from its tail to its head, both mapped to pixels
// as scene_position's inverse, widened by sparkReach sigma on every side along the segment's direction
// ((1, 0) when the segment is shorter than 1e-4 pixels). Drawn as a triangle strip of four vertices:
// the tail's two corners, then the head's.
//
// sigma is the spark's size in pixels, but no less than sparkSmallestSigma. A spark drawn wider than it
// is would gather more light than it has, so its brightness is scaled down by the same factor; a spark
// with no size is not drawn at all.
vertex SparkVertexOut spark_vertex(uint vertexID [[vertex_id]],
                                   uint instanceID [[instance_id]],
                                   constant SceneUniforms &uniforms [[buffer(0)]],
                                   const device Spark *sparks [[buffer(1)]]) {
    Spark spark = sparks[instanceID];
    float2 centre = 0.5 * uniforms.resolution;
    float ppu = uniforms.pixelsPerUnit;
    float2 head = centre + float2(spark.head.x, -spark.head.y) * ppu;
    float2 tail = centre + float2(spark.tail.x, -spark.tail.y) * ppu;
    float width = spark.size * ppu;
    float sigma = max(width, sparkSmallestSigma);
    float brightness = spark.size > 0.0 ? spark.brightness * min(width / sigma, 1.0) : 0.0;

    float2 segment = head - tail;
    float span = length(segment);
    float2 along = span >= 1e-4 ? segment / span : float2(1.0, 0.0);
    float2 across = float2(-along.y, along.x);
    float reach = sparkReach * sigma;
    float2 corner = (vertexID & 2) != 0 ? head + along * reach : tail - along * reach;
    corner += ((vertexID & 1) != 0 ? reach : -reach) * across;

    SparkVertexOut out;
    // Pixels to clip space: x from -1 at the left to 1 at the right, y from 1 at the top to -1 at the
    // bottom.
    out.position = float4(2.0 * corner.x / uniforms.resolution.x - 1.0, 1.0 - 2.0 * corner.y / uniforms.resolution.y, 0.0, 1.0);
    out.head = head;
    out.tail = tail;
    out.sigma = sigma;
    out.brightness = brightness;
    return out;
}

// One corner of beam segment `instanceID`'s quad, as spark_vertex makes a spark's, but over the
// artwork: the segment's ends and size are in source pixels, and the beam texture covers the artwork's
// rectangle at half its resolution, rounded up, so a source position S is texel position S times the
// texture's size over the artwork's. The light's least width, its dimming when widened and the quad's
// reach are the sparks', in texels; a texel's size is taken as the mean of its two sides, which differ
// by less than a texel across the artwork.
vertex SparkVertexOut beam_vertex(uint vertexID [[vertex_id]],
                                  uint instanceID [[instance_id]],
                                  constant SceneUniforms &uniforms [[buffer(0)]],
                                  const device Spark *segments [[buffer(1)]]) {
    Spark beam = segments[instanceID];
    float2 size = ceil(0.5 * uniforms.artSize);
    float2 scale = size / uniforms.artSize;
    float2 head = beam.head * scale;
    float2 tail = beam.tail * scale;
    float width = beam.size * 0.5 * (scale.x + scale.y);
    float sigma = max(width, sparkSmallestSigma);
    float brightness = beam.size > 0.0 ? beam.brightness * min(width / sigma, 1.0) : 0.0;

    float2 segment = head - tail;
    float span = length(segment);
    float2 along = span >= 1e-4 ? segment / span : float2(1.0, 0.0);
    float2 across = float2(-along.y, along.x);
    float reach = sparkReach * sigma;
    float2 corner = (vertexID & 2) != 0 ? head + along * reach : tail - along * reach;
    corner += ((vertexID & 1) != 0 ? reach : -reach) * across;

    SparkVertexOut out;
    // Texels to clip space: x from -1 at the left to 1 at the right, y from 1 at the top to -1 at the
    // bottom.
    out.position = float4(2.0 * corner.x / size.x - 1.0, 1.0 - 2.0 * corner.y / size.y, 0.0, 1.0);
    out.head = head;
    out.tail = tail;
    out.sigma = sigma;
    out.brightness = brightness;
    return out;
}

// A spark's light at a pixel centre P: B max(exp(-(d / sigma)^2) - exp(-9), 0) / (1 - exp(-9)), with d
// the distance from P to the segment and B the spark's brightness as the vertex stage scaled it. The
// Gaussian is lowered by its value at sparkReach sigma and rescaled to keep its peak, so it reaches
// exactly 0 at the quad's edge. Summed over the sparks by additive blending. The light is returned in
// both channels, and the pipeline's write mask keeps the one it draws into. The beam pass draws a
// segment's light with it too, at texel centres, keeping the greatest of the segments' lights by its
// blending, and keeps the first channel, the only one its texture has.
fragment float2 spark_fragment(SparkVertexOut in [[stage_in]]) {
    float2 p = in.position.xy;
    float2 segment = in.head - in.tail;
    float lengthSquared = dot(segment, segment);
    float t = lengthSquared > 0.0 ? saturate(dot(p - in.tail, segment) / lengthSquared) : 0.0;
    float d = length(p - (in.tail + t * segment));
    float x = d / in.sigma;
    float edge = exp(-sparkReach * sparkReach);
    return float2(in.brightness * max(exp(-x * x) - edge, 0.0) / (1.0 - edge));
}
