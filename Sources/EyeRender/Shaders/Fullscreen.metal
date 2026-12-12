#include <metal_stdlib>
using namespace metal;

struct FullscreenVertexOut {
    float4 position [[position]];
    float2 uv;
};

// One oversized triangle that covers the whole viewport, drawn with no vertex buffer.
// Vertex IDs 0, 1, 2 map to uv (0, 0), (2, 0), (0, 2); the visible area is uv 0...1,
// with (0, 0) at the top-left (clip-space y points up, so y is flipped).
vertex FullscreenVertexOut fullscreen_vertex(uint vertexID [[vertex_id]]) {
    float2 uv = float2(float((vertexID << 1) & 2), float(vertexID & 2));

    FullscreenVertexOut out;
    out.position = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0);
    out.uv = uv;
    return out;
}
