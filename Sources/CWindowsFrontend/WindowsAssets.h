#ifndef MINI_RTS_WINDOWS_ASSETS_H
#define MINI_RTS_WINDOWS_ASSETS_H

#if defined(_WIN32)

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <d3d11.h>

#include <cstdint>
#include <string>

struct MRTSAssetVertex {
    float x;
    float y;
    float z;
    float normalX;
    float normalY;
    float normalZ;
    float r;
    float g;
    float b;
    float a;
    float u;
    float v;
};

struct MRTSAssetMesh {
    ID3D11Buffer *vertexBuffer = nullptr;
    uint32_t vertexCount = 0;

    bool available() const {
        return vertexBuffer != nullptr && vertexCount > 0;
    }
};

struct MRTSWindowsAssets {
    static constexpr int32_t buildingMeshCount = 13;
    static constexpr int32_t unitMeshCount = 4;

    std::wstring root;
    MRTSAssetMesh buildingMeshes[buildingMeshCount];
    MRTSAssetMesh unitMeshes[unitMeshCount];
    ID3D11ShaderResourceView *buildingTexture = nullptr;
    ID3D11ShaderResourceView *unitTexture = nullptr;
    ID3D11ShaderResourceView *terrainTexture = nullptr;
    ID3D11ShaderResourceView *whiteTexture = nullptr;
    ID3D11SamplerState *sampler = nullptr;

    MRTSWindowsAssets() = default;
    ~MRTSWindowsAssets();
    MRTSWindowsAssets(const MRTSWindowsAssets &) = delete;
    MRTSWindowsAssets &operator=(const MRTSWindowsAssets &) = delete;

    void load(ID3D11Device *device);
    void release();
    const MRTSAssetMesh *buildingMesh(int32_t kind, bool segment = false) const;
    const MRTSAssetMesh *unitMesh(int32_t kind) const;
};

#endif

#endif
