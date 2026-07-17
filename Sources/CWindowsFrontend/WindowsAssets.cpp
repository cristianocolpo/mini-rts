#include "WindowsAssets.h"

#if defined(_WIN32)

#include <wincodec.h>

#include <algorithm>
#include <cerrno>
#include <cfloat>
#include <climits>
#include <cmath>
#include <cstdlib>
#include <sstream>
#include <string>
#include <vector>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "windowscodecs.lib")

namespace {

constexpr uint64_t kMaximumOBJBytes = 128ULL * 1024ULL * 1024ULL;
constexpr size_t kMaximumOBJElements = 5000000;

template <typename T>
void releaseCOM(T *&value) {
    if (value != nullptr) {
        value->Release();
        value = nullptr;
    }
}

struct Point2 {
    float x;
    float y;
};

struct Point3 {
    float x;
    float y;
    float z;
};

struct OBJReference {
    int position = -1;
    int texture = -1;
    int normal = -1;
};

std::wstring joinPath(const std::wstring &left, const std::wstring &right) {
    if (left.empty()) {
        return right;
    }
    if (right.empty()) {
        return left;
    }
    if (left.back() == L'\\' || left.back() == L'/') {
        return left + right;
    }
    return left + L"\\" + right;
}

std::wstring parentDirectory(const std::wstring &path) {
    size_t end = path.find_last_not_of(L"\\/");
    if (end == std::wstring::npos) {
        return {};
    }
    size_t separator = path.find_last_of(L"\\/", end);
    if (separator == std::wstring::npos) {
        return {};
    }
    if (separator == 2 && path.size() >= 3 && path[1] == L':') {
        return path.substr(0, 3);
    }
    return path.substr(0, separator);
}

std::wstring moduleDirectory() {
    std::vector<wchar_t> buffer(32768, L'\0');
    DWORD length = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (length == 0 || length >= buffer.size()) {
        return {};
    }
    return parentDirectory(std::wstring(buffer.data(), length));
}

std::wstring currentDirectory() {
    DWORD required = GetCurrentDirectoryW(0, nullptr);
    if (required == 0) {
        return {};
    }
    std::vector<wchar_t> buffer(static_cast<size_t>(required), L'\0');
    DWORD length = GetCurrentDirectoryW(required, buffer.data());
    if (length == 0 || length >= required) {
        return {};
    }
    return std::wstring(buffer.data(), length);
}

bool fileExists(const std::wstring &path) {
    DWORD attributes = GetFileAttributesW(path.c_str());
    return attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

bool isAssetRoot(const std::wstring &root) {
    return fileExists(joinPath(root, L"Generated\\Models\\Buildings\\oikos.obj")) &&
        fileExists(joinPath(root, L"Generated\\Models\\Units\\worker.obj"));
}

void appendRootCandidates(const std::wstring &start, std::vector<std::wstring> &candidates) {
    std::wstring cursor = start;
    for (int depth = 0; depth < 9 && !cursor.empty(); ++depth) {
        candidates.push_back(cursor);
        candidates.push_back(joinPath(cursor, L"Assets"));
        candidates.push_back(joinPath(cursor, L"Sources\\MiniRTS\\Assets"));
        std::wstring parent = parentDirectory(cursor);
        if (parent.empty() || parent == cursor) {
            break;
        }
        cursor = parent;
    }
}

std::wstring discoverAssetRoot() {
    std::vector<std::wstring> candidates;
    appendRootCandidates(moduleDirectory(), candidates);
    appendRootCandidates(currentDirectory(), candidates);
    for (const std::wstring &candidate : candidates) {
        if (isAssetRoot(candidate)) {
            return candidate;
        }
    }
    return {};
}

void debugAssetMessage(const std::wstring &message) {
    std::wstring output = L"MiniRTS Windows assets: " + message + L"\n";
    OutputDebugStringW(output.c_str());
}

bool readTextFile(const std::wstring &path, std::string &contents) {
    HANDLE file = CreateFileW(
        path.c_str(),
        GENERIC_READ,
        FILE_SHARE_READ,
        nullptr,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL | FILE_FLAG_SEQUENTIAL_SCAN,
        nullptr
    );
    if (file == INVALID_HANDLE_VALUE) {
        return false;
    }
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file, &size) || size.QuadPart <= 0 ||
        static_cast<uint64_t>(size.QuadPart) > kMaximumOBJBytes) {
        CloseHandle(file);
        return false;
    }
    contents.resize(static_cast<size_t>(size.QuadPart));
    size_t offset = 0;
    bool succeeded = true;
    while (offset < contents.size()) {
        DWORD chunk = static_cast<DWORD>(std::min<size_t>(contents.size() - offset, 1024 * 1024));
        DWORD bytesRead = 0;
        if (!ReadFile(file, &contents[offset], chunk, &bytesRead, nullptr) || bytesRead == 0) {
            succeeded = false;
            break;
        }
        offset += bytesRead;
    }
    CloseHandle(file);
    if (!succeeded || offset != contents.size()) {
        contents.clear();
        return false;
    }
    return true;
}

Point3 subtract(Point3 lhs, Point3 rhs) {
    return {lhs.x - rhs.x, lhs.y - rhs.y, lhs.z - rhs.z};
}

Point3 cross(Point3 lhs, Point3 rhs) {
    return {
        lhs.y * rhs.z - lhs.z * rhs.y,
        lhs.z * rhs.x - lhs.x * rhs.z,
        lhs.x * rhs.y - lhs.y * rhs.x
    };
}

bool normalize(Point3 value, Point3 &result) {
    float length = std::sqrt(value.x * value.x + value.y * value.y + value.z * value.z);
    if (!std::isfinite(length) || length < 0.000001f) {
        return false;
    }
    result = {value.x / length, value.y / length, value.z / length};
    return true;
}

bool parseOBJIndex(const std::string &text, size_t count, int &result) {
    if (text.empty() || count == 0 || count > static_cast<size_t>(INT_MAX)) {
        return false;
    }
    errno = 0;
    char *end = nullptr;
    long raw = std::strtol(text.c_str(), &end, 10);
    if (errno == ERANGE || end == text.c_str() || *end != '\0' || raw == 0) {
        return false;
    }
    long long resolved = raw > 0 ? static_cast<long long>(raw - 1) :
        static_cast<long long>(count) + raw;
    if (resolved < 0 || resolved >= static_cast<long long>(count)) {
        return false;
    }
    result = static_cast<int>(resolved);
    return true;
}

bool parseOBJReference(
    const std::string &token,
    size_t positionCount,
    size_t textureCount,
    size_t normalCount,
    OBJReference &result
) {
    size_t firstSlash = token.find('/');
    std::string positionText = token.substr(0, firstSlash);
    if (!parseOBJIndex(positionText, positionCount, result.position)) {
        return false;
    }
    if (firstSlash == std::string::npos) {
        return true;
    }
    size_t secondSlash = token.find('/', firstSlash + 1);
    std::string textureText = token.substr(
        firstSlash + 1,
        secondSlash == std::string::npos ? std::string::npos : secondSlash - firstSlash - 1
    );
    if (!textureText.empty() && !parseOBJIndex(textureText, textureCount, result.texture)) {
        return false;
    }
    if (secondSlash == std::string::npos) {
        return true;
    }
    std::string normalText = token.substr(secondSlash + 1);
    if (!normalText.empty() && !parseOBJIndex(normalText, normalCount, result.normal)) {
        return false;
    }
    return token.find('/', secondSlash + 1) == std::string::npos;
}

bool appendOBJTriangle(
    const OBJReference &first,
    const OBJReference &second,
    const OBJReference &third,
    const std::vector<Point3> &positions,
    const std::vector<Point2> &textureCoordinates,
    const std::vector<Point3> &normals,
    std::vector<MRTSAssetVertex> &vertices
) {
    Point3 faceNormal{};
    if (!normalize(
            cross(
                subtract(positions[second.position], positions[first.position]),
                subtract(positions[third.position], positions[first.position])
            ),
            faceNormal
        )) {
        return false;
    }
    const OBJReference references[] = {first, second, third};
    for (const OBJReference &reference : references) {
        Point3 normal = faceNormal;
        if (reference.normal >= 0 && !normalize(normals[reference.normal], normal)) {
            normal = faceNormal;
        }
        Point2 uv{0, 0};
        if (reference.texture >= 0) {
            uv = textureCoordinates[reference.texture];
            uv.y = 1.0f - uv.y;
        }
        Point3 position = positions[reference.position];
        vertices.push_back({
            position.x, position.y, position.z,
            normal.x, normal.y, normal.z,
            1, 1, 1, 1,
            uv.x, uv.y
        });
    }
    return true;
}

bool parseOBJ(const std::string &source, std::vector<MRTSAssetVertex> &vertices) {
    std::vector<Point3> positions;
    std::vector<Point2> textureCoordinates;
    std::vector<Point3> normals;
    std::istringstream input(source);
    std::string line;
    while (std::getline(input, line)) {
        size_t comment = line.find('#');
        if (comment != std::string::npos) {
            line.resize(comment);
        }
        std::istringstream fields(line);
        std::string command;
        if (!(fields >> command) || command.empty() || command[0] == '#') {
            continue;
        }
        if (command == "v") {
            Point3 position{};
            if (!(fields >> position.x >> position.y >> position.z) ||
                !std::isfinite(position.x) || !std::isfinite(position.y) || !std::isfinite(position.z) ||
                positions.size() >= kMaximumOBJElements) {
                return false;
            }
            positions.push_back(position);
            continue;
        }
        if (command == "vt") {
            Point2 texture{};
            if (!(fields >> texture.x >> texture.y) ||
                !std::isfinite(texture.x) || !std::isfinite(texture.y) ||
                textureCoordinates.size() >= kMaximumOBJElements) {
                return false;
            }
            textureCoordinates.push_back(texture);
            continue;
        }
        if (command == "vn") {
            Point3 normal{};
            if (!(fields >> normal.x >> normal.y >> normal.z) ||
                !std::isfinite(normal.x) || !std::isfinite(normal.y) || !std::isfinite(normal.z) ||
                normals.size() >= kMaximumOBJElements) {
                return false;
            }
            normals.push_back(normal);
            continue;
        }
        if (command != "f") {
            continue;
        }
        std::vector<OBJReference> face;
        std::string token;
        while (fields >> token) {
            OBJReference reference{};
            if (!parseOBJReference(
                    token,
                    positions.size(),
                    textureCoordinates.size(),
                    normals.size(),
                    reference
                )) {
                return false;
            }
            face.push_back(reference);
        }
        if (face.size() < 3 || face.size() > kMaximumOBJElements) {
            return false;
        }
        size_t addedVertices = (face.size() - 2) * 3;
        if (addedVertices > kMaximumOBJElements ||
            vertices.size() > kMaximumOBJElements - addedVertices) {
            return false;
        }
        for (size_t corner = 1; corner + 1 < face.size(); ++corner) {
            if (!appendOBJTriangle(
                    face[0], face[corner], face[corner + 1],
                    positions, textureCoordinates, normals, vertices
                )) {
                return false;
            }
        }
    }
    return !vertices.empty() && vertices.size() <= static_cast<size_t>(UINT_MAX);
}

bool loadMesh(ID3D11Device *device, const std::wstring &path, MRTSAssetMesh &mesh) {
    std::string source;
    std::vector<MRTSAssetVertex> vertices;
    if (!readTextFile(path, source) || !parseOBJ(source, vertices) ||
        vertices.size() > static_cast<size_t>(UINT_MAX) / sizeof(MRTSAssetVertex)) {
        return false;
    }
    D3D11_BUFFER_DESC description{};
    description.ByteWidth = static_cast<UINT>(vertices.size() * sizeof(MRTSAssetVertex));
    description.Usage = D3D11_USAGE_IMMUTABLE;
    description.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    D3D11_SUBRESOURCE_DATA data{};
    data.pSysMem = vertices.data();
    if (FAILED(device->CreateBuffer(&description, &data, &mesh.vertexBuffer))) {
        return false;
    }
    mesh.vertexCount = static_cast<uint32_t>(vertices.size());
    return true;
}

bool createTexture(
    ID3D11Device *device,
    uint32_t width,
    uint32_t height,
    const void *pixels,
    uint32_t rowPitch,
    ID3D11ShaderResourceView **view
) {
    if (width == 0 || height == 0 || pixels == nullptr || view == nullptr) {
        return false;
    }
    D3D11_TEXTURE2D_DESC description{};
    description.Width = width;
    description.Height = height;
    description.MipLevels = 1;
    description.ArraySize = 1;
    description.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    description.SampleDesc.Count = 1;
    description.Usage = D3D11_USAGE_IMMUTABLE;
    description.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    D3D11_SUBRESOURCE_DATA data{};
    data.pSysMem = pixels;
    data.SysMemPitch = rowPitch;
    ID3D11Texture2D *texture = nullptr;
    HRESULT result = device->CreateTexture2D(&description, &data, &texture);
    if (SUCCEEDED(result)) {
        result = device->CreateShaderResourceView(texture, nullptr, view);
    }
    releaseCOM(texture);
    return SUCCEEDED(result);
}

bool loadTexture(
    ID3D11Device *device,
    IWICImagingFactory *factory,
    const std::wstring &path,
    ID3D11ShaderResourceView **view
) {
    IWICBitmapDecoder *decoder = nullptr;
    IWICBitmapFrameDecode *frame = nullptr;
    IWICFormatConverter *converter = nullptr;
    HRESULT result = factory->CreateDecoderFromFilename(
        path.c_str(),
        nullptr,
        GENERIC_READ,
        WICDecodeMetadataCacheOnLoad,
        &decoder
    );
    if (SUCCEEDED(result)) {
        result = decoder->GetFrame(0, &frame);
    }
    if (SUCCEEDED(result)) {
        result = factory->CreateFormatConverter(&converter);
    }
    if (SUCCEEDED(result)) {
        result = converter->Initialize(
            frame,
            GUID_WICPixelFormat32bppRGBA,
            WICBitmapDitherTypeNone,
            nullptr,
            0,
            WICBitmapPaletteTypeCustom
        );
    }
    UINT width = 0;
    UINT height = 0;
    if (SUCCEEDED(result)) {
        result = converter->GetSize(&width, &height);
    }
    if (SUCCEEDED(result) && (width == 0 || height == 0 || width > UINT_MAX / 4 ||
        static_cast<uint64_t>(width) * height * 4 > UINT_MAX)) {
        result = E_INVALIDARG;
    }
    std::vector<uint8_t> pixels;
    UINT rowPitch = width * 4;
    if (SUCCEEDED(result)) {
        pixels.resize(static_cast<size_t>(rowPitch) * height);
        result = converter->CopyPixels(nullptr, rowPitch, static_cast<UINT>(pixels.size()), pixels.data());
    }
    bool created = SUCCEEDED(result) && createTexture(device, width, height, pixels.data(), rowPitch, view);
    releaseCOM(converter);
    releaseCOM(frame);
    releaseCOM(decoder);
    return created;
}

bool createWhiteTexture(ID3D11Device *device, ID3D11ShaderResourceView **view) {
    const uint8_t pixel[] = {255, 255, 255, 255};
    return createTexture(device, 1, 1, pixel, 4, view);
}

void releaseMesh(MRTSAssetMesh &mesh) {
    releaseCOM(mesh.vertexBuffer);
    mesh.vertexCount = 0;
}

} // namespace

MRTSWindowsAssets::~MRTSWindowsAssets() {
    release();
}

void MRTSWindowsAssets::load(ID3D11Device *device) {
    release();
    if (device == nullptr) {
        return;
    }
    createWhiteTexture(device, &whiteTexture);
    D3D11_SAMPLER_DESC samplerDescription{};
    samplerDescription.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    samplerDescription.AddressU = D3D11_TEXTURE_ADDRESS_CLAMP;
    samplerDescription.AddressV = D3D11_TEXTURE_ADDRESS_CLAMP;
    samplerDescription.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    samplerDescription.MaxLOD = FLT_MAX;
    device->CreateSamplerState(&samplerDescription, &sampler);

    root = discoverAssetRoot();
    if (root.empty()) {
        debugAssetMessage(L"asset root not found; primitive fallback remains active");
        return;
    }

    static const wchar_t *buildingNames[buildingMeshCount] = {
        L"oikos", L"stratopedon", L"pyrgos", L"campo", L"allevamento",
        L"palizzata", L"mura", L"miniera", L"deposito", L"porto", L"scuola",
        L"palizzata-segment", L"mura-segment"
    };
    static const wchar_t *unitNames[unitMeshCount] = {
        L"worker", L"falangita", L"ossibeles", L"hipparchos"
    };
    int loadedMeshes = 0;
    for (int index = 0; index < buildingMeshCount; ++index) {
        std::wstring filename = std::wstring(buildingNames[index]) + L".obj";
        std::wstring path = joinPath(root, L"Generated\\Models\\Buildings\\" + filename);
        if (loadMesh(device, path, buildingMeshes[index])) {
            ++loadedMeshes;
        } else {
            debugAssetMessage(L"could not load " + filename);
        }
    }
    for (int index = 0; index < unitMeshCount; ++index) {
        std::wstring filename = std::wstring(unitNames[index]) + L".obj";
        std::wstring path = joinPath(root, L"Generated\\Models\\Units\\" + filename);
        if (loadMesh(device, path, unitMeshes[index])) {
            ++loadedMeshes;
        } else {
            debugAssetMessage(L"could not load " + filename);
        }
    }

    HRESULT comResult = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    bool uninitializeCOM = SUCCEEDED(comResult);
    IWICImagingFactory *factory = nullptr;
    if (SUCCEEDED(comResult) || comResult == RPC_E_CHANGED_MODE) {
        CoCreateInstance(
            CLSID_WICImagingFactory,
            nullptr,
            CLSCTX_INPROC_SERVER,
            IID_PPV_ARGS(&factory)
        );
    }
    if (factory != nullptr) {
        std::wstring textures = joinPath(root, L"Generated\\Textures");
        if (!loadTexture(
                device,
                factory,
                joinPath(textures, L"diadochi-building-material-atlas-v2.png"),
                &buildingTexture
            )) {
            debugAssetMessage(L"building atlas unavailable; mesh tint fallback remains active");
        }
        if (!loadTexture(
                device,
                factory,
                joinPath(textures, L"diadochi-unit-material-atlas-v2.png"),
                &unitTexture
            )) {
            debugAssetMessage(L"unit atlas unavailable; mesh tint fallback remains active");
        }
        if (!loadTexture(
                device,
                factory,
                joinPath(textures, L"diadochi-terrain-atlas.png"),
                &terrainTexture
            )) {
            debugAssetMessage(L"terrain atlas unavailable; colored terrain fallback remains active");
        }
    } else {
        debugAssetMessage(L"WIC unavailable; all textures use color fallback");
    }
    releaseCOM(factory);
    if (uninitializeCOM) {
        CoUninitialize();
    }
    debugAssetMessage(
        L"loaded " + std::to_wstring(loadedMeshes) + L"/" +
        std::to_wstring(buildingMeshCount + unitMeshCount) + L" OBJ meshes from " + root
    );
}

void MRTSWindowsAssets::release() {
    for (MRTSAssetMesh &mesh : buildingMeshes) {
        releaseMesh(mesh);
    }
    for (MRTSAssetMesh &mesh : unitMeshes) {
        releaseMesh(mesh);
    }
    releaseCOM(sampler);
    releaseCOM(whiteTexture);
    releaseCOM(terrainTexture);
    releaseCOM(unitTexture);
    releaseCOM(buildingTexture);
    root.clear();
}

const MRTSAssetMesh *MRTSWindowsAssets::buildingMesh(int32_t kind, bool segment) const {
    int32_t meshIndex = kind;
    if (segment && kind == 5) {
        meshIndex = 11;
    } else if (segment && kind == 6) {
        meshIndex = 12;
    }
    if (meshIndex < 0 || meshIndex >= buildingMeshCount ||
        !buildingMeshes[meshIndex].available()) {
        return nullptr;
    }
    return &buildingMeshes[meshIndex];
}

const MRTSAssetMesh *MRTSWindowsAssets::unitMesh(int32_t kind) const {
    if (kind < 0 || kind >= unitMeshCount || !unitMeshes[kind].available()) {
        return nullptr;
    }
    return &unitMeshes[kind];
}

#else

extern "C" void mrts_windows_assets_non_windows_stub() {}

#endif
