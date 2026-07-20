#include <metal_stdlib>
using namespace metal;
struct VertexIn { float4 position; float4 color; float4 normal; };
struct TerrainVertexIn { float4 position; float4 normal; };
struct BuildingVertexIn {
    float px, py, pz;
    float nx, ny, nz;
    float u, v;
};
struct UnitVertexIn {
    float px, py, pz;
    float nx, ny, nz;
    float teamMask;
    float u, v;
};
struct Uniforms {
    float4x4 viewProjection;
    float4 offset;
    float4 lightDirection;
    float4 cameraPosition;
    float4 lighting;
    float4x4 lightViewProjection;
};
struct TerrainUniforms {
    float4x4 viewProjection;
    float4x4 lightViewProjection;
    float4 lightDirection;
    float4 cameraPosition;
    float4 parameters;
};
struct WaterUniforms { float4x4 viewProjection; float4 cameraPosition; float4 lightDirection; float4 parameters; };
struct Instance { float4 offset; float4 tint; };
struct BuildingInstance { float4 offset; float4 tint; float4 construction; };
struct UnitInstance { float4 offsetAndHeading; float4 tint; float4 animation; };
struct UnitUniforms {
    float4x4 viewProjection;
    float4 lightDirection;
    float4 cameraPosition;
    float4 parameters;
    float4x4 lightViewProjection;
};
struct VertexOut { float4 position [[position]]; float4 color; float3 normal; float lit; float3 worldPosition; };
struct TerrainOut { float4 position [[position]]; float3 worldPosition; float3 normal; };
struct TextureOut { float4 position [[position]]; float2 uv; };
struct BuildingOut {
    float4 position [[position]];
    float2 uv;
    float3 normal;
    float3 worldPosition;
    float4 tint;
    float localHeight;
    float revealHeight;
    float constructionProgress;
};
struct UnitOut {
    float4 position [[position]];
    float2 uv;
    float3 normal;
    float3 worldPosition;
    float4 tint;
    float teamMask;
};

float shadowFactor(depth2d<float> shadowMap, float4x4 lightViewProjection, float3 worldPosition, float3 normal) {
    constexpr sampler shadowSampler(
        coord::normalized,
        address::clamp_to_edge,
        filter::linear,
        compare_func::less_equal
    );
    float4 lightClip = lightViewProjection * float4(worldPosition + normal * 0.10, 1.0);
    float3 lightNDC = lightClip.xyz / max(lightClip.w, 0.0001);
    float2 uv = float2(lightNDC.x * 0.5 + 0.5, 0.5 - lightNDC.y * 0.5);
    if (uv.x <= 0.0 || uv.x >= 1.0 || uv.y <= 0.0 || uv.y >= 1.0 || lightNDC.z >= 1.0) { return 1.0; }
    float reference = lightNDC.z - 0.0016;
    float texel = 1.1 / 2048.0;
    float lit = 0.0;
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            lit += shadowMap.sample_compare(shadowSampler, uv + float2(x, y) * texel, reference);
        }
    }
    return lit / 9.0;
}

vertex VertexOut vertex_main(const device VertexIn *vertices [[buffer(0)]],
                             constant Uniforms &uniforms [[buffer(1)]],
                             const device Instance *instances [[buffer(2)]],
                             uint instanceID [[instance_id]],
                             uint id [[vertex_id]]) {
    VertexOut out;
    Instance instance = instances[instanceID];
    float4 worldPosition = vertices[id].position + uniforms.offset + instance.offset;
    if (instance.offset.w > 0.0) {
        float swim = uniforms.lighting.x * 1.55 + instance.offset.w;
        worldPosition.x += cos(swim * 0.71) * 0.035;
        worldPosition.y += sin(swim) * 0.025;
        worldPosition.z += sin(swim * 0.83) * 0.025;
    }
    worldPosition.w = 1.0;
    out.position = uniforms.viewProjection * worldPosition;
    out.color = vertices[id].color * instance.tint;
    out.normal = vertices[id].normal.xyz;
    out.lit = vertices[id].normal.w;
    out.worldPosition = worldPosition.xyz;
    return out;
}
fragment float4 fragment_main(VertexOut in [[stage_in]],
                              constant Uniforms &uniforms [[buffer(1)]],
                              depth2d<float> shadowMap [[texture(3)]]) {
    if (in.lit < 0.5) { return in.color; }
    float3 normal = normalize(in.normal);
    float3 light = normalize(uniforms.lightDirection.xyz);
    float diffuse = max(dot(normal, light), 0.0);
    float shadow = shadowFactor(shadowMap, uniforms.lightViewProjection, in.worldPosition, normal);
    float sky = 0.5 + 0.5 * max(normal.y, 0.0);
    float ambientOcclusion = mix(0.68, 1.0, smoothstep(-0.15, 0.75, normal.y));
    float3 ambient = float3(0.34, 0.39, 0.48) * (0.52 + 0.34 * sky) * ambientOcclusion;
    float3 sunlight = float3(1.12, 0.98, 0.78) * diffuse * 0.72 * shadow;
    float3 viewDirection = normalize(uniforms.cameraPosition.xyz - in.worldPosition);
    float3 halfVector = normalize(light + viewDirection);
    float specular = pow(max(dot(normal, halfVector), 0.0), 36.0) * 0.12 * shadow;
    return float4(in.color.rgb * (ambient + sunlight) + specular, in.color.a);
}

vertex TerrainOut terrain_vertex(const device TerrainVertexIn *vertices [[buffer(0)]],
                                 constant TerrainUniforms &uniforms [[buffer(1)]],
                                 uint id [[vertex_id]]) {
    TerrainOut out;
    float4 world = float4(vertices[id].position.xyz, 1.0);
    out.position = uniforms.viewProjection * world;
    out.worldPosition = world.xyz;
    out.normal = vertices[id].normal.xyz;
    return out;
}

float terrainHashNoise(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

float terrainValueNoise(float2 p) {
    float2 cell = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = terrainHashNoise(cell);
    float b = terrainHashNoise(cell + float2(1, 0));
    float c = terrainHashNoise(cell + float2(0, 1));
    float d = terrainHashNoise(cell + float2(1, 1));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

fragment float4 terrain_fragment(TerrainOut in [[stage_in]],
                                 constant TerrainUniforms &uniforms [[buffer(1)]],
                                 const device uchar *materials [[buffer(2)]],
                                 texture2d_array<float> terrainLayers [[texture(0)]],
                                 depth2d<float> shadowMap [[texture(3)]]) {
    constexpr sampler layerSampler(
        coord::normalized,
        address::repeat,
        filter::linear,
        mip_filter::linear,
        max_anisotropy(4)
    );
    constexpr int gridSize = 192;
    float cellSize = uniforms.parameters.z;
    float terrainHalf = uniforms.parameters.w;

    float2 cellPos = (in.worldPosition.xz + terrainHalf) / cellSize - 0.5;
    int2 base = int2(floor(cellPos));
    float2 blend = fract(cellPos);
    blend = blend * blend * (3.0 - 2.0 * blend);
    int x0 = clamp(base.x, 0, gridSize - 1);
    int z0 = clamp(base.y, 0, gridSize - 1);
    int x1 = clamp(base.x + 1, 0, gridSize - 1);
    int z1 = clamp(base.y + 1, 0, gridSize - 1);
    uint m00 = materials[z0 * gridSize + x0];
    uint m10 = materials[z0 * gridSize + x1];
    uint m01 = materials[z1 * gridSize + x0];
    uint m11 = materials[z1 * gridSize + x1];

    float2 baseUV = in.worldPosition.xz * 0.42;
    float2 noiseA = float2(
        terrainValueNoise(in.worldPosition.xz * 0.47 + 0.3),
        terrainValueNoise(in.worldPosition.xz * 0.53 + 0.7)
    ) * 0.16;
    float2 noiseB = float2(
        terrainValueNoise(in.worldPosition.xz * 0.39 + 1.4),
        terrainValueNoise(in.worldPosition.xz * 0.61 + 2.1)
    ) * 0.12;

    float3 albedo;
    float4 weights = float4(
        (1.0 - blend.x) * (1.0 - blend.y),
        blend.x * (1.0 - blend.y),
        (1.0 - blend.x) * blend.y,
        blend.x * blend.y
    );
    albedo  = terrainLayers.sample(layerSampler, baseUV + noiseA * 0.7, m00).rgb * weights.x;
    albedo += terrainLayers.sample(layerSampler, baseUV + noiseA * 0.9 + 0.15, m10).rgb * weights.y;
    albedo += terrainLayers.sample(layerSampler, baseUV + noiseB * 0.8 + 0.30, m01).rgb * weights.z;
    albedo += terrainLayers.sample(layerSampler, baseUV + noiseB * 1.0 + 0.45, m11).rgb * weights.w;

    float3 normal = normalize(in.normal);
    float detail = terrainValueNoise(in.worldPosition.xz * 2.1) * 0.28
                 + terrainValueNoise(in.worldPosition.xz * 4.3 + 0.5) * 0.16
                 + terrainValueNoise(in.worldPosition.xz * 8.7 + 1.7) * 0.08;
    float3 detailNormal = float3(
        terrainValueNoise(in.worldPosition.xz * 5.1 + detail) - terrainValueNoise(in.worldPosition.xz * 5.1 + detail + 0.02),
        1.0,
        terrainValueNoise(in.worldPosition.xz * 5.1 + detail + 0.04) - terrainValueNoise(in.worldPosition.xz * 5.1 + detail + 0.06)
    ) * 0.22;

    float3 perturbedNormal = normalize(normal + detailNormal);
    float rockBlend = smoothstep(0.88, 0.60, perturbedNormal.y);
    if (rockBlend > 0.004) {
        float3 rock = terrainLayers.sample(layerSampler, baseUV * 1.35 + noiseA, 4u).rgb;
        albedo = mix(albedo, rock, rockBlend);
    }
    float macro = terrainValueNoise(in.worldPosition.xz * 0.031) * 0.64
                + terrainValueNoise(in.worldPosition.xz * 0.063) * 0.44
                + terrainValueNoise(in.worldPosition.xz * 0.017) * 0.35;
    albedo *= 0.88 + macro * 0.24;
    float wet = smoothstep(0.04, -0.18, in.worldPosition.y);
    albedo = mix(albedo, albedo * float3(0.50, 0.55, 0.62), wet * 0.58);

    float3 light = normalize(uniforms.lightDirection.xyz);
    float diffuse = max(dot(perturbedNormal, light), 0.0);
    float shadow = shadowFactor(shadowMap, uniforms.lightViewProjection, in.worldPosition, normal);
    float sky = 0.5 + 0.5 * max(perturbedNormal.y, 0.0);
    float3 ambient = float3(0.34, 0.39, 0.48) * (0.55 + 0.34 * sky);
    float3 sunlight = float3(1.12, 0.98, 0.78) * (diffuse * 0.80 * shadow);
    float3 viewDirection = normalize(uniforms.cameraPosition.xyz - in.worldPosition);
    float3 halfVector = normalize(light + viewDirection);
    float specular = pow(max(dot(perturbedNormal, halfVector), 0.0), 34.0) * (0.04 + wet * 0.24) * diffuse * shadow;
    float3 lit = albedo * (ambient + sunlight) + specular;
    float fogDistance = length(in.worldPosition - uniforms.cameraPosition.xyz);
    float fogFactor = 1.0 - exp(-fogDistance * 0.0017);
    float heightFog = smoothstep(18, 60, in.worldPosition.y) * 0.28;
    fogFactor = clamp(fogFactor + heightFog, 0.0, 1.0);
    float3 fogColor = float3(0.42, 0.48, 0.62);
    lit = mix(lit, fogColor, fogFactor);
    float3 display = pow(max(lit, float3(0.0)), float3(1.0 / 2.2));
    return float4(display, 1.0);
}

struct SkyIn { float4 position [[attribute(0)]]; };
struct SkyOut { float4 position [[position]]; float3 worldDirection; };

vertex SkyOut sky_vertex(SkyIn vert [[stage_in]],
                         constant Uniforms &uniforms [[buffer(1)]]) {
    SkyOut out;
    float4 world = float4(vert.position.xyz + uniforms.cameraPosition.xyz, 1.0);
    out.position = uniforms.viewProjection * world;
    out.worldDirection = normalize(vert.position.xyz);
    return out;
}

fragment float4 sky_fragment(SkyOut in [[stage_in]]) {
    float horizon = max(in.worldDirection.y, 0.0);
    float sunGlow = pow(max(in.worldDirection.y + 0.12, 0.0), 18.0);
    float3 skyTop = float3(0.22, 0.42, 0.74);
    float3 skyHorizon = float3(0.58, 0.72, 0.92);
    float3 skyLow = float3(0.28, 0.55, 0.78);
    float3 skyColor = mix(skyHorizon, skyTop, smoothstep(0.0, 0.55, horizon));
    skyColor = mix(skyLow, skyColor, smoothstep(0.0, 0.12, horizon));
    skyColor += float3(1.0, 0.86, 0.55) * sunGlow * 0.22;
    return float4(skyColor, 1.0);
}

struct GrassInstance { float4 offsetAndRotation; float4 scaleAndColor; };

vertex VertexOut grass_vertex(const device VertexIn *vertices [[buffer(0)]],
                              constant Uniforms &uniforms [[buffer(1)]],
                              const device GrassInstance *instances [[buffer(2)]],
                              uint instanceID [[instance_id]],
                              uint id [[vertex_id]]) {
    GrassInstance instance = instances[instanceID];
    float3 local = vertices[id].position.xyz;
    float cosineH = cos(instance.offsetAndRotation.w);
    float sineH = sin(instance.offsetAndRotation.w);
    float3 scaled = local * instance.scaleAndColor.xyz;
    float3 worldPosition = float3(
        scaled.x * cosineH - scaled.z * sineH,
        scaled.y,
        scaled.x * sineH + scaled.z * cosineH
    ) + instance.offsetAndRotation.xyz;
    float4 world = float4(worldPosition, 1.0);
    VertexOut out;
    out.position = uniforms.viewProjection * world;
    out.color = float4(instance.scaleAndColor.w, instance.scaleAndColor.w, instance.scaleAndColor.w, 1);
    out.normal = float3(0, 1, 0);
    out.lit = 1;
    out.worldPosition = worldPosition;
    return out;
}

fragment float4 grass_fragment(VertexOut in [[stage_in]],
                               constant Uniforms &uniforms [[buffer(1)]],
                               depth2d<float> shadowMap [[texture(3)]]) {
    float3 normal = normalize(in.normal);
    float3 light = normalize(uniforms.lightDirection.xyz);
    float diffuse = max(dot(normal, light), 0.0);
    float shadow = shadowFactor(shadowMap, uniforms.lightViewProjection, in.worldPosition, normal);
    float3 ambient = float3(0.18, 0.28, 0.12) * 0.55;
    float3 sunlight = float3(1.12, 0.98, 0.78) * diffuse * 0.62 * shadow;
    float3 grassColor = float3(0.22, 0.48, 0.18) * in.color.r;
    float fogDistance = length(in.worldPosition - uniforms.cameraPosition.xyz);
    float fogFactor = 1.0 - exp(-fogDistance * 0.0015);
    float3 fogColor = float3(0.42, 0.48, 0.62);
    float3 lit = mix(grassColor * (ambient + sunlight), fogColor, fogFactor);
    float3 display = pow(max(lit, float3(0.0)), float3(1.0 / 2.2));
    return float4(display, 1.0);
}

vertex BuildingOut building_vertex(const device BuildingVertexIn *vertices [[buffer(0)]],
                                   constant Uniforms &uniforms [[buffer(1)]],
                                   const device BuildingInstance *instances [[buffer(2)]],
                                   uint instanceID [[instance_id]],
                                   uint id [[vertex_id]]) {
    BuildingInstance instance = instances[instanceID];
    BuildingOut out;
    float4 local = float4(vertices[id].px, vertices[id].py, vertices[id].pz, 1.0);
    float cosine = cos(instance.offset.w);
    float sine = sin(instance.offset.w);
    float2 rotatedPosition = float2(
        cosine * local.x - sine * local.z,
        sine * local.x + cosine * local.z
    );
    float3 localNormal = float3(vertices[id].nx, vertices[id].ny, vertices[id].nz);
    float2 rotatedNormal = float2(
        cosine * localNormal.x - sine * localNormal.z,
        sine * localNormal.x + cosine * localNormal.z
    );
    float4 world = float4(
        rotatedPosition.x + uniforms.offset.x + instance.offset.x,
        local.y + uniforms.offset.y + instance.offset.y,
        rotatedPosition.y + uniforms.offset.z + instance.offset.z,
        1.0
    );
    out.position = uniforms.viewProjection * world;
    out.uv = float2(vertices[id].u, vertices[id].v);
    out.normal = float3(rotatedNormal.x, localNormal.y, rotatedNormal.y);
    out.worldPosition = world.xyz;
    out.tint = instance.tint;
    out.localHeight = local.y;
    out.revealHeight = instance.construction.x;
    out.constructionProgress = instance.construction.y;
    return out;
}

float3 buildingMappedNormal(float3 surfaceNormal, float3 worldPosition, float2 uv, float3 textureNormal) {
    float3 positionDX = dfdx(worldPosition);
    float3 positionDY = dfdy(worldPosition);
    float2 uvDX = dfdx(uv);
    float2 uvDY = dfdy(uv);
    float3 positionDYPerpendicular = cross(positionDY, surfaceNormal);
    float3 positionDXPerpendicular = cross(surfaceNormal, positionDX);
    float3 tangent = positionDYPerpendicular * uvDX.x + positionDXPerpendicular * uvDY.x;
    float3 bitangent = positionDYPerpendicular * uvDX.y + positionDXPerpendicular * uvDY.y;
    float maximumLength = max(dot(tangent, tangent), dot(bitangent, bitangent));
    if (maximumLength < 0.00000001) { return surfaceNormal; }
    float inverseLength = rsqrt(maximumLength);
    return normalize(
        tangent * textureNormal.x * inverseLength
        + bitangent * textureNormal.y * inverseLength
        + surfaceNormal * textureNormal.z
    );
}

fragment float4 building_fragment(BuildingOut in [[stage_in]],
                                  constant Uniforms &uniforms [[buffer(1)]],
                                  texture2d<float> materials [[texture(0)]],
                                  texture2d<float> normalMap [[texture(1)]],
                                  texture2d<float> ormMap [[texture(2)]],
                                  depth2d<float> shadowMap [[texture(3)]]) {
    if (in.localHeight > in.revealHeight + 0.0005) { discard_fragment(); }
    constexpr sampler s(
        coord::normalized,
        address::clamp_to_edge,
        filter::linear,
        mip_filter::linear,
        lod_clamp(0.0, 3.0)
    );
    float4 material = materials.sample(s, in.uv);
    float3 textureNormal = normalMap.sample(s, in.uv).xyz * 2.0 - 1.0;
    textureNormal = normalize(float3(textureNormal.xy * 0.55, textureNormal.z));
    float3 orm = ormMap.sample(s, in.uv).rgb;
    float ambientOcclusion = clamp(orm.r, 0.15, 1.0);
    float roughness = clamp(orm.g, 0.08, 1.0);
    float metallic = clamp(orm.b, 0.0, 1.0);

    float3 surfaceNormal = normalize(in.normal);
    float3 normal = buildingMappedNormal(surfaceNormal, in.worldPosition, in.uv, textureNormal);
    float3 light = normalize(uniforms.lightDirection.xyz);
    float3 viewDirection = normalize(uniforms.cameraPosition.xyz - in.worldPosition);
    float3 halfVector = normalize(light + viewDirection);
    float diffuseAmount = max(dot(normal, light), 0.0);
    float specularAmount = pow(max(dot(normal, halfVector), 0.0), mix(96.0, 4.0, roughness));

    float previewTint = in.tint.a < 0.99 ? 0.66 : 0.22;
    float3 factionShade = mix(float3(1.0), in.tint.rgb, previewTint);
    float3 albedo = material.rgb * factionShade;
    float unfinished = 1.0 - smoothstep(0.985, 1.0, in.constructionProgress);
    float constructionTint = unfinished * mix(0.42, 0.16, clamp(in.constructionProgress, 0.0, 1.0));
    albedo = mix(albedo, float3(0.52, 0.34, 0.16), constructionTint);
    float revealEdge = (1.0 - smoothstep(0.0, 0.085, in.revealHeight - in.localHeight)) * unfinished;
    albedo = mix(albedo, float3(0.96, 0.63, 0.22), revealEdge * 0.55);
    float sky = 0.5 + 0.5 * max(normal.y, 0.0);
    float shadow = shadowFactor(shadowMap, uniforms.lightViewProjection, in.worldPosition, surfaceNormal);
    float3 ambientLight = float3(0.34, 0.39, 0.48) * (0.52 + 0.34 * sky);
    float3 sunlight = float3(1.12, 0.98, 0.78);
    float3 dielectricSpecular = float3(0.04);
    float3 specularColor = mix(dielectricSpecular, albedo, metallic);
    float3 ambient = albedo * ambientLight * ambientOcclusion;
    float3 diffuse = albedo * (1.0 - metallic) * sunlight * diffuseAmount * 0.72 * shadow;
    float3 specular = specularColor * sunlight * specularAmount * diffuseAmount * mix(0.34, 0.08, roughness) * shadow;
    float3 litColor = ambient + diffuse + specular;
    float3 displayColor = pow(max(litColor, float3(0.0)), float3(1.0 / 2.2));
    return float4(displayColor, material.a * in.tint.a);
}

vertex UnitOut unit_vertex(const device UnitVertexIn *vertices [[buffer(0)]],
                           constant UnitUniforms &uniforms [[buffer(1)]],
                           const device UnitInstance *instances [[buffer(2)]],
                           uint instanceID [[instance_id]],
                           uint id [[vertex_id]]) {
    UnitInstance instance = instances[instanceID];
    uint vertexCount = max(uint(uniforms.parameters.x + 0.5), 1u);
    uint frameA = uint(max(instance.animation.x, 0.0));
    uint frameB = uint(max(instance.animation.y, 0.0));
    float frameBlend = saturate(instance.animation.z);
    UnitVertexIn poseA = vertices[frameA * vertexCount + id];
    UnitVertexIn poseB = vertices[frameB * vertexCount + id];

    float3 positionA = float3(poseA.px, poseA.py, poseA.pz);
    float3 positionB = float3(poseB.px, poseB.py, poseB.pz);
    float3 normalA = float3(poseA.nx, poseA.ny, poseA.nz);
    float3 normalB = float3(poseB.nx, poseB.ny, poseB.nz);
    float3 localPosition = mix(positionA, positionB, frameBlend);
    float3 localNormal = normalize(mix(normalA, normalB, frameBlend));
    float heading = instance.offsetAndHeading.w;
    float sine = sin(heading);
    float cosine = cos(heading);
    float3 worldPosition = float3(
        localPosition.x * cosine - localPosition.z * sine,
        localPosition.y,
        localPosition.x * sine + localPosition.z * cosine
    ) + instance.offsetAndHeading.xyz;
    float3 worldNormal = normalize(float3(
        localNormal.x * cosine - localNormal.z * sine,
        localNormal.y,
        localNormal.x * sine + localNormal.z * cosine
    ));

    UnitOut out;
    out.position = uniforms.viewProjection * float4(worldPosition, 1.0);
    out.uv = mix(float2(poseA.u, poseA.v), float2(poseB.u, poseB.v), frameBlend);
    out.normal = worldNormal;
    out.worldPosition = worldPosition;
    out.tint = instance.tint;
    out.teamMask = saturate(mix(poseA.teamMask, poseB.teamMask, frameBlend));
    return out;
}

fragment float4 unit_fragment(UnitOut in [[stage_in]],
                              constant UnitUniforms &uniforms [[buffer(1)]],
                              texture2d<float> baseColorAtlas [[texture(0)]],
                              texture2d<float> normalAtlas [[texture(1)]],
                              texture2d<float> ormAtlas [[texture(2)]],
                              depth2d<float> shadowMap [[texture(3)]]) {
    constexpr sampler s(
        coord::normalized,
        address::clamp_to_edge,
        filter::linear,
        mip_filter::linear,
        lod_clamp(0.0, 3.0)
    );
    float4 material = baseColorAtlas.sample(s, in.uv);
    float3 textureNormal = normalAtlas.sample(s, in.uv).xyz * 2.0 - 1.0;
    textureNormal = normalize(float3(textureNormal.xy * 0.55, textureNormal.z));
    float3 orm = ormAtlas.sample(s, in.uv).rgb;
    float ambientOcclusion = clamp(orm.r, 0.15, 1.0);
    float roughness = clamp(orm.g, 0.08, 1.0);
    float metallic = clamp(orm.b, 0.0, 1.0);

    float3 surfaceNormal = normalize(in.normal);
    float3 normal = buildingMappedNormal(surfaceNormal, in.worldPosition, in.uv, textureNormal);
    float3 light = normalize(uniforms.lightDirection.xyz);
    float3 viewDirection = normalize(uniforms.cameraPosition.xyz - in.worldPosition);
    float3 halfVector = normalize(light + viewDirection);
    float diffuseAmount = max(dot(normal, light), 0.0);
    float specularAmount = pow(max(dot(normal, halfVector), 0.0), mix(96.0, 4.0, roughness));

    constexpr float3 luminanceWeights = float3(0.2126, 0.7152, 0.0722);
    float baseLuminance = max(dot(material.rgb, luminanceWeights), 0.0001);
    float3 tintChromaticity = max(in.tint.rgb, float3(0.02));
    tintChromaticity /= max(dot(tintChromaticity, luminanceWeights), 0.0001);
    float3 teamColor = material.rgb * tintChromaticity;
    teamColor *= baseLuminance / max(dot(teamColor, luminanceWeights), 0.0001);
    float3 albedo = mix(material.rgb, teamColor, saturate(in.teamMask));

    float sky = 0.5 + 0.5 * max(normal.y, 0.0);
    float shadow = shadowFactor(shadowMap, uniforms.lightViewProjection, in.worldPosition, surfaceNormal);
    float3 ambientLight = float3(0.34, 0.39, 0.48) * (0.52 + 0.34 * sky);
    float3 sunlight = float3(1.12, 0.98, 0.78);
    float3 dielectricSpecular = float3(0.04);
    float3 specularColor = mix(dielectricSpecular, albedo, metallic);
    float3 ambient = albedo * ambientLight * ambientOcclusion;
    float3 diffuse = albedo * (1.0 - metallic) * sunlight * diffuseAmount * 0.72 * shadow;
    float3 specular = specularColor * sunlight * specularAmount * diffuseAmount * mix(0.34, 0.08, roughness) * shadow;
    float3 litColor = ambient + diffuse + specular;
    float3 displayColor = pow(max(litColor, float3(0.0)), float3(1.0 / 2.2));
    return float4(displayColor, material.a * in.tint.a);
}

struct WaterOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 normal;
    float crest;
    float depth;
};

vertex WaterOut water_vertex(const device VertexIn *vertices [[buffer(0)]],
                             constant WaterUniforms &uniforms [[buffer(1)]],
                             const device Instance *instances [[buffer(2)]],
                             uint instanceID [[instance_id]],
                             uint id [[vertex_id]]) {
    float4 worldPosition = vertices[id].position + instances[instanceID].offset;
    float time = uniforms.parameters.x;
    float phaseA = worldPosition.x * 0.72 + worldPosition.z * 0.31 + time * 1.18;
    float phaseB = worldPosition.z * 0.91 - worldPosition.x * 0.24 - time * 0.84;
    float waveA = sin(phaseA) * 0.018;
    float waveB = sin(phaseB) * 0.011;
    worldPosition.y += waveA + waveB;
    float dx = cos(phaseA) * 0.018 * 0.72 - cos(phaseB) * 0.011 * 0.24;
    float dz = cos(phaseA) * 0.018 * 0.31 + cos(phaseB) * 0.011 * 0.91;
    WaterOut out;
    out.position = uniforms.viewProjection * float4(worldPosition.xyz, 1.0);
    out.worldPosition = worldPosition.xyz;
    out.normal = normalize(float3(-dx, 1.0, -dz));
    out.crest = waveA + waveB;
    out.depth = instances[instanceID].tint.x;
    return out;
}

fragment float4 water_fragment(WaterOut in [[stage_in]],
                               constant WaterUniforms &uniforms [[buffer(1)]],
                               texture2d<float> reflectTex [[texture(0)]]) {
    constexpr sampler reflectSampler(
        coord::normalized,
        address::clamp_to_edge,
        filter::linear
    );
    float3 normal = normalize(in.normal);
    float3 viewDirection = normalize(uniforms.cameraPosition.xyz - in.worldPosition);
    float3 lightDirection = normalize(uniforms.lightDirection.xyz);
    float fresnel = 0.08 + 0.92 * pow(1.0 - max(dot(normal, viewDirection), 0.0), 4.0);
    float3 deepWater = float3(0.025, 0.20, 0.27);
    float3 shallowWater = float3(0.08, 0.43, 0.55);
    float depth = clamp(in.depth, 0.0, 1.0);
    float3 waterColor = mix(shallowWater, deepWater, clamp(depth * 0.82 + in.crest * 2.5, 0.0, 1.0));
    float4 clip = uniforms.viewProjection * float4(in.worldPosition + viewDirection * 0.12, 1.0);
    float2 screenUV = float2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
    float3 reflectionColor = reflectTex.sample(reflectSampler, screenUV).rgb;
    waterColor = mix(waterColor, reflectionColor, fresnel * 0.58);
    float3 halfVector = normalize(lightDirection + viewDirection);
    float specular = pow(max(dot(normal, halfVector), 0.0), 128.0) * 1.35;
    float glint = pow(max(dot(normal, halfVector), 0.0), 28.0) * 0.12;
    float foam = smoothstep(0.016, 0.028, in.crest) * mix(0.24, 0.08, depth);
    waterColor += float3(1.0, 0.88, 0.66) * specular + glint + foam;
    float alpha = mix(0.58, 0.92, depth) + foam * 0.5;
    return float4(waterColor, clamp(alpha, 0.0, 0.96));
}

struct MinimapMarker {
    uint2 position;
    uint packedColor;
    uint shapeAndRadius;
};

float4 unpack_minimap_color(uint packed) {
    return float4(
        float(packed & 255u),
        float((packed >> 8) & 255u),
        float((packed >> 16) & 255u),
        float((packed >> 24) & 255u)
    ) / 255.0;
}

struct FlowGPUJob {
    uint goalOffset;
    uint goalCount;
    uint flowOffset;
    uint frontierOffset;
};

inline void visit_flow_cell(device atomic_uint *flow,
                            device uint *nextFrontier,
                            threadgroup atomic_uint *nextCount,
                            const device uchar *blocked,
                            uint cell,
                            uint cost) {
    if (blocked[cell] != 0) { return; }
    uint previous = atomic_fetch_min_explicit(flow + cell, cost, memory_order_relaxed);
    if (previous == UINT_MAX) {
        uint index = atomic_fetch_add_explicit(nextCount, 1u, memory_order_relaxed);
        nextFrontier[index] = cell;
    }
}

kernel void flow_field_build(const device uchar *blocked [[buffer(0)]],
                             const device uint *goals [[buffer(1)]],
                             const device FlowGPUJob *jobs [[buffer(2)]],
                             device atomic_uint *allFlows [[buffer(3)]],
                             device uint *allFrontiers [[buffer(4)]],
                             uint lane [[thread_index_in_threadgroup]],
                             uint laneCount [[threads_per_threadgroup]],
                             uint jobIndex [[threadgroup_position_in_grid]]) {
    constexpr uint gridSize = 192u;
    constexpr uint cellCount = gridSize * gridSize;
    FlowGPUJob job = jobs[jobIndex];
    device atomic_uint *flow = allFlows + job.flowOffset;
    device uint *frontierA = allFrontiers + job.frontierOffset;
    device uint *frontierB = frontierA + cellCount;
    threadgroup atomic_uint nextCount;
    threadgroup uint currentCount;
    threadgroup uint currentQueue;

    for (uint cell = lane; cell < cellCount; cell += laneCount) {
        atomic_store_explicit(flow + cell, UINT_MAX, memory_order_relaxed);
    }
    if (lane == 0) {
        atomic_store_explicit(&nextCount, 0u, memory_order_relaxed);
        currentCount = 0;
        currentQueue = 0;
    }
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);

    for (uint index = lane; index < job.goalCount; index += laneCount) {
        uint goal = goals[job.goalOffset + index];
        if (goal >= cellCount || blocked[goal] != 0) { continue; }
        uint previous = atomic_fetch_min_explicit(flow + goal, 0u, memory_order_relaxed);
        if (previous == UINT_MAX) {
            uint frontierIndex = atomic_fetch_add_explicit(&nextCount, 1u, memory_order_relaxed);
            frontierA[frontierIndex] = goal;
        }
    }
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    if (lane == 0) {
        currentCount = atomic_exchange_explicit(&nextCount, 0u, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);

    while (currentCount != 0) {
        uint queue = currentQueue;
        device uint *currentFrontier = queue == 0 ? frontierA : frontierB;
        device uint *nextFrontier = queue == 0 ? frontierB : frontierA;
        uint count = currentCount;
        for (uint index = lane; index < count; index += laneCount) {
            uint current = currentFrontier[index];
            uint x = current % gridSize;
            uint z = current / gridSize;
            uint nextCost = atomic_load_explicit(flow + current, memory_order_relaxed) + 1u;
            uint left = current - 1u;
            uint right = current + 1u;
            uint down = current - gridSize;
            uint up = current + gridSize;
            if (x > 0) { visit_flow_cell(flow, nextFrontier, &nextCount, blocked, left, nextCost); }
            if (x + 1u < gridSize) { visit_flow_cell(flow, nextFrontier, &nextCount, blocked, right, nextCost); }
            if (z > 0) { visit_flow_cell(flow, nextFrontier, &nextCount, blocked, down, nextCost); }
            if (z + 1u < gridSize) { visit_flow_cell(flow, nextFrontier, &nextCount, blocked, up, nextCost); }
            if (x > 0 && z > 0 && blocked[left] == 0 && blocked[down] == 0) {
                visit_flow_cell(flow, nextFrontier, &nextCount, blocked, down - 1u, nextCost);
            }
            if (x + 1u < gridSize && z > 0 && blocked[right] == 0 && blocked[down] == 0) {
                visit_flow_cell(flow, nextFrontier, &nextCount, blocked, down + 1u, nextCost);
            }
            if (x > 0 && z + 1u < gridSize && blocked[left] == 0 && blocked[up] == 0) {
                visit_flow_cell(flow, nextFrontier, &nextCount, blocked, up - 1u, nextCost);
            }
            if (x + 1u < gridSize && z + 1u < gridSize && blocked[right] == 0 && blocked[up] == 0) {
                visit_flow_cell(flow, nextFrontier, &nextCount, blocked, up + 1u, nextCost);
            }
        }
        threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
        if (lane == 0) {
            currentCount = atomic_exchange_explicit(&nextCount, 0u, memory_order_relaxed);
            currentQueue = 1u - currentQueue;
        }
        threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    }
}

kernel void fog_compose(const device uint *visibleMarks [[buffer(0)]],
                        const device uint *exploredCells [[buffer(1)]],
                        constant uint2 &parameters [[buffer(2)]],
                        texture2d<float, access::write> output [[texture(0)]],
                        uint2 id [[thread_position_in_grid]]) {
    constexpr uint size = 96;
    if (id.x >= size || id.y >= size) { return; }
    uint cell = id.y * size + id.x;
    float alpha = visibleMarks[cell] == parameters.x ? 0.0 : (exploredCells[cell] != 0 ? 97.0 / 255.0 : 209.0 / 255.0);
    output.write(float4(alpha), id);
}

kernel void minimap_compose(const device uint *terrainCells [[buffer(0)]],
                            const device uint *visibleMarks [[buffer(1)]],
                            const device uint *exploredCells [[buffer(2)]],
                            const device MinimapMarker *markers [[buffer(3)]],
                            constant uint4 &parameters [[buffer(4)]],
                            texture2d<float, access::write> output [[texture(0)]],
                            uint2 id [[thread_position_in_grid]]) {
    constexpr uint size = 128;
    constexpr int inset = 6;
    constexpr int mapSize = 116;
    if (id.x >= size || id.y >= size) { return; }
    int2 pixel = int2(id);
    float4 color = float4(0.0, 0.0, 0.0, 148.0 / 255.0);
    bool insideMap = pixel.x >= inset && pixel.x < inset + mapSize && pixel.y >= inset && pixel.y < inset + mapSize;
    if (insideMap) {
        uint cellX = uint(pixel.x - inset) * 192u / uint(mapSize);
        uint cellZ = uint(mapSize - 1 - (pixel.y - inset)) * 192u / uint(mapSize);
        uint packedTerrain = terrainCells[cellZ * 192u + cellX];
        int height = int(packedTerrain & 255u);
        if (height >= 128) { height -= 256; }
        if ((packedTerrain & (1u << 8)) != 0) {
            color = float4(48, 128, 190, 255) / 255.0;
        } else if ((packedTerrain & (1u << 9)) != 0) {
            color = float4(162, 164, 172, 255) / 255.0;
        } else if (height > 0) {
            float t = float(min(5, height)) / 5.0;
            color = float4(float3(38, 76, 36) + float3(62, 52, 58) * t, 255) / 255.0;
        } else if (height < 0) {
            color = float4(78, 52, 30, 255) / 255.0;
        } else {
            color = float4(22, 58, 32, 255) / 255.0;
        }
        uint fogCell = (cellZ / 2u) * 96u + cellX / 2u;
        if (parameters.z == 0) {
            if (exploredCells[fogCell] == 0) {
                color = float4(3, 3, 5, 255) / 255.0;
            } else if (visibleMarks[fogCell] != parameters.y) {
                color.rgb *= 0.42;
            }
        }
    }
    for (uint markerIndex = 0; markerIndex < parameters.x; ++markerIndex) {
        MinimapMarker marker = markers[markerIndex];
        int2 delta = pixel - int2(marker.position);
        int radius = int(marker.shapeAndRadius >> 8);
        uint shape = marker.shapeAndRadius & 255u;
        bool covered = shape == 0 ? delta.x * delta.x + delta.y * delta.y <= radius * radius
                     : shape == 1 ? abs(delta.x) <= radius && abs(delta.y) <= radius
                                  : (delta.x == 0 && abs(delta.y) <= radius) || (delta.y == 0 && abs(delta.x) <= radius);
        if (covered) { color = unpack_minimap_color(marker.packedColor); }
    }
    constexpr int borderMin = inset - 1;
    constexpr int borderMax = inset + mapSize;
    bool onBorder = (pixel.x >= borderMin && pixel.x <= borderMax && (pixel.y == borderMin || pixel.y == borderMax))
                 || (pixel.y >= borderMin && pixel.y <= borderMax && (pixel.x == borderMin || pixel.x == borderMax));
    if (onBorder) { color = float4(142, 142, 142, 240) / 255.0; }
    output.write(color, id);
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

struct GUIInstance { float4 screenRect; float4 atlasRect; float4 tint; };

vertex TextureOut gui_vertex(const device VertexIn *vertices [[buffer(0)]],
                              const device GUIInstance *instances [[buffer(1)]],
                              uint instanceID [[instance_id]],
                              uint id [[vertex_id]]) {
    TextureOut out;
    GUIInstance inst = instances[instanceID];
    float2 corner = float2(vertices[id].position.x, vertices[id].position.y);
    float2 screenPos = inst.screenRect.xy + corner * inst.screenRect.zw;
    out.position = float4(screenPos, 0.0, 1.0);
    out.uv = float2(inst.atlasRect.x + corner.x * inst.atlasRect.z,
                     inst.atlasRect.y + (1.0 - corner.y) * inst.atlasRect.w);
    return out;
}

fragment float4 gui_fragment(TextureOut in [[stage_in]],
                              texture2d<float> guiTexture [[texture(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 tex = guiTexture.sample(s, in.uv);
    float lum = dot(tex.rgb, float3(0.299, 0.587, 0.114));
    float alpha = smoothstep(0.04, 0.18, lum);
    return float4(tex.rgb, alpha);
}
