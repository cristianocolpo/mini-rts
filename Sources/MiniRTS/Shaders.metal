#include <metal_stdlib>
using namespace metal;
struct VertexIn { float4 position; float4 color; };
struct Uniforms { float4x4 viewProjection; float4 offset; };
struct Instance { float4 offset; float4 tint; };
struct VertexOut { float4 position [[position]]; float4 color; };
vertex VertexOut vertex_main(const device VertexIn *vertices [[buffer(0)]],
                             constant Uniforms &uniforms [[buffer(1)]],
                             const device Instance *instances [[buffer(2)]],
                             uint instanceID [[instance_id]],
                             uint id [[vertex_id]]) {
    VertexOut out;
    float4 worldPosition = vertices[id].position + uniforms.offset + instances[instanceID].offset;
    worldPosition.w = 1.0;
    out.position = uniforms.viewProjection * worldPosition;
    out.color = vertices[id].color * instances[instanceID].tint;
    return out;
}
fragment float4 fragment_main(VertexOut in [[stage_in]]) {
    return in.color;
}
