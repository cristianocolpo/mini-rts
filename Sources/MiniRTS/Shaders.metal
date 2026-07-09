#include <metal_stdlib>
using namespace metal;
struct VertexIn { float4 position; float4 color; };
struct TexturedVertexIn { float4 position; float4 uv; };
struct Uniforms { float4x4 viewProjection; float4 offset; };
struct TexturedUniforms { float4x4 viewProjection; float4 offset; float4 atlasRect; float4 tint; };
struct Instance { float4 offset; float4 tint; };
struct TexturedInstance { float4 offset; float4 atlasRect; };
struct VertexOut { float4 position [[position]]; float4 color; };
struct TexturedOut { float4 position [[position]]; float2 uv; };
struct TextureOut { float4 position [[position]]; float2 uv; };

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

vertex TexturedOut textured_vertex(const device TexturedVertexIn *vertices [[buffer(0)]],
                                   constant TexturedUniforms &uniforms [[buffer(1)]],
                                   const device TexturedInstance *instances [[buffer(2)]],
                                   uint instanceID [[instance_id]],
                                   uint id [[vertex_id]]) {
    TexturedOut out;
    TexturedInstance instance = instances[instanceID];
    float4 worldPosition = vertices[id].position + uniforms.offset + instance.offset;
    worldPosition.w = 1.0;
    out.position = uniforms.viewProjection * worldPosition;
    out.uv = instance.atlasRect.xy + vertices[id].uv.xy * instance.atlasRect.zw;
    return out;
}

fragment float4 textured_fragment(TexturedOut in [[stage_in]],
                                  constant TexturedUniforms &uniforms [[buffer(1)]],
                                  texture2d<float> colorTexture [[texture(0)]]) {
    constexpr sampler textureSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 atlasUV = uniforms.atlasRect.xy + in.uv * uniforms.atlasRect.zw;
    return colorTexture.sample(textureSampler, atlasUV) * uniforms.tint;
}

vertex TextureOut fog_vertex(const device VertexIn *vertices [[buffer(0)]],
                             constant Uniforms &uniforms [[buffer(1)]],
                             uint id [[vertex_id]]) {
    constexpr float terrainHalf = 96.0;
    float4 worldPosition = vertices[id].position + uniforms.offset;
    worldPosition.w = 1.0;
    TextureOut out;
    out.position = uniforms.viewProjection * worldPosition;
    out.uv = (worldPosition.xz + terrainHalf) / (terrainHalf * 2.0);
    return out;
}

fragment float4 fog_fragment(TextureOut in [[stage_in]],
                             texture2d<float> fogMask [[texture(0)]]) {
    constexpr sampler textureSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float alpha = fogMask.sample(textureSampler, in.uv).r;
    return float4(0.01, 0.012, 0.018, alpha);
}

vertex TextureOut minimap_vertex(const device VertexIn *vertices [[buffer(0)]],
                                 uint id [[vertex_id]]) {
    TextureOut out;
    out.position = float4(vertices[id].position.xy, 0.0, 1.0);
    out.uv = vertices[id].color.xy;
    return out;
}

fragment float4 minimap_fragment(TextureOut in [[stage_in]],
                                 texture2d<float> minimapTexture [[texture(0)]]) {
    constexpr sampler textureSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    return minimapTexture.sample(textureSampler, in.uv);
}
