#include "WindowsFrontend.h"

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

#if defined(_WIN32)

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <windowsx.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dxgi.h>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "d3dcompiler.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "user32.lib")

namespace {

constexpr float kTerrainHalf = 96.0f;
constexpr int32_t kMaximumVisualCount = 100000;
constexpr wchar_t kWindowClassName[] = L"MiniRTSWindowsFrontend";

template <typename T>
void releaseCOM(T *&value) {
    if (value != nullptr) {
        value->Release();
        value = nullptr;
    }
}

struct Color {
    float r;
    float g;
    float b;
    float a;
};

struct Vertex {
    float x;
    float y;
    float r;
    float g;
    float b;
    float a;
};

} // namespace

struct MRTSFrontend {
    HWND window = nullptr;
    ID3D11Device *device = nullptr;
    ID3D11DeviceContext *context = nullptr;
    IDXGISwapChain *swapChain = nullptr;
    ID3D11RenderTargetView *renderTarget = nullptr;
    ID3D11VertexShader *vertexShader = nullptr;
    ID3D11PixelShader *pixelShader = nullptr;
    ID3D11InputLayout *inputLayout = nullptr;
    ID3D11Buffer *vertexBuffer = nullptr;
    ID3D11BlendState *blendState = nullptr;
    ID3D11RasterizerState *rasterizerState = nullptr;
    size_t vertexCapacity = 0;
    int32_t width = 1;
    int32_t height = 1;
    bool quitRequested = false;
    bool leftPressed = false;
    bool rightPressed = false;
    bool escapePressed = false;
    bool stopPressed = false;
    bool holdPressed = false;
    int32_t productionKindPressed = -1;
    int32_t buildKindPressed = -1;
    bool upgradePressed = false;
    bool cancelQueuePressed = false;
    bool ejectPressed = false;
    bool shiftDown = false;
    float clickWorldX = 0;
    float clickWorldZ = 0;
    std::vector<MRTSUnitVisual> units;
    std::vector<MRTSBuildingVisual> buildings;
    std::vector<MRTSResourceVisual> resources;
};

namespace {

float clampFloat(float value, float lower, float upper) {
    return std::max(lower, std::min(upper, value));
}

std::wstring wideString(const char *text) {
    if (text == nullptr || text[0] == '\0') {
        return L"MiniRTS Windows";
    }
    int length = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    if (length <= 1) {
        return L"MiniRTS Windows";
    }
    std::wstring result(static_cast<size_t>(length), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text, -1, &result[0], length);
    result.resize(static_cast<size_t>(length - 1));
    return result;
}

void releaseRenderTarget(MRTSFrontend *frontend) {
    releaseCOM(frontend->renderTarget);
}

bool createRenderTarget(MRTSFrontend *frontend) {
    ID3D11Texture2D *backBuffer = nullptr;
    HRESULT result = frontend->swapChain->GetBuffer(
        0,
        __uuidof(ID3D11Texture2D),
        reinterpret_cast<void **>(&backBuffer)
    );
    if (FAILED(result)) {
        return false;
    }
    result = frontend->device->CreateRenderTargetView(backBuffer, nullptr, &frontend->renderTarget);
    backBuffer->Release();
    return SUCCEEDED(result);
}

void resizeRenderTarget(MRTSFrontend *frontend, int32_t width, int32_t height) {
    frontend->width = std::max<int32_t>(1, width);
    frontend->height = std::max<int32_t>(1, height);
    if (frontend->swapChain == nullptr || frontend->context == nullptr || width <= 0 || height <= 0) {
        return;
    }
    frontend->context->OMSetRenderTargets(0, nullptr, nullptr);
    releaseRenderTarget(frontend);
    HRESULT result = frontend->swapChain->ResizeBuffers(
        0,
        static_cast<UINT>(width),
        static_cast<UINT>(height),
        DXGI_FORMAT_UNKNOWN,
        0
    );
    if (FAILED(result) || !createRenderTarget(frontend)) {
        frontend->quitRequested = true;
    }
}

void recordClick(MRTSFrontend *frontend, LPARAM coordinates, bool left) {
    RECT bounds{};
    GetClientRect(frontend->window, &bounds);
    float width = static_cast<float>(std::max<LONG>(1, bounds.right - bounds.left));
    float height = static_cast<float>(std::max<LONG>(1, bounds.bottom - bounds.top));
    float x = clampFloat(static_cast<float>(GET_X_LPARAM(coordinates)), 0, width);
    float y = clampFloat(static_cast<float>(GET_Y_LPARAM(coordinates)), 0, height);
    frontend->clickWorldX = (x / width) * kTerrainHalf * 2.0f - kTerrainHalf;
    frontend->clickWorldZ = kTerrainHalf - (y / height) * kTerrainHalf * 2.0f;
    frontend->leftPressed = left;
    frontend->rightPressed = !left;
    frontend->shiftDown = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
}

LRESULT CALLBACK windowProcedure(HWND window, UINT message, WPARAM wParam, LPARAM lParam) {
    MRTSFrontend *frontend = reinterpret_cast<MRTSFrontend *>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
        auto *create = reinterpret_cast<CREATESTRUCTW *>(lParam);
        frontend = static_cast<MRTSFrontend *>(create->lpCreateParams);
        SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(frontend));
    }
    if (frontend == nullptr) {
        return DefWindowProcW(window, message, wParam, lParam);
    }
    switch (message) {
    case WM_SIZE:
        resizeRenderTarget(frontend, LOWORD(lParam), HIWORD(lParam));
        return 0;
    case WM_LBUTTONDOWN:
        recordClick(frontend, lParam, true);
        return 0;
    case WM_RBUTTONDOWN:
        recordClick(frontend, lParam, false);
        return 0;
    case WM_KEYDOWN:
        if ((lParam & (static_cast<LPARAM>(1) << 30)) != 0) {
            return 0;
        }
        if (wParam == VK_ESCAPE) {
            frontend->escapePressed = true;
            frontend->quitRequested = true;
            return 0;
        }
        if (wParam == 'S') {
            frontend->stopPressed = true;
            return 0;
        }
        if (wParam == 'H') {
            frontend->holdPressed = true;
            return 0;
        }
        if (wParam >= '1' && wParam <= '4') {
            frontend->productionKindPressed = static_cast<int32_t>(wParam - '1');
            frontend->shiftDown = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
            return 0;
        }
        if (wParam >= VK_F1 && wParam <= VK_F11) {
            frontend->buildKindPressed = static_cast<int32_t>(wParam - VK_F1);
            return 0;
        }
        if (wParam == 'U') {
            frontend->upgradePressed = true;
            return 0;
        }
        if (wParam == 'C') {
            frontend->cancelQueuePressed = true;
            return 0;
        }
        if (wParam == 'E') {
            frontend->ejectPressed = true;
            return 0;
        }
        break;
    case WM_CLOSE:
        frontend->quitRequested = true;
        DestroyWindow(window);
        return 0;
    case WM_DESTROY:
        frontend->quitRequested = true;
        frontend->window = nullptr;
        PostQuitMessage(0);
        return 0;
    default:
        break;
    }
    return DefWindowProcW(window, message, wParam, lParam);
}

bool registerWindowClass() {
    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.style = CS_HREDRAW | CS_VREDRAW;
    windowClass.lpfnWndProc = windowProcedure;
    windowClass.hInstance = GetModuleHandleW(nullptr);
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    windowClass.lpszClassName = kWindowClassName;
    if (RegisterClassExW(&windowClass) != 0) {
        return true;
    }
    return GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
}

bool createWindow(MRTSFrontend *frontend, int32_t width, int32_t height, const char *title) {
    if (!registerWindowClass()) {
        return false;
    }
    RECT bounds{0, 0, std::max<int32_t>(640, width), std::max<int32_t>(480, height)};
    AdjustWindowRect(&bounds, WS_OVERLAPPEDWINDOW, FALSE);
    std::wstring windowTitle = wideString(title);
    frontend->window = CreateWindowExW(
        0,
        kWindowClassName,
        windowTitle.c_str(),
        WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        bounds.right - bounds.left,
        bounds.bottom - bounds.top,
        nullptr,
        nullptr,
        GetModuleHandleW(nullptr),
        frontend
    );
    if (frontend->window == nullptr) {
        return false;
    }
    ShowWindow(frontend->window, SW_SHOWDEFAULT);
    UpdateWindow(frontend->window);
    return true;
}

bool createDevice(MRTSFrontend *frontend, D3D_DRIVER_TYPE driverType) {
    DXGI_SWAP_CHAIN_DESC swapDescription{};
    swapDescription.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    swapDescription.SampleDesc.Count = 1;
    swapDescription.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    swapDescription.BufferCount = 2;
    swapDescription.OutputWindow = frontend->window;
    swapDescription.Windowed = TRUE;
    swapDescription.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    D3D_FEATURE_LEVEL requested[] = {
        D3D_FEATURE_LEVEL_11_0,
        D3D_FEATURE_LEVEL_10_1,
        D3D_FEATURE_LEVEL_10_0
    };
    return SUCCEEDED(D3D11CreateDeviceAndSwapChain(
        nullptr,
        driverType,
        nullptr,
        0,
        requested,
        static_cast<UINT>(sizeof(requested) / sizeof(requested[0])),
        D3D11_SDK_VERSION,
        &swapDescription,
        &frontend->swapChain,
        &frontend->device,
        nullptr,
        &frontend->context
    ));
}

void releaseDevice(MRTSFrontend *frontend) {
    releaseCOM(frontend->context);
    releaseCOM(frontend->device);
    releaseCOM(frontend->swapChain);
}

bool compileShader(const char *source, const char *entry, const char *target, ID3DBlob **shader) {
    ID3DBlob *errors = nullptr;
    HRESULT result = D3DCompile(
        source,
        std::strlen(source),
        "MiniRTSWindowsShader",
        nullptr,
        nullptr,
        entry,
        target,
        D3DCOMPILE_ENABLE_STRICTNESS,
        0,
        shader,
        &errors
    );
    if (errors != nullptr) {
        OutputDebugStringA(static_cast<const char *>(errors->GetBufferPointer()));
        errors->Release();
    }
    return SUCCEEDED(result);
}

bool createShaders(MRTSFrontend *frontend) {
    static const char shaderSource[] = R"hlsl(
        struct VertexInput { float2 position : POSITION; float4 color : COLOR; };
        struct VertexOutput { float4 position : SV_POSITION; float4 color : COLOR; };
        VertexOutput vertexMain(VertexInput input) {
            VertexOutput output;
            output.position = float4(input.position, 0.0, 1.0);
            output.color = input.color;
            return output;
        }
        float4 pixelMain(VertexOutput input) : SV_TARGET { return input.color; }
    )hlsl";
    ID3DBlob *vertexBytecode = nullptr;
    ID3DBlob *pixelBytecode = nullptr;
    if (!compileShader(shaderSource, "vertexMain", "vs_4_0", &vertexBytecode) ||
        !compileShader(shaderSource, "pixelMain", "ps_4_0", &pixelBytecode)) {
        releaseCOM(vertexBytecode);
        releaseCOM(pixelBytecode);
        return false;
    }
    HRESULT result = frontend->device->CreateVertexShader(
        vertexBytecode->GetBufferPointer(),
        vertexBytecode->GetBufferSize(),
        nullptr,
        &frontend->vertexShader
    );
    if (SUCCEEDED(result)) {
        result = frontend->device->CreatePixelShader(
            pixelBytecode->GetBufferPointer(),
            pixelBytecode->GetBufferSize(),
            nullptr,
            &frontend->pixelShader
        );
    }
    D3D11_INPUT_ELEMENT_DESC layout[] = {
        {"POSITION", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 8, D3D11_INPUT_PER_VERTEX_DATA, 0}
    };
    if (SUCCEEDED(result)) {
        result = frontend->device->CreateInputLayout(
            layout,
            static_cast<UINT>(sizeof(layout) / sizeof(layout[0])),
            vertexBytecode->GetBufferPointer(),
            vertexBytecode->GetBufferSize(),
            &frontend->inputLayout
        );
    }
    vertexBytecode->Release();
    pixelBytecode->Release();
    return SUCCEEDED(result);
}

bool createRenderStates(MRTSFrontend *frontend) {
    D3D11_BLEND_DESC blend{};
    blend.RenderTarget[0].BlendEnable = TRUE;
    blend.RenderTarget[0].SrcBlend = D3D11_BLEND_SRC_ALPHA;
    blend.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
    blend.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
    blend.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
    blend.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
    blend.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
    blend.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    if (FAILED(frontend->device->CreateBlendState(&blend, &frontend->blendState))) {
        return false;
    }
    D3D11_RASTERIZER_DESC rasterizer{};
    rasterizer.FillMode = D3D11_FILL_SOLID;
    rasterizer.CullMode = D3D11_CULL_NONE;
    rasterizer.DepthClipEnable = TRUE;
    return SUCCEEDED(frontend->device->CreateRasterizerState(&rasterizer, &frontend->rasterizerState));
}

bool createGraphics(MRTSFrontend *frontend) {
    if (!createDevice(frontend, D3D_DRIVER_TYPE_HARDWARE)) {
        releaseDevice(frontend);
        if (!createDevice(frontend, D3D_DRIVER_TYPE_WARP)) {
            return false;
        }
    }
    if (!createRenderTarget(frontend) || !createShaders(frontend) || !createRenderStates(frontend)) {
        return false;
    }
    RECT bounds{};
    GetClientRect(frontend->window, &bounds);
    frontend->width = std::max<LONG>(1, bounds.right - bounds.left);
    frontend->height = std::max<LONG>(1, bounds.bottom - bounds.top);
    return true;
}

bool ensureVertexCapacity(MRTSFrontend *frontend, size_t required) {
    if (required <= frontend->vertexCapacity && frontend->vertexBuffer != nullptr) {
        return true;
    }
    size_t capacity = std::max<size_t>(4096, frontend->vertexCapacity);
    while (capacity < required) {
        capacity *= 2;
    }
    if (capacity > static_cast<size_t>(UINT_MAX) / sizeof(Vertex)) {
        return false;
    }
    releaseCOM(frontend->vertexBuffer);
    D3D11_BUFFER_DESC description{};
    description.ByteWidth = static_cast<UINT>(capacity * sizeof(Vertex));
    description.Usage = D3D11_USAGE_DYNAMIC;
    description.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    description.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    if (FAILED(frontend->device->CreateBuffer(&description, nullptr, &frontend->vertexBuffer))) {
        frontend->vertexCapacity = 0;
        return false;
    }
    frontend->vertexCapacity = capacity;
    return true;
}

Vertex vertex(float worldX, float worldZ, Color color) {
    return {
        clampFloat(worldX / kTerrainHalf, -1.0f, 1.0f),
        clampFloat(worldZ / kTerrainHalf, -1.0f, 1.0f),
        color.r,
        color.g,
        color.b,
        color.a
    };
}

void appendLine(
    std::vector<Vertex> &vertices,
    float x0,
    float z0,
    float x1,
    float z1,
    Color color
) {
    vertices.push_back(vertex(x0, z0, color));
    vertices.push_back(vertex(x1, z1, color));
}

void appendQuad(
    std::vector<Vertex> &vertices,
    float centerX,
    float centerZ,
    float half,
    float rotation,
    Color color
) {
    float cosine = std::cos(rotation);
    float sine = std::sin(rotation);
    float localX[] = {-half, half, half, -half};
    float localZ[] = {-half, -half, half, half};
    Vertex corners[4];
    for (int index = 0; index < 4; ++index) {
        float x = centerX + localX[index] * cosine - localZ[index] * sine;
        float z = centerZ + localX[index] * sine + localZ[index] * cosine;
        corners[index] = vertex(x, z, color);
    }
    int indices[] = {0, 1, 2, 0, 2, 3};
    for (int index : indices) {
        vertices.push_back(corners[index]);
    }
}

void appendQuadOutline(
    std::vector<Vertex> &vertices,
    float centerX,
    float centerZ,
    float half,
    Color color
) {
    appendLine(vertices, centerX - half, centerZ - half, centerX + half, centerZ - half, color);
    appendLine(vertices, centerX + half, centerZ - half, centerX + half, centerZ + half, color);
    appendLine(vertices, centerX + half, centerZ + half, centerX - half, centerZ + half, color);
    appendLine(vertices, centerX - half, centerZ + half, centerX - half, centerZ - half, color);
}

void appendDiamond(
    std::vector<Vertex> &vertices,
    float centerX,
    float centerZ,
    float radius,
    Color color
) {
    Vertex center = vertex(centerX, centerZ, color);
    Vertex points[] = {
        vertex(centerX, centerZ + radius, color),
        vertex(centerX + radius, centerZ, color),
        vertex(centerX, centerZ - radius, color),
        vertex(centerX - radius, centerZ, color)
    };
    for (int index = 0; index < 4; ++index) {
        vertices.push_back(center);
        vertices.push_back(points[index]);
        vertices.push_back(points[(index + 1) % 4]);
    }
}

void appendDiamondOutline(
    std::vector<Vertex> &vertices,
    float centerX,
    float centerZ,
    float radius,
    Color color
) {
    appendLine(vertices, centerX, centerZ + radius, centerX + radius, centerZ, color);
    appendLine(vertices, centerX + radius, centerZ, centerX, centerZ - radius, color);
    appendLine(vertices, centerX, centerZ - radius, centerX - radius, centerZ, color);
    appendLine(vertices, centerX - radius, centerZ, centerX, centerZ + radius, color);
}

Color factionColor(int32_t faction, bool enemy, float health) {
    static const Color colors[] = {
        {0.58f, 0.34f, 0.92f, 1.0f},
        {0.16f, 0.56f, 0.92f, 1.0f},
        {0.86f, 0.22f, 0.18f, 1.0f},
        {0.18f, 0.68f, 0.34f, 1.0f}
    };
    int32_t index = faction >= 0 ? faction % 4 : 0;
    Color result = colors[index];
    if (enemy && faction <= 0) {
        result = {0.86f, 0.22f, 0.18f, 1.0f};
    }
    float brightness = 0.42f + 0.58f * clampFloat(health, 0.0f, 1.0f);
    result.r *= brightness;
    result.g *= brightness;
    result.b *= brightness;
    return result;
}

Color resourceColor(int32_t kind) {
    static const Color colors[] = {
        {0.82f, 0.68f, 0.20f, 0.92f},
        {0.24f, 0.58f, 0.24f, 0.92f},
        {0.58f, 0.62f, 0.68f, 0.92f},
        {0.24f, 0.56f, 0.82f, 0.92f}
    };
    int32_t index = std::max<int32_t>(0, kind) % 4;
    return colors[index];
}

void buildGrid(std::vector<Vertex> &grid) {
    Color minor{0.28f, 0.36f, 0.25f, 0.34f};
    Color border{0.62f, 0.52f, 0.31f, 0.76f};
    for (int cell = -96; cell <= 96; cell += 12) {
        appendLine(grid, static_cast<float>(cell), -kTerrainHalf, static_cast<float>(cell), kTerrainHalf, minor);
        appendLine(grid, -kTerrainHalf, static_cast<float>(cell), kTerrainHalf, static_cast<float>(cell), minor);
    }
    appendQuadOutline(grid, 0, 0, kTerrainHalf, border);
}

void buildScene(
    MRTSFrontend *frontend,
    std::vector<Vertex> &triangles,
    std::vector<Vertex> &overlays
) {
    Color selection{1.0f, 0.83f, 0.18f, 1.0f};
    for (const MRTSResourceVisual &resource : frontend->resources) {
        if (resource.amount <= 0) {
            continue;
        }
        float radius = 1.5f + 0.18f * static_cast<float>(std::max<int32_t>(0, resource.style % 4));
        appendDiamond(triangles, resource.x, resource.z, radius, resourceColor(resource.kind));
    }
    for (const MRTSBuildingVisual &building : frontend->buildings) {
        if (building.health <= 0) {
            continue;
        }
        float half = building.kind == 5 || building.kind == 6 ? 2.0f : 2.8f;
        half += 0.12f * static_cast<float>(std::max<int32_t>(0, std::min<int32_t>(3, building.level)));
        Color color = factionColor(building.faction, building.enemy != 0, building.health);
        color.a = 0.45f + 0.55f * clampFloat(building.constructionProgress, 0.0f, 1.0f);
        appendQuad(triangles, building.x, building.z, half, building.rotationY, color);
        if (building.selected != 0) {
            appendQuadOutline(overlays, building.x, building.z, half + 0.7f, selection);
        }
    }
    for (const MRTSUnitVisual &unit : frontend->units) {
        if (unit.health <= 0) {
            continue;
        }
        float radius = unit.kind == 3 ? 1.7f : (unit.kind == 2 ? 1.55f : 1.3f);
        Color color = factionColor(unit.faction, unit.enemy != 0, unit.health);
        appendDiamond(triangles, unit.x, unit.z, radius, color);
        if (unit.selected != 0) {
            appendDiamondOutline(overlays, unit.x, unit.z, radius + 0.75f, selection);
        }
    }
}

void drawVertices(MRTSFrontend *frontend, const std::vector<Vertex> &vertices, D3D11_PRIMITIVE_TOPOLOGY topology) {
    if (vertices.empty() || !ensureVertexCapacity(frontend, vertices.size())) {
        return;
    }
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(frontend->context->Map(frontend->vertexBuffer, 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
        return;
    }
    std::memcpy(mapped.pData, vertices.data(), vertices.size() * sizeof(Vertex));
    frontend->context->Unmap(frontend->vertexBuffer, 0);
    UINT stride = sizeof(Vertex);
    UINT offset = 0;
    frontend->context->IASetVertexBuffers(0, 1, &frontend->vertexBuffer, &stride, &offset);
    frontend->context->IASetPrimitiveTopology(topology);
    frontend->context->Draw(static_cast<UINT>(vertices.size()), 0);
}

void releaseGraphics(MRTSFrontend *frontend) {
    if (frontend->context != nullptr) {
        frontend->context->ClearState();
    }
    releaseCOM(frontend->rasterizerState);
    releaseCOM(frontend->blendState);
    releaseCOM(frontend->vertexBuffer);
    releaseCOM(frontend->inputLayout);
    releaseCOM(frontend->pixelShader);
    releaseCOM(frontend->vertexShader);
    releaseRenderTarget(frontend);
    releaseDevice(frontend);
}

} // namespace

extern "C" MRTSFrontend *mrts_frontend_create(int32_t width, int32_t height, const char *titleUTF8) {
    auto *frontend = new MRTSFrontend();
    if (!createWindow(frontend, width, height, titleUTF8) || !createGraphics(frontend)) {
        releaseGraphics(frontend);
        if (frontend->window != nullptr) {
            DestroyWindow(frontend->window);
        }
        delete frontend;
        return nullptr;
    }
    return frontend;
}

extern "C" void mrts_frontend_destroy(MRTSFrontend *frontend) {
    if (frontend == nullptr) {
        return;
    }
    releaseGraphics(frontend);
    if (frontend->window != nullptr) {
        DestroyWindow(frontend->window);
    }
    delete frontend;
}

extern "C" int32_t mrts_frontend_poll(MRTSFrontend *frontend, MRTSFrontendInput *input) {
    if (frontend == nullptr || input == nullptr) {
        return 0;
    }
    frontend->leftPressed = false;
    frontend->rightPressed = false;
    frontend->escapePressed = false;
    frontend->stopPressed = false;
    frontend->holdPressed = false;
    frontend->productionKindPressed = -1;
    frontend->buildKindPressed = -1;
    frontend->upgradePressed = false;
    frontend->cancelQueuePressed = false;
    frontend->ejectPressed = false;
    frontend->shiftDown = false;
    MSG message{};
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        if (message.message == WM_QUIT) {
            frontend->quitRequested = true;
            break;
        }
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    input->quitRequested = frontend->quitRequested ? 1 : 0;
    input->leftPressed = frontend->leftPressed ? 1 : 0;
    input->rightPressed = frontend->rightPressed ? 1 : 0;
    input->escapePressed = frontend->escapePressed ? 1 : 0;
    input->stopPressed = frontend->stopPressed ? 1 : 0;
    input->holdPressed = frontend->holdPressed ? 1 : 0;
    input->productionKindPressed = frontend->productionKindPressed;
    input->buildKindPressed = frontend->buildKindPressed;
    input->upgradePressed = frontend->upgradePressed ? 1 : 0;
    input->cancelQueuePressed = frontend->cancelQueuePressed ? 1 : 0;
    input->ejectPressed = frontend->ejectPressed ? 1 : 0;
    input->shiftDown = frontend->shiftDown ? 1 : 0;
    input->worldX = frontend->clickWorldX;
    input->worldZ = frontend->clickWorldZ;
    return frontend->quitRequested ? 0 : 1;
}

extern "C" void mrts_frontend_set_title(MRTSFrontend *frontend, const char *titleUTF8) {
    if (frontend == nullptr || frontend->window == nullptr) {
        return;
    }
    std::wstring title = wideString(titleUTF8);
    SetWindowTextW(frontend->window, title.c_str());
}

extern "C" void mrts_frontend_set_scene(
    MRTSFrontend *frontend,
    const MRTSUnitVisual *units,
    int32_t unitCount,
    const MRTSBuildingVisual *buildings,
    int32_t buildingCount,
    const MRTSResourceVisual *resources,
    int32_t resourceCount
) {
    if (frontend == nullptr) {
        return;
    }
    int32_t safeUnitCount = std::max<int32_t>(0, std::min<int32_t>(kMaximumVisualCount, unitCount));
    int32_t safeBuildingCount = std::max<int32_t>(0, std::min<int32_t>(kMaximumVisualCount, buildingCount));
    int32_t safeResourceCount = std::max<int32_t>(0, std::min<int32_t>(kMaximumVisualCount, resourceCount));
    if (units != nullptr && safeUnitCount > 0) {
        frontend->units.assign(units, units + safeUnitCount);
    } else {
        frontend->units.clear();
    }
    if (buildings != nullptr && safeBuildingCount > 0) {
        frontend->buildings.assign(buildings, buildings + safeBuildingCount);
    } else {
        frontend->buildings.clear();
    }
    if (resources != nullptr && safeResourceCount > 0) {
        frontend->resources.assign(resources, resources + safeResourceCount);
    } else {
        frontend->resources.clear();
    }
}

extern "C" void mrts_frontend_render(MRTSFrontend *frontend) {
    if (frontend == nullptr || frontend->renderTarget == nullptr || frontend->quitRequested) {
        return;
    }
    const float terrainColor[] = {0.045f, 0.090f, 0.052f, 1.0f};
    frontend->context->OMSetRenderTargets(1, &frontend->renderTarget, nullptr);
    frontend->context->ClearRenderTargetView(frontend->renderTarget, terrainColor);
    D3D11_VIEWPORT viewport{};
    viewport.Width = static_cast<float>(frontend->width);
    viewport.Height = static_cast<float>(frontend->height);
    viewport.MinDepth = 0;
    viewport.MaxDepth = 1;
    frontend->context->RSSetViewports(1, &viewport);
    frontend->context->RSSetState(frontend->rasterizerState);
    frontend->context->IASetInputLayout(frontend->inputLayout);
    frontend->context->VSSetShader(frontend->vertexShader, nullptr, 0);
    frontend->context->PSSetShader(frontend->pixelShader, nullptr, 0);
    float blendFactor[] = {0, 0, 0, 0};
    frontend->context->OMSetBlendState(frontend->blendState, blendFactor, 0xffffffff);

    std::vector<Vertex> grid;
    std::vector<Vertex> triangles;
    std::vector<Vertex> overlays;
    grid.reserve(80);
    triangles.reserve(
        frontend->units.size() * 12 +
        frontend->buildings.size() * 6 +
        frontend->resources.size() * 12
    );
    overlays.reserve(frontend->units.size() * 8 + frontend->buildings.size() * 8);
    buildGrid(grid);
    buildScene(frontend, triangles, overlays);
    drawVertices(frontend, grid, D3D11_PRIMITIVE_TOPOLOGY_LINELIST);
    drawVertices(frontend, triangles, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    drawVertices(frontend, overlays, D3D11_PRIMITIVE_TOPOLOGY_LINELIST);
    HRESULT presentResult = frontend->swapChain->Present(1, 0);
    if (FAILED(presentResult)) {
        frontend->quitRequested = true;
    }
}

#else

struct MRTSFrontend {};

extern "C" MRTSFrontend *mrts_frontend_create(int32_t, int32_t, const char *) {
    return nullptr;
}

extern "C" void mrts_frontend_destroy(MRTSFrontend *) {}

extern "C" int32_t mrts_frontend_poll(MRTSFrontend *, MRTSFrontendInput *input) {
    if (input != nullptr) {
        std::memset(input, 0, sizeof(*input));
        input->quitRequested = 1;
    }
    return 0;
}

extern "C" void mrts_frontend_set_title(MRTSFrontend *, const char *) {}

extern "C" void mrts_frontend_set_scene(
    MRTSFrontend *,
    const MRTSUnitVisual *,
    int32_t,
    const MRTSBuildingVisual *,
    int32_t,
    const MRTSResourceVisual *,
    int32_t
) {}

extern "C" void mrts_frontend_render(MRTSFrontend *) {}

#endif
