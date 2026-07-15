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
#include <DirectXMath.h>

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
    float z;
    float normalX;
    float normalY;
    float normalZ;
    float r;
    float g;
    float b;
    float a;
};

struct SceneConstants {
    DirectX::XMFLOAT4X4 viewProjection;
    DirectX::XMFLOAT4 lightDirection;
};

struct Point3 {
    float x;
    float y;
    float z;
};

} // namespace

struct MRTSFrontend {
    HWND window = nullptr;
    ID3D11Device *device = nullptr;
    ID3D11DeviceContext *context = nullptr;
    IDXGISwapChain *swapChain = nullptr;
    ID3D11RenderTargetView *renderTarget = nullptr;
    ID3D11DepthStencilView *depthTarget = nullptr;
    ID3D11VertexShader *vertexShader = nullptr;
    ID3D11PixelShader *pixelShader = nullptr;
    ID3D11InputLayout *inputLayout = nullptr;
    ID3D11Buffer *vertexBuffer = nullptr;
    ID3D11Buffer *constantBuffer = nullptr;
    ID3D11BlendState *blendState = nullptr;
    ID3D11DepthStencilState *depthState = nullptr;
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
    bool cameraUp = false;
    bool cameraDown = false;
    bool cameraLeft = false;
    bool cameraRight = false;
    bool cameraRotateLeft = false;
    bool cameraRotateRight = false;
    float cameraTargetX = 0;
    float cameraTargetZ = 0;
    float cameraYaw = 0.72f;
    float cameraSpan = 118.0f;
    ULONGLONG lastCameraTick = 0;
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
    releaseCOM(frontend->depthTarget);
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
    D3D11_TEXTURE2D_DESC backDescription{};
    backBuffer->GetDesc(&backDescription);
    result = frontend->device->CreateRenderTargetView(backBuffer, nullptr, &frontend->renderTarget);
    backBuffer->Release();
    if (FAILED(result)) {
        return false;
    }

    D3D11_TEXTURE2D_DESC depthDescription{};
    depthDescription.Width = backDescription.Width;
    depthDescription.Height = backDescription.Height;
    depthDescription.MipLevels = 1;
    depthDescription.ArraySize = 1;
    depthDescription.Format = DXGI_FORMAT_D24_UNORM_S8_UINT;
    depthDescription.SampleDesc.Count = 1;
    depthDescription.Usage = D3D11_USAGE_DEFAULT;
    depthDescription.BindFlags = D3D11_BIND_DEPTH_STENCIL;
    ID3D11Texture2D *depthTexture = nullptr;
    result = frontend->device->CreateTexture2D(&depthDescription, nullptr, &depthTexture);
    if (SUCCEEDED(result)) {
        result = frontend->device->CreateDepthStencilView(depthTexture, nullptr, &frontend->depthTarget);
    }
    releaseCOM(depthTexture);
    if (FAILED(result)) {
        releaseRenderTarget(frontend);
        return false;
    }
    return true;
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

DirectX::XMMATRIX cameraViewProjection(const MRTSFrontend *frontend) {
    using namespace DirectX;
    float aspect = static_cast<float>(std::max<int32_t>(1, frontend->width)) /
        static_cast<float>(std::max<int32_t>(1, frontend->height));
    float horizontalDistance = frontend->cameraSpan * 0.62f;
    float cameraHeight = frontend->cameraSpan * 0.78f;
    XMVECTOR target = XMVectorSet(frontend->cameraTargetX, 0, frontend->cameraTargetZ, 1);
    XMVECTOR eye = XMVectorSet(
        frontend->cameraTargetX + std::sin(frontend->cameraYaw) * horizontalDistance,
        cameraHeight,
        frontend->cameraTargetZ + std::cos(frontend->cameraYaw) * horizontalDistance,
        1
    );
    XMMATRIX view = XMMatrixLookAtLH(eye, target, XMVectorSet(0, 1, 0, 0));
    XMMATRIX projection = XMMatrixOrthographicLH(
        frontend->cameraSpan * aspect,
        frontend->cameraSpan,
        0.5f,
        500.0f
    );
    return view * projection;
}

bool screenToWorld(MRTSFrontend *frontend, float pixelX, float pixelY, float &worldX, float &worldZ) {
    using namespace DirectX;
    float width = static_cast<float>(std::max<int32_t>(1, frontend->width));
    float height = static_cast<float>(std::max<int32_t>(1, frontend->height));
    float normalizedX = pixelX * 2.0f / width - 1.0f;
    float normalizedY = 1.0f - pixelY * 2.0f / height;
    XMMATRIX inverse = XMMatrixInverse(nullptr, cameraViewProjection(frontend));
    XMVECTOR nearPoint = XMVector3TransformCoord(XMVectorSet(normalizedX, normalizedY, 0, 1), inverse);
    XMVECTOR farPoint = XMVector3TransformCoord(XMVectorSet(normalizedX, normalizedY, 1, 1), inverse);
    XMVECTOR direction = XMVectorSubtract(farPoint, nearPoint);
    float directionY = XMVectorGetY(direction);
    if (std::abs(directionY) < 0.0001f) {
        return false;
    }
    float distance = -XMVectorGetY(nearPoint) / directionY;
    if (distance < 0) {
        return false;
    }
    XMVECTOR groundPoint = XMVectorAdd(nearPoint, XMVectorScale(direction, distance));
    worldX = clampFloat(XMVectorGetX(groundPoint), -kTerrainHalf, kTerrainHalf);
    worldZ = clampFloat(XMVectorGetZ(groundPoint), -kTerrainHalf, kTerrainHalf);
    return true;
}

void recordClick(MRTSFrontend *frontend, LPARAM coordinates, bool left) {
    RECT bounds{};
    GetClientRect(frontend->window, &bounds);
    float width = static_cast<float>(std::max<LONG>(1, bounds.right - bounds.left));
    float height = static_cast<float>(std::max<LONG>(1, bounds.bottom - bounds.top));
    float x = clampFloat(static_cast<float>(GET_X_LPARAM(coordinates)), 0, width);
    float y = clampFloat(static_cast<float>(GET_Y_LPARAM(coordinates)), 0, height);
    screenToWorld(frontend, x, y, frontend->clickWorldX, frontend->clickWorldZ);
    frontend->leftPressed = left;
    frontend->rightPressed = !left;
    frontend->shiftDown = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
}

bool setCameraKey(MRTSFrontend *frontend, WPARAM key, bool pressed) {
    switch (key) {
    case VK_UP:
        frontend->cameraUp = pressed;
        return true;
    case VK_DOWN:
        frontend->cameraDown = pressed;
        return true;
    case VK_LEFT:
        frontend->cameraLeft = pressed;
        return true;
    case VK_RIGHT:
        frontend->cameraRight = pressed;
        return true;
    case 'Q':
        frontend->cameraRotateLeft = pressed;
        return true;
    case 'R':
        frontend->cameraRotateRight = pressed;
        return true;
    default:
        return false;
    }
}

void clearCameraKeys(MRTSFrontend *frontend) {
    frontend->cameraUp = false;
    frontend->cameraDown = false;
    frontend->cameraLeft = false;
    frontend->cameraRight = false;
    frontend->cameraRotateLeft = false;
    frontend->cameraRotateRight = false;
}

void updateCamera(MRTSFrontend *frontend) {
    ULONGLONG currentTick = GetTickCount64();
    if (frontend->lastCameraTick == 0) {
        frontend->lastCameraTick = currentTick;
        return;
    }
    float elapsed = static_cast<float>(currentTick - frontend->lastCameraTick) / 1000.0f;
    frontend->lastCameraTick = currentTick;
    elapsed = clampFloat(elapsed, 0, 0.05f);

    float rotate = (frontend->cameraRotateRight ? 1.0f : 0.0f) -
        (frontend->cameraRotateLeft ? 1.0f : 0.0f);
    frontend->cameraYaw += rotate * elapsed * 1.25f;

    float horizontal = (frontend->cameraRight ? 1.0f : 0.0f) -
        (frontend->cameraLeft ? 1.0f : 0.0f);
    float vertical = (frontend->cameraUp ? 1.0f : 0.0f) -
        (frontend->cameraDown ? 1.0f : 0.0f);
    float movementLength = std::sqrt(horizontal * horizontal + vertical * vertical);
    if (movementLength > 0) {
        horizontal /= movementLength;
        vertical /= movementLength;
        float sine = std::sin(frontend->cameraYaw);
        float cosine = std::cos(frontend->cameraYaw);
        float rightX = cosine;
        float rightZ = -sine;
        float forwardX = -sine;
        float forwardZ = -cosine;
        float distance = elapsed * (16.0f + frontend->cameraSpan * 0.38f);
        frontend->cameraTargetX += (rightX * horizontal + forwardX * vertical) * distance;
        frontend->cameraTargetZ += (rightZ * horizontal + forwardZ * vertical) * distance;
        float targetLimit = kTerrainHalf - 8.0f;
        frontend->cameraTargetX = clampFloat(frontend->cameraTargetX, -targetLimit, targetLimit);
        frontend->cameraTargetZ = clampFloat(frontend->cameraTargetZ, -targetLimit, targetLimit);
    }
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
    case WM_MOUSEWHEEL: {
        float wheelSteps = static_cast<float>(GET_WHEEL_DELTA_WPARAM(wParam)) /
            static_cast<float>(WHEEL_DELTA);
        frontend->cameraSpan *= std::pow(0.84f, wheelSteps);
        frontend->cameraSpan = clampFloat(frontend->cameraSpan, 34.0f, 190.0f);
        return 0;
    }
    case WM_KEYDOWN:
        if (setCameraKey(frontend, wParam, true)) {
            return 0;
        }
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
    case WM_KEYUP:
        if (setCameraKey(frontend, wParam, false)) {
            return 0;
        }
        break;
    case WM_KILLFOCUS:
        clearCameraKeys(frontend);
        return 0;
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
        cbuffer SceneConstants : register(b0) {
            row_major float4x4 viewProjection;
            float4 lightDirection;
        };
        struct VertexInput {
            float3 position : POSITION;
            float3 normal : NORMAL;
            float4 color : COLOR;
        };
        struct VertexOutput { float4 position : SV_POSITION; float4 color : COLOR; };
        VertexOutput vertexMain(VertexInput input) {
            VertexOutput output;
            output.position = mul(float4(input.position, 1.0), viewProjection);
            float normalLength = dot(input.normal, input.normal);
            float lighting = 1.0;
            if (normalLength > 0.001) {
                lighting = 0.48 + 0.52 * saturate(dot(normalize(input.normal), normalize(lightDirection.xyz)));
            }
            output.color = float4(input.color.rgb * lighting, input.color.a);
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
        {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"NORMAL", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 12, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 24, D3D11_INPUT_PER_VERTEX_DATA, 0}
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
    if (SUCCEEDED(result)) {
        D3D11_BUFFER_DESC constants{};
        constants.ByteWidth = sizeof(SceneConstants);
        constants.Usage = D3D11_USAGE_DEFAULT;
        constants.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        result = frontend->device->CreateBuffer(&constants, nullptr, &frontend->constantBuffer);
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
    D3D11_DEPTH_STENCIL_DESC depth{};
    depth.DepthEnable = TRUE;
    depth.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ALL;
    depth.DepthFunc = D3D11_COMPARISON_LESS_EQUAL;
    if (FAILED(frontend->device->CreateDepthStencilState(&depth, &frontend->depthState))) {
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
    RECT bounds{};
    GetClientRect(frontend->window, &bounds);
    frontend->width = std::max<LONG>(1, bounds.right - bounds.left);
    frontend->height = std::max<LONG>(1, bounds.bottom - bounds.top);
    if (!createRenderTarget(frontend) || !createShaders(frontend) || !createRenderStates(frontend)) {
        return false;
    }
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

Point3 normalized(Point3 value) {
    float length = std::sqrt(value.x * value.x + value.y * value.y + value.z * value.z);
    if (length < 0.0001f) {
        return {0, 1, 0};
    }
    return {value.x / length, value.y / length, value.z / length};
}

Vertex vertex(Point3 position, Point3 normal, Color color) {
    return {
        position.x,
        position.y,
        position.z,
        normal.x,
        normal.y,
        normal.z,
        color.r,
        color.g,
        color.b,
        color.a
    };
}

void appendTriangleWithNormal(
    std::vector<Vertex> &vertices,
    Point3 first,
    Point3 second,
    Point3 third,
    Point3 normal,
    Color color
) {
    vertices.push_back(vertex(first, normal, color));
    vertices.push_back(vertex(second, normal, color));
    vertices.push_back(vertex(third, normal, color));
}

void appendTriangle(
    std::vector<Vertex> &vertices,
    Point3 first,
    Point3 second,
    Point3 third,
    Color color
) {
    Point3 normal = normalized(cross(subtract(second, first), subtract(third, first)));
    appendTriangleWithNormal(vertices, first, second, third, normal, color);
}

void appendLine(
    std::vector<Vertex> &vertices,
    Point3 first,
    Point3 second,
    Color color
) {
    Point3 unlit{0, 0, 0};
    vertices.push_back(vertex(first, unlit, color));
    vertices.push_back(vertex(second, unlit, color));
}

Point3 rotateAroundY(Point3 point, float centerX, float centerZ, float rotation) {
    float cosine = std::cos(rotation);
    float sine = std::sin(rotation);
    float localX = point.x - centerX;
    float localZ = point.z - centerZ;
    return {
        centerX + localX * cosine - localZ * sine,
        point.y,
        centerZ + localX * sine + localZ * cosine
    };
}

void appendBox(
    std::vector<Vertex> &vertices,
    float centerX,
    float baseY,
    float centerZ,
    float halfX,
    float height,
    float halfZ,
    float rotation,
    Color color
) {
    Point3 corners[] = {
        {centerX - halfX, baseY, centerZ - halfZ},
        {centerX + halfX, baseY, centerZ - halfZ},
        {centerX + halfX, baseY, centerZ + halfZ},
        {centerX - halfX, baseY, centerZ + halfZ},
        {centerX - halfX, baseY + height, centerZ - halfZ},
        {centerX + halfX, baseY + height, centerZ - halfZ},
        {centerX + halfX, baseY + height, centerZ + halfZ},
        {centerX - halfX, baseY + height, centerZ + halfZ}
    };
    for (Point3 &corner : corners) {
        corner = rotateAroundY(corner, centerX, centerZ, rotation);
    }
    const int faces[][4] = {
        {0, 4, 5, 1},
        {1, 5, 6, 2},
        {2, 6, 7, 3},
        {3, 7, 4, 0},
        {4, 7, 6, 5}
    };
    for (const auto &face : faces) {
        appendTriangle(vertices, corners[face[0]], corners[face[1]], corners[face[2]], color);
        appendTriangle(vertices, corners[face[0]], corners[face[2]], corners[face[3]], color);
    }
}

void appendPyramid(
    std::vector<Vertex> &vertices,
    float centerX,
    float baseY,
    float centerZ,
    float radius,
    float height,
    float rotation,
    int sides,
    Color color
) {
    sides = std::max(3, sides);
    Point3 top{centerX, baseY + height, centerZ};
    std::vector<Point3> ring;
    ring.reserve(static_cast<size_t>(sides));
    constexpr float twoPi = 6.28318530718f;
    for (int index = 0; index < sides; ++index) {
        float angle = rotation + twoPi * static_cast<float>(index) / static_cast<float>(sides);
        ring.push_back({
            centerX + std::cos(angle) * radius,
            baseY,
            centerZ + std::sin(angle) * radius
        });
    }
    for (int index = 0; index < sides; ++index) {
        int next = (index + 1) % sides;
        appendTriangle(vertices, ring[index], top, ring[next], color);
    }
}

void appendCrystal(
    std::vector<Vertex> &vertices,
    float centerX,
    float baseY,
    float centerZ,
    float radius,
    float height,
    int sides,
    Color color
) {
    Point3 top{centerX, baseY + height, centerZ};
    Point3 bottom{centerX, baseY, centerZ};
    float ringY = baseY + height * 0.38f;
    std::vector<Point3> ring;
    ring.reserve(static_cast<size_t>(sides));
    constexpr float twoPi = 6.28318530718f;
    for (int index = 0; index < sides; ++index) {
        float angle = twoPi * static_cast<float>(index) / static_cast<float>(sides);
        ring.push_back({centerX + std::cos(angle) * radius, ringY, centerZ + std::sin(angle) * radius});
    }
    for (int index = 0; index < sides; ++index) {
        int next = (index + 1) % sides;
        appendTriangle(vertices, ring[index], top, ring[next], color);
        appendTriangle(vertices, ring[next], bottom, ring[index], color);
    }
}

void appendGroundRing(
    std::vector<Vertex> &vertices,
    float centerX,
    float groundY,
    float centerZ,
    float radius,
    Color color
) {
    constexpr int segments = 24;
    constexpr float twoPi = 6.28318530718f;
    for (int index = 0; index < segments; ++index) {
        float firstAngle = twoPi * static_cast<float>(index) / static_cast<float>(segments);
        float secondAngle = twoPi * static_cast<float>(index + 1) / static_cast<float>(segments);
        appendLine(
            vertices,
            {centerX + std::cos(firstAngle) * radius, groundY + 0.09f, centerZ + std::sin(firstAngle) * radius},
            {centerX + std::cos(secondAngle) * radius, groundY + 0.09f, centerZ + std::sin(secondAngle) * radius},
            color
        );
    }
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

void buildTerrain(std::vector<Vertex> &terrain) {
    constexpr int tileSize = 12;
    Point3 up{0, 1, 0};
    Color grass[] = {
        {0.20f, 0.31f, 0.16f, 1.0f},
        {0.23f, 0.35f, 0.18f, 1.0f},
        {0.18f, 0.29f, 0.15f, 1.0f}
    };
    for (int x = -96; x < 96; x += tileSize) {
        for (int z = -96; z < 96; z += tileSize) {
            int variant = std::abs(x / tileSize + z / tileSize * 3) % 3;
            Color color = grass[variant];
            Point3 first{static_cast<float>(x), -0.08f, static_cast<float>(z)};
            Point3 second{static_cast<float>(x + tileSize), -0.08f, static_cast<float>(z)};
            Point3 third{static_cast<float>(x + tileSize), -0.08f, static_cast<float>(z + tileSize)};
            Point3 fourth{static_cast<float>(x), -0.08f, static_cast<float>(z + tileSize)};
            appendTriangleWithNormal(terrain, first, third, second, up, color);
            appendTriangleWithNormal(terrain, first, fourth, third, up, color);
        }
    }
}

void buildGrid(std::vector<Vertex> &grid) {
    Color minor{0.48f, 0.56f, 0.35f, 0.24f};
    Color border{0.76f, 0.60f, 0.31f, 0.92f};
    for (int cell = -96; cell <= 96; cell += 12) {
        appendLine(
            grid,
            {static_cast<float>(cell), 0, -kTerrainHalf},
            {static_cast<float>(cell), 0, kTerrainHalf},
            minor
        );
        appendLine(
            grid,
            {-kTerrainHalf, 0, static_cast<float>(cell)},
            {kTerrainHalf, 0, static_cast<float>(cell)},
            minor
        );
    }
    appendLine(grid, {-kTerrainHalf, 0.03f, -kTerrainHalf}, {kTerrainHalf, 0.03f, -kTerrainHalf}, border);
    appendLine(grid, {kTerrainHalf, 0.03f, -kTerrainHalf}, {kTerrainHalf, 0.03f, kTerrainHalf}, border);
    appendLine(grid, {kTerrainHalf, 0.03f, kTerrainHalf}, {-kTerrainHalf, 0.03f, kTerrainHalf}, border);
    appendLine(grid, {-kTerrainHalf, 0.03f, kTerrainHalf}, {-kTerrainHalf, 0.03f, -kTerrainHalf}, border);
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
        float styleScale = 1.0f + 0.1f * static_cast<float>(std::max<int32_t>(0, resource.style % 4));
        Color color = resourceColor(resource.kind);
        appendCrystal(triangles, resource.x, resource.y, resource.z, 1.25f * styleScale, 3.4f * styleScale, 5, color);
        appendCrystal(
            triangles,
            resource.x + 1.05f,
            resource.y,
            resource.z - 0.65f,
            0.58f * styleScale,
            1.9f * styleScale,
            4,
            color
        );
    }
    for (const MRTSBuildingVisual &building : frontend->buildings) {
        if (building.health <= 0) {
            continue;
        }
        float half = building.kind == 5 || building.kind == 6 ? 2.1f : 2.9f;
        half += 0.12f * static_cast<float>(std::max<int32_t>(0, std::min<int32_t>(3, building.level)));
        Color color = factionColor(building.faction, building.enemy != 0, building.health);
        float progress = clampFloat(building.constructionProgress, 0.0f, 1.0f);
        color.a = 0.62f + 0.38f * progress;
        float plannedHeight = 3.8f + 0.42f * static_cast<float>(std::max<int32_t>(0, building.level));
        if (building.kind == 5 || building.kind == 6) {
            plannedHeight += 2.1f;
        } else if (building.kind % 3 == 0) {
            plannedHeight += 1.1f;
        }
        float height = plannedHeight * (0.16f + 0.84f * progress);
        float bodyHeight = height * 0.72f;
        appendBox(
            triangles,
            building.x,
            building.y,
            building.z,
            half,
            bodyHeight,
            half,
            building.rotationY,
            color
        );
        Color roof = color;
        roof.r *= 0.78f;
        roof.g *= 0.67f;
        roof.b *= 0.58f;
        appendPyramid(
            triangles,
            building.x,
            building.y + bodyHeight,
            building.z,
            half * 1.42f,
            std::max(0.25f, height - bodyHeight),
            building.rotationY + 0.78539816339f,
            4,
            roof
        );
        if (building.selected != 0) {
            appendGroundRing(overlays, building.x, building.y, building.z, half * 1.5f, selection);
        }
    }
    for (const MRTSUnitVisual &unit : frontend->units) {
        if (unit.health <= 0) {
            continue;
        }
        float radius = unit.kind == 3 ? 1.35f : (unit.kind == 2 ? 1.12f : 0.92f);
        float height = unit.kind == 3 ? 3.7f : (unit.kind == 2 ? 3.0f : 2.5f);
        Color color = factionColor(unit.faction, unit.enemy != 0, unit.health);
        Color base = color;
        base.r *= 0.72f;
        base.g *= 0.72f;
        base.b *= 0.72f;
        appendBox(triangles, unit.x, unit.y, unit.z, radius * 0.55f, height * 0.26f, radius * 0.55f, 0, base);
        appendPyramid(
            triangles,
            unit.x,
            unit.y + height * 0.18f,
            unit.z,
            radius,
            height * 0.82f,
            0.35f * static_cast<float>(unit.kind),
            4 + std::max<int32_t>(0, unit.kind) % 3,
            color
        );
        if (unit.selected != 0) {
            appendGroundRing(overlays, unit.x, unit.y, unit.z, radius + 0.72f, selection);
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

void updateSceneConstants(MRTSFrontend *frontend) {
    using namespace DirectX;
    SceneConstants constants{};
    XMStoreFloat4x4(
        &constants.viewProjection,
        cameraViewProjection(frontend)
    );
    constants.lightDirection = XMFLOAT4(-0.42f, 0.86f, -0.29f, 0);
    frontend->context->UpdateSubresource(frontend->constantBuffer, 0, nullptr, &constants, 0, 0);
    frontend->context->VSSetConstantBuffers(0, 1, &frontend->constantBuffer);
}

void releaseGraphics(MRTSFrontend *frontend) {
    if (frontend->context != nullptr) {
        frontend->context->ClearState();
    }
    releaseCOM(frontend->rasterizerState);
    releaseCOM(frontend->depthState);
    releaseCOM(frontend->blendState);
    releaseCOM(frontend->constantBuffer);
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
    updateCamera(frontend);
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
    if (frontend == nullptr || frontend->renderTarget == nullptr || frontend->depthTarget == nullptr ||
        frontend->constantBuffer == nullptr || frontend->quitRequested) {
        return;
    }
    const float skyColor[] = {0.055f, 0.085f, 0.11f, 1.0f};
    frontend->context->OMSetRenderTargets(1, &frontend->renderTarget, frontend->depthTarget);
    frontend->context->ClearRenderTargetView(frontend->renderTarget, skyColor);
    frontend->context->ClearDepthStencilView(
        frontend->depthTarget,
        D3D11_CLEAR_DEPTH | D3D11_CLEAR_STENCIL,
        1.0f,
        0
    );
    D3D11_VIEWPORT viewport{};
    viewport.Width = static_cast<float>(frontend->width);
    viewport.Height = static_cast<float>(frontend->height);
    viewport.MinDepth = 0;
    viewport.MaxDepth = 1;
    frontend->context->RSSetViewports(1, &viewport);
    frontend->context->RSSetState(frontend->rasterizerState);
    frontend->context->OMSetDepthStencilState(frontend->depthState, 0);
    frontend->context->IASetInputLayout(frontend->inputLayout);
    frontend->context->VSSetShader(frontend->vertexShader, nullptr, 0);
    frontend->context->PSSetShader(frontend->pixelShader, nullptr, 0);
    updateSceneConstants(frontend);
    float blendFactor[] = {0, 0, 0, 0};
    frontend->context->OMSetBlendState(frontend->blendState, blendFactor, 0xffffffff);

    std::vector<Vertex> terrain;
    std::vector<Vertex> grid;
    std::vector<Vertex> triangles;
    std::vector<Vertex> overlays;
    terrain.reserve(1536);
    grid.reserve(80);
    triangles.reserve(
        frontend->units.size() * 48 +
        frontend->buildings.size() * 42 +
        frontend->resources.size() * 54
    );
    overlays.reserve(frontend->units.size() * 48 + frontend->buildings.size() * 48);
    buildTerrain(terrain);
    buildGrid(grid);
    buildScene(frontend, triangles, overlays);
    drawVertices(frontend, terrain, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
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
