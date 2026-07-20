#include "WindowsFrontend.h"
#include "SharedUILayout.h"

#include <algorithm>
#include <array>
#include <climits>
#include <cmath>
#include <cstring>
#include <cwchar>
#include <cwctype>
#include <deque>
#include <string>
#include <utility>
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

#include "WindowsAssets.h"

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "d3dcompiler.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "user32.lib")

namespace {

constexpr float kTerrainHalf = 96.0f;
constexpr int32_t kMapGridSize = 192;
constexpr int32_t kMapCellCount = kMapGridSize * kMapGridSize;
constexpr int32_t kTerrainSampleStep = 2;
constexpr int32_t kMaximumVisualCount = 100000;
constexpr size_t kMaximumFrontendEvents = 1024;
constexpr int32_t kMaximumHUDActions = 16;
constexpr wchar_t kWindowClassName[] = L"MiniRTSWindowsFrontend";

enum ControlID : int32_t {
    kFactionCombo = 100,
    kDifficultyCombo = 101,
    kHostEdit = 102,
    kPortEdit = 103,
    kRoomEdit = 104,
    kNewGameButton = 110,
    kHostGameButton = 111,
    kJoinGameButton = 112,
    kQuitGameButton = 113,
    kHostInternetButton = 114,
    kJoinInternetButton = 115,
    kMatchMenuButton = 120,
    kMatchQuitButton = 121,
    kMinimapButton = 130,
    kDiplomacyPanel = 131,
    kDiplomacyButton = 132,
    kTechnologyProgress = 133,
    kHUDButtonBase = 200
};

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

using Vertex = MRTSAssetVertex;

struct SceneConstants {
    DirectX::XMFLOAT4X4 viewProjection;
    DirectX::XMFLOAT4X4 model;
    DirectX::XMFLOAT4X4 normalTransform;
    DirectX::XMFLOAT4 lightDirection;
    DirectX::XMFLOAT4 tint;
    DirectX::XMFLOAT4 material;
};

static_assert(sizeof(SceneConstants) % 16 == 0, "D3D constant buffers require 16-byte alignment");

struct Point3 {
    float x;
    float y;
    float z;
};

struct HUDActionsCopy {
    int32_t actionID = MRTS_ACTION_NONE;
    int32_t argument = 0;
    bool enabled = false;
    std::wstring label;
};

} // namespace

struct MRTSFrontend {
    HWND window = nullptr;
    HICON applicationIconLarge = nullptr;
    HICON applicationIconSmall = nullptr;
    ID3D11Device *device = nullptr;
    ID3D11DeviceContext *context = nullptr;
    IDXGISwapChain *swapChain = nullptr;
    ID3D11RenderTargetView *renderTarget = nullptr;
    ID3D11DepthStencilView *depthTarget = nullptr;
    ID3D11VertexShader *vertexShader = nullptr;
    ID3D11VertexShader *animatedVertexShader = nullptr;
    ID3D11PixelShader *pixelShader = nullptr;
    ID3D11InputLayout *inputLayout = nullptr;
    ID3D11InputLayout *animatedInputLayout = nullptr;
    ID3D11Buffer *vertexBuffer = nullptr;
    ID3D11Buffer *constantBuffer = nullptr;
    ID3D11BlendState *blendState = nullptr;
    ID3D11DepthStencilState *depthState = nullptr;
    ID3D11RasterizerState *rasterizerState = nullptr;
    ID3D11Buffer *mapTerrainBuffer = nullptr;
    ID3D11Buffer *mapWaterBuffer = nullptr;
    ID3D11Texture2D *visibilityTexture = nullptr;
    ID3D11ShaderResourceView *visibilityTextureView = nullptr;
    size_t vertexCapacity = 0;
    UINT mapTerrainVertexCount = 0;
    UINT mapWaterVertexCount = 0;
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
    MRTSScreen screen = MRTS_SCREEN_GAME;
    std::deque<MRTSFrontendEvent> events;
    bool selecting = false;
    POINT selectionStart{};
    POINT selectionCurrent{};
    HFONT uiFont = nullptr;
    bool ownsUIFont = false;
    HWND menuTitle = nullptr;
    HWND factionLabel = nullptr;
    HWND factionCombo = nullptr;
    HWND difficultyLabel = nullptr;
    HWND difficultyCombo = nullptr;
    HWND hostLabel = nullptr;
    HWND hostEdit = nullptr;
    HWND portLabel = nullptr;
    HWND portEdit = nullptr;
    HWND roomLabel = nullptr;
    HWND roomEdit = nullptr;
    HWND newGameButton = nullptr;
    HWND hostGameButton = nullptr;
    HWND joinGameButton = nullptr;
    HWND quitGameButton = nullptr;
    HWND hostInternetButton = nullptr;
    HWND joinInternetButton = nullptr;
    HWND resourceBar = nullptr;
    HWND statusLine = nullptr;
    HWND selectionLine = nullptr;
    HWND minimap = nullptr;
    HWND diplomacyButton = nullptr;
    HWND diplomacyPanel = nullptr;
    HWND technologyProgress = nullptr;
    std::array<HWND, kMaximumHUDActions> hudButtons{};
    HWND matchTitle = nullptr;
    HWND matchMessage = nullptr;
    HWND matchMenuButton = nullptr;
    HWND matchQuitButton = nullptr;
    int32_t menuFaction = 0;
    int32_t menuDifficulty = 1;
    int32_t menuPort = 7777;
    std::string menuHost = "127.0.0.1";
    std::string menuRoom;
    std::array<int32_t, 4> hudResources{};
    int32_t hudPopulation = 0;
    int32_t hudPopulationCap = 0;
    int32_t hudElapsedSeconds = 0;
    int32_t hudSelectedCount = 0;
    std::wstring hudStatus;
    std::wstring hudNetwork;
    std::wstring hudSelection;
    std::wstring hudMessage;
    int32_t technologyProgressPercent = -1;
    std::wstring technologyName;
    std::vector<HUDActionsCopy> hudActions;
    bool diplomacyVisible = false;
    bool marketAvailable = false;
    int32_t diplomacySelectedFaction = 1;
    int32_t diplomacyOfferKind = 0;
    int32_t diplomacyRequestKind = 1;
    int32_t diplomacyOfferAmount = 50;
    int32_t diplomacyRequestAmount = 40;
    int32_t diplomacyReceiveRatePercent = 80;
    int32_t diplomacyRequestedRelation = -1;
    int32_t diplomacyProposalFlags = 0;
    std::array<int32_t, 4> diplomacyRelations{0, 2, 2, 2};
    std::array<int32_t, 16> diplomacyPartnerResources{};
    std::array<int32_t, 4> diplomacyMapKnowledge{};
    std::array<int32_t, 8> diplomacyIncomingTributes{};
    std::array<int32_t, 8> diplomacyOutgoingTributes{};
    std::wstring diplomacyMessage = L"Scegli un interlocutore e prepara i termini dell'accordo.";
    HBITMAP diplomacyEnvoys = nullptr;
    HBITMAP diplomacyResourceIcons = nullptr;
    MRTSWindowsAssets assets;
    std::vector<MRTSUnitVisual> units;
    std::vector<MRTSBuildingVisual> buildings;
    std::vector<MRTSResourceVisual> resources;
    std::vector<int8_t> terrainHeights;
    std::vector<uint8_t> terrainWater;
    std::vector<uint8_t> visibility;
    std::vector<uint32_t> minimapBasePixels;
    std::vector<uint32_t> minimapPixels;
    bool minimapDirty = true;
    bool minimapBackgroundDirty = true;
};

namespace {

float clampFloat(float value, float lower, float upper) {
    return std::max(lower, std::min(upper, value));
}

void invalidateMinimap(MRTSFrontend *frontend, bool background = false);

std::wstring wideText(const char *text, const wchar_t *fallback, size_t maximumBytes) {
    if (text == nullptr) {
        return fallback;
    }
    size_t byteCount = 0;
    while (byteCount < maximumBytes && text[byteCount] != '\0') {
        ++byteCount;
    }
    if (byteCount == 0) {
        return fallback;
    }
    while (byteCount > 0) {
        int sourceLength = static_cast<int>(byteCount);
        int length = MultiByteToWideChar(
            CP_UTF8,
            MB_ERR_INVALID_CHARS,
            text,
            sourceLength,
            nullptr,
            0
        );
        if (length > 0) {
            std::wstring result(static_cast<size_t>(length), L'\0');
            if (MultiByteToWideChar(
                    CP_UTF8,
                    MB_ERR_INVALID_CHARS,
                    text,
                    sourceLength,
                    &result[0],
                    length
                ) == length) {
                return result;
            }
        }
        --byteCount;
    }
    return fallback;
}

std::wstring wideString(const char *text) {
    return wideText(text, L"MiniRTS Windows", 512);
}

std::string utf8Text(const std::wstring &text, size_t maximumBytes) {
    int sourceLength = static_cast<int>(std::min<size_t>(text.size(), INT_MAX));
    while (sourceLength > 0) {
        int length = WideCharToMultiByte(
            CP_UTF8,
            WC_ERR_INVALID_CHARS,
            text.data(),
            sourceLength,
            nullptr,
            0,
            nullptr,
            nullptr
        );
        if (length > 0 && static_cast<size_t>(length) <= maximumBytes) {
            std::string result(static_cast<size_t>(length), '\0');
            if (WideCharToMultiByte(
                    CP_UTF8,
                    WC_ERR_INVALID_CHARS,
                    text.data(),
                    sourceLength,
                    &result[0],
                    length,
                    nullptr,
                    nullptr
                ) == length) {
                return result;
            }
        }
        --sourceLength;
    }
    return {};
}

MRTSFrontendEvent frontendEvent(int32_t kind, int32_t actionID = 0, int32_t argument = 0) {
    MRTSFrontendEvent event{};
    event.kind = kind;
    event.actionID = actionID;
    event.argument = argument;
    return event;
}

void readModifiers(MRTSFrontendEvent &event) {
    event.shiftDown = (GetKeyState(VK_SHIFT) & 0x8000) != 0 ? 1 : 0;
    event.controlDown = (GetKeyState(VK_CONTROL) & 0x8000) != 0 ? 1 : 0;
    event.altDown = (GetKeyState(VK_MENU) & 0x8000) != 0 ? 1 : 0;
}

void pushEvent(MRTSFrontend *frontend, const MRTSFrontendEvent &event) {
    if (frontend->events.size() >= kMaximumFrontendEvents) {
        bool terminal = event.kind == MRTS_EVENT_ESCAPE || event.kind == MRTS_EVENT_QUIT;
        if (!terminal) {
            return;
        }
        auto discardable = std::find_if(
            frontend->events.begin(),
            frontend->events.end(),
            [](const MRTSFrontendEvent &queued) {
                return queued.kind != MRTS_EVENT_ESCAPE && queued.kind != MRTS_EVENT_QUIT;
            }
        );
        if (discardable != frontend->events.end()) {
            frontend->events.erase(discardable);
        } else if (std::any_of(
                       frontend->events.begin(),
                       frontend->events.end(),
                       [&event](const MRTSFrontendEvent &queued) {
                           return queued.kind == event.kind;
                       }
                   )) {
            return;
        } else {
            frontend->events.pop_front();
        }
    }
    frontend->events.push_back(event);
}

void pushAction(MRTSFrontend *frontend, int32_t kind, int32_t actionID, int32_t argument = 0) {
    MRTSFrontendEvent event = frontendEvent(kind, actionID, argument);
    readModifiers(event);
    pushEvent(frontend, event);
}

void pushDiplomacyRelation(MRTSFrontend *frontend, int32_t relation) {
    MRTSFrontendEvent event = frontendEvent(
        MRTS_EVENT_HUD_ACTION,
        MRTS_ACTION_DIPLOMACY_RELATION
    );
    event.faction = frontend->diplomacySelectedFaction;
    event.relation = relation;
    readModifiers(event);
    pushEvent(frontend, event);
}

void pushDiplomacyTrade(MRTSFrontend *frontend) {
    MRTSFrontendEvent event = frontendEvent(
        MRTS_EVENT_HUD_ACTION,
        MRTS_ACTION_DIPLOMACY_TRADE
    );
    event.faction = frontend->diplomacySelectedFaction;
    event.offerKind = frontend->diplomacyOfferKind;
    event.offerAmount = frontend->diplomacyOfferAmount;
    event.requestKind = frontend->diplomacyRequestKind;
    event.requestAmount = frontend->diplomacyRequestAmount;
    readModifiers(event);
    pushEvent(frontend, event);
}

void pushDiplomacyProposal(MRTSFrontend *frontend) {
    MRTSFrontendEvent event = frontendEvent(
        MRTS_EVENT_HUD_ACTION,
        MRTS_ACTION_DIPLOMACY_PROPOSAL
    );
    event.faction = frontend->diplomacySelectedFaction;
    event.relation = frontend->diplomacyRequestedRelation;
    event.offerKind = frontend->diplomacyOfferKind;
    event.offerAmount = frontend->diplomacyOfferAmount;
    event.requestKind = frontend->diplomacyRequestKind;
    event.requestAmount = frontend->diplomacyRequestAmount;
    event.diplomacyFlags = frontend->diplomacyProposalFlags;
    readModifiers(event);
    pushEvent(frontend, event);
    frontend->diplomacyRequestedRelation = -1;
    frontend->diplomacyProposalFlags = 0;
}

HWND createChild(
    MRTSFrontend *frontend,
    DWORD extendedStyle,
    const wchar_t *className,
    const wchar_t *text,
    DWORD style,
    int32_t identifier
) {
    HWND control = CreateWindowExW(
        extendedStyle,
        className,
        text,
        WS_CHILD | style,
        0,
        0,
        1,
        1,
        frontend->window,
        reinterpret_cast<HMENU>(static_cast<INT_PTR>(identifier)),
        GetModuleHandleW(nullptr),
        nullptr
    );
    if (control != nullptr && frontend->uiFont != nullptr) {
        SendMessageW(control, WM_SETFONT, reinterpret_cast<WPARAM>(frontend->uiFont), TRUE);
    }
    return control;
}

void addComboItem(HWND combo, const wchar_t *text) {
    if (combo != nullptr) {
        SendMessageW(combo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(text));
    }
}

void setControlText(HWND control, const std::wstring &text) {
    if (control != nullptr) {
        SetWindowTextW(control, text.c_str());
    }
}

void showControl(HWND control, bool visible) {
    if (control != nullptr) {
        ShowWindow(control, visible ? SW_SHOW : SW_HIDE);
    }
}

void moveControl(HWND control, int32_t x, int32_t y, int32_t width, int32_t height) {
    if (control != nullptr) {
        MoveWindow(control, x, y, std::max<int32_t>(1, width), std::max<int32_t>(1, height), TRUE);
    }
}

void moveControl(HWND control, MRTSUIRect rect) {
    moveControl(
        control,
        static_cast<int32_t>(rect.x),
        static_cast<int32_t>(rect.y),
        static_cast<int32_t>(rect.width),
        static_cast<int32_t>(rect.height)
    );
}

std::wstring joinedText(const std::wstring &first, const std::wstring &second) {
    if (first.empty()) {
        return second;
    }
    if (second.empty()) {
        return first;
    }
    return first + L"  ·  " + second;
}

void refreshHUDText(MRTSFrontend *frontend) {
    int32_t minutes = std::max<int32_t>(0, frontend->hudElapsedSeconds) / 60;
    int32_t seconds = std::max<int32_t>(0, frontend->hudElapsedSeconds) % 60;
    std::wstring time = std::to_wstring(minutes) + (seconds < 10 ? L":0" : L":") +
        std::to_wstring(seconds);
    std::wstring resources =
        L"Grano " + std::to_wstring(frontend->hudResources[0]) +
        L"    Legname " + std::to_wstring(frontend->hudResources[1]) +
        L"    Pietra " + std::to_wstring(frontend->hudResources[2]) +
        L"    Argento " + std::to_wstring(frontend->hudResources[3]) +
        L"    Popolazione " + std::to_wstring(frontend->hudPopulation) + L"/" +
        std::to_wstring(frontend->hudPopulationCap) + L"    Tempo " + time;
    setControlText(frontend->resourceBar, resources);
    setControlText(frontend->statusLine, joinedText(frontend->hudStatus, frontend->hudNetwork));
    std::wstring selected = L"Selezionati " + std::to_wstring(frontend->hudSelectedCount);
    selected = joinedText(selected, frontend->hudSelection);
    selected = joinedText(selected, frontend->hudMessage);
    setControlText(frontend->selectionLine, selected);
    setControlText(
        frontend->matchMessage,
        frontend->hudMessage.empty() ? joinedText(frontend->hudSelection, frontend->hudStatus) :
            frontend->hudMessage
    );
}

void refreshHUDButtons(MRTSFrontend *frontend) {
    for (int32_t index = 0; index < kMaximumHUDActions; ++index) {
        HWND button = frontend->hudButtons[static_cast<size_t>(index)];
        bool available = static_cast<size_t>(index) < frontend->hudActions.size();
        if (available) {
            const HUDActionsCopy &action = frontend->hudActions[static_cast<size_t>(index)];
            setControlText(button, action.label);
            EnableWindow(button, action.enabled ? TRUE : FALSE);
        } else if (button != nullptr) {
            SetWindowTextW(button, L"");
            EnableWindow(button, FALSE);
        }
        showControl(button, frontend->screen == MRTS_SCREEN_GAME && available);
    }
}

void refreshControlVisibility(MRTSFrontend *frontend) {
    bool menu = frontend->screen == MRTS_SCREEN_MENU;
    bool game = frontend->screen == MRTS_SCREEN_GAME;
    bool matchEnd = frontend->screen == MRTS_SCREEN_MATCH_END;
    const HWND menuControls[] = {
        frontend->menuTitle,
        frontend->factionLabel,
        frontend->factionCombo,
        frontend->difficultyLabel,
        frontend->difficultyCombo,
        frontend->hostLabel,
        frontend->hostEdit,
        frontend->portLabel,
        frontend->portEdit,
        frontend->roomLabel,
        frontend->roomEdit,
        frontend->newGameButton,
        frontend->hostGameButton,
        frontend->joinGameButton,
        frontend->hostInternetButton,
        frontend->joinInternetButton,
        frontend->quitGameButton
    };
    for (HWND control : menuControls) {
        showControl(control, menu);
    }
    showControl(frontend->resourceBar, game);
    showControl(frontend->statusLine, game);
    showControl(frontend->selectionLine, game);
    showControl(frontend->minimap, game);
    showControl(frontend->diplomacyButton, game);
    showControl(frontend->diplomacyPanel, game && frontend->diplomacyVisible);
    showControl(frontend->technologyProgress, game && frontend->technologyProgressPercent >= 0);
    showControl(frontend->matchTitle, matchEnd);
    showControl(frontend->matchMessage, matchEnd);
    showControl(frontend->matchMenuButton, matchEnd);
    showControl(frontend->matchQuitButton, matchEnd);
    refreshHUDButtons(frontend);
}

void layoutMenu(MRTSFrontend *frontend, int32_t width, int32_t height) {
    int32_t menuWidth = std::min<int32_t>(480, width - 48);
    int32_t menuX = (width - menuWidth) / 2;
    int32_t menuY = std::max<int32_t>(18, (height - 570) / 2);
    int32_t labelWidth = 128;
    int32_t fieldX = menuX + labelWidth + 12;
    int32_t fieldWidth = menuWidth - labelWidth - 12;
    moveControl(frontend->menuTitle, menuX, menuY, menuWidth, 52);
    moveControl(frontend->factionLabel, menuX, menuY + 72, labelWidth, 30);
    moveControl(frontend->factionCombo, fieldX, menuY + 70, fieldWidth, 180);
    moveControl(frontend->difficultyLabel, menuX, menuY + 116, labelWidth, 30);
    moveControl(frontend->difficultyCombo, fieldX, menuY + 114, fieldWidth, 180);
    moveControl(frontend->hostLabel, menuX, menuY + 160, labelWidth, 30);
    moveControl(frontend->hostEdit, fieldX, menuY + 158, fieldWidth, 30);
    moveControl(frontend->portLabel, menuX, menuY + 204, labelWidth, 30);
    moveControl(frontend->portEdit, fieldX, menuY + 202, fieldWidth, 30);
    moveControl(frontend->roomLabel, menuX, menuY + 248, labelWidth, 30);
    moveControl(frontend->roomEdit, fieldX, menuY + 246, fieldWidth, 30);
    int32_t gap = 10;
    int32_t halfButton = (menuWidth - gap) / 2;
    moveControl(frontend->newGameButton, menuX, menuY + 300, menuWidth, 40);
    moveControl(frontend->hostGameButton, menuX, menuY + 352, halfButton, 40);
    moveControl(frontend->joinGameButton, menuX + halfButton + gap, menuY + 352, halfButton, 40);
    moveControl(frontend->hostInternetButton, menuX, menuY + 404, halfButton, 40);
    moveControl(frontend->joinInternetButton, menuX + halfButton + gap, menuY + 404, halfButton, 40);
    moveControl(frontend->quitGameButton, menuX, menuY + 468, menuWidth, 36);
}

void layoutHUD(MRTSFrontend *frontend, int32_t width, int32_t height) {
    moveControl(frontend->resourceBar, mrts_ui_game_resource_bar(width, height));
    moveControl(frontend->statusLine, mrts_ui_game_status_line(width, height));
    moveControl(frontend->diplomacyButton, mrts_ui_game_diplomacy_button(width, height));
    moveControl(frontend->technologyProgress, mrts_ui_game_technology_progress(width, height));
    moveControl(frontend->selectionLine, mrts_ui_game_selection_line(width, height));
    moveControl(frontend->minimap, mrts_ui_game_minimap(width, height));
    for (int32_t index = 0; index < kMaximumHUDActions; ++index) {
        moveControl(
            frontend->hudButtons[static_cast<size_t>(index)],
            mrts_ui_game_action_button(width, height, index)
        );
    }
    moveControl(frontend->diplomacyPanel, mrts_ui_game_diplomacy_panel(width, height));
}

void layoutMatchEnd(MRTSFrontend *frontend, int32_t width, int32_t height) {
    int32_t matchWidth = std::min<int32_t>(520, width - 48);
    int32_t matchX = (width - matchWidth) / 2;
    int32_t matchY = std::max<int32_t>(60, (height - 250) / 2);
    moveControl(frontend->matchTitle, matchX, matchY, matchWidth, 54);
    moveControl(frontend->matchMessage, matchX, matchY + 64, matchWidth, 60);
    moveControl(frontend->matchMenuButton, matchX, matchY + 146, (matchWidth - 10) / 2, 40);
    moveControl(
        frontend->matchQuitButton,
        matchX + (matchWidth - 10) / 2 + 10,
        matchY + 146,
        (matchWidth - 10) / 2,
        40
    );
}

void layoutControls(MRTSFrontend *frontend) {
    int32_t width = std::max<int32_t>(640, frontend->width);
    int32_t height = std::max<int32_t>(480, frontend->height);
    layoutMenu(frontend, width, height);
    layoutHUD(frontend, width, height);
    layoutMatchEnd(frontend, width, height);
}

void createUIFont(MRTSFrontend *frontend) {
    frontend->uiFont = CreateFontW(
        -19,
        0,
        0,
        0,
        FW_NORMAL,
        FALSE,
        FALSE,
        FALSE,
        DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS,
        CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_DONTCARE,
        L"Segoe UI"
    );
    frontend->ownsUIFont = frontend->uiFont != nullptr;
    if (frontend->uiFont == nullptr) {
        frontend->uiFont = static_cast<HFONT>(GetStockObject(DEFAULT_GUI_FONT));
    }
}

void createMenuControls(MRTSFrontend *frontend) {
    frontend->menuTitle = createChild(frontend, 0, L"STATIC", L"DIADOCHI RTS", SS_CENTER | SS_CENTERIMAGE, 0);
    frontend->factionLabel = createChild(frontend, 0, L"STATIC", L"Fazione", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->factionCombo = createChild(
        frontend,
        0,
        L"COMBOBOX",
        L"",
        WS_TABSTOP | CBS_DROPDOWNLIST | WS_VSCROLL,
        kFactionCombo
    );
    addComboItem(frontend->factionCombo, L"Seleucidi");
    addComboItem(frontend->factionCombo, L"Tolemaici");
    addComboItem(frontend->factionCombo, L"Macedoni");
    addComboItem(frontend->factionCombo, L"Pergamo");
    SendMessageW(frontend->factionCombo, CB_SETCURSEL, frontend->menuFaction, 0);
    frontend->difficultyLabel = createChild(frontend, 0, L"STATIC", L"Difficoltà IA", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->difficultyCombo = createChild(
        frontend,
        0,
        L"COMBOBOX",
        L"",
        WS_TABSTOP | CBS_DROPDOWNLIST | WS_VSCROLL,
        kDifficultyCombo
    );
    addComboItem(frontend->difficultyCombo, L"Facile");
    addComboItem(frontend->difficultyCombo, L"Media");
    addComboItem(frontend->difficultyCombo, L"Difficile");
    addComboItem(frontend->difficultyCombo, L"Molto difficile");
    SendMessageW(frontend->difficultyCombo, CB_SETCURSEL, frontend->menuDifficulty, 0);
    frontend->hostLabel = createChild(frontend, 0, L"STATIC", L"Host / relay", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->hostEdit = createChild(
        frontend,
        WS_EX_CLIENTEDGE,
        L"EDIT",
        L"127.0.0.1",
        WS_TABSTOP | ES_AUTOHSCROLL,
        kHostEdit
    );
    SendMessageW(frontend->hostEdit, EM_SETLIMITTEXT, 255, 0);
    frontend->portLabel = createChild(frontend, 0, L"STATIC", L"Porta UDP", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->portEdit = createChild(
        frontend,
        WS_EX_CLIENTEDGE,
        L"EDIT",
        L"7777",
        WS_TABSTOP | ES_AUTOHSCROLL | ES_NUMBER,
        kPortEdit
    );
    SendMessageW(frontend->portEdit, EM_SETLIMITTEXT, 5, 0);
    frontend->roomLabel = createChild(frontend, 0, L"STATIC", L"Codice stanza", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->roomEdit = createChild(
        frontend,
        WS_EX_CLIENTEDGE,
        L"EDIT",
        L"",
        WS_TABSTOP | ES_AUTOHSCROLL | ES_UPPERCASE,
        kRoomEdit
    );
    SendMessageW(frontend->roomEdit, EM_SETLIMITTEXT, 12, 0);
    frontend->newGameButton = createChild(frontend, 0, L"BUTTON", L"NUOVA PARTITA", WS_TABSTOP | BS_OWNERDRAW, kNewGameButton);
    frontend->hostGameButton = createChild(frontend, 0, L"BUTTON", L"Ospita LAN", WS_TABSTOP | BS_OWNERDRAW, kHostGameButton);
    frontend->joinGameButton = createChild(frontend, 0, L"BUTTON", L"Entra LAN", WS_TABSTOP | BS_OWNERDRAW, kJoinGameButton);
    frontend->hostInternetButton = createChild(frontend, 0, L"BUTTON", L"Ospita Internet", WS_TABSTOP | BS_OWNERDRAW, kHostInternetButton);
    frontend->joinInternetButton = createChild(frontend, 0, L"BUTTON", L"Entra Internet", WS_TABSTOP | BS_OWNERDRAW, kJoinInternetButton);
    frontend->quitGameButton = createChild(frontend, 0, L"BUTTON", L"Esci", WS_TABSTOP | BS_OWNERDRAW, kQuitGameButton);
}

void createHUDControls(MRTSFrontend *frontend) {
    frontend->resourceBar = createChild(frontend, WS_EX_CLIENTEDGE, L"STATIC", L"", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->statusLine = createChild(frontend, WS_EX_CLIENTEDGE, L"STATIC", L"", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->selectionLine = createChild(frontend, WS_EX_CLIENTEDGE, L"STATIC", L"", SS_LEFT | SS_CENTERIMAGE, 0);
    frontend->minimap = createChild(
        frontend,
        WS_EX_CLIENTEDGE,
        L"BUTTON",
        L"",
        WS_TABSTOP | BS_OWNERDRAW | BS_NOTIFY,
        kMinimapButton
    );
    frontend->diplomacyButton = createChild(
        frontend,
        0,
        L"BUTTON",
        L"Diplomazia [T]",
        WS_TABSTOP | BS_OWNERDRAW,
        kDiplomacyButton
    );
    frontend->diplomacyPanel = createChild(
        frontend,
        WS_EX_CLIENTEDGE,
        L"BUTTON",
        L"",
        WS_TABSTOP | BS_OWNERDRAW | BS_NOTIFY,
        kDiplomacyPanel
    );
    frontend->technologyProgress = createChild(
        frontend,
        0,
        L"BUTTON",
        L"",
        BS_OWNERDRAW,
        kTechnologyProgress
    );
    for (int32_t index = 0; index < kMaximumHUDActions; ++index) {
        frontend->hudButtons[static_cast<size_t>(index)] = createChild(
            frontend,
            0,
            L"BUTTON",
            L"",
            WS_TABSTOP | BS_OWNERDRAW,
            kHUDButtonBase + index
        );
    }
}

void createMatchEndControls(MRTSFrontend *frontend) {
    frontend->matchTitle = createChild(frontend, 0, L"STATIC", L"PARTITA CONCLUSA", SS_CENTER | SS_CENTERIMAGE, 0);
    frontend->matchMessage = createChild(frontend, WS_EX_CLIENTEDGE, L"STATIC", L"", SS_CENTER | SS_CENTERIMAGE, 0);
    frontend->matchMenuButton = createChild(frontend, 0, L"BUTTON", L"Menu principale", WS_TABSTOP | BS_OWNERDRAW, kMatchMenuButton);
    frontend->matchQuitButton = createChild(frontend, 0, L"BUTTON", L"Esci", WS_TABSTOP | BS_OWNERDRAW, kMatchQuitButton);
}

void createControls(MRTSFrontend *frontend) {
    createUIFont(frontend);
    createMenuControls(frontend);
    createHUDControls(frontend);
    createMatchEndControls(frontend);
    refreshHUDText(frontend);
    layoutControls(frontend);
    refreshControlVisibility(frontend);
}

void releaseControls(MRTSFrontend *frontend) {
    if (frontend->ownsUIFont && frontend->uiFont != nullptr) {
        DeleteObject(frontend->uiFont);
    }
    frontend->uiFont = nullptr;
    frontend->ownsUIFont = false;
}

std::wstring trimmedMenuText(HWND edit, const wchar_t *fallback, int32_t maximumLength) {
    if (edit == nullptr || IsWindow(edit) == FALSE) {
        return fallback;
    }
    int32_t length = std::max<int32_t>(0, std::min<int32_t>(maximumLength, GetWindowTextLengthW(edit)));
    std::vector<wchar_t> buffer(static_cast<size_t>(length) + 1, L'\0');
    GetWindowTextW(edit, buffer.data(), length + 1);
    std::wstring host(buffer.data());
    size_t first = 0;
    while (first < host.size() && std::iswspace(host[first]) != 0) {
        ++first;
    }
    size_t last = host.size();
    while (last > first && std::iswspace(host[last - 1]) != 0) {
        --last;
    }
    host = host.substr(first, last - first);
    bool valid = !host.empty();
    for (wchar_t character : host) {
        if (character < 33 || character == 127) {
            valid = false;
            break;
        }
    }
    return valid ? host : fallback;
}

std::wstring trimmedHost(HWND edit) {
    return trimmedMenuText(edit, L"127.0.0.1", 255);
}

int32_t readPort(HWND edit, int32_t fallback) {
    wchar_t text[8]{};
    constexpr int32_t textCapacity = static_cast<int32_t>(sizeof(text) / sizeof(text[0]));
    if (edit == nullptr || IsWindow(edit) == FALSE ||
        GetWindowTextW(edit, text, textCapacity) <= 0) {
        return fallback;
    }
    wchar_t *end = nullptr;
    long value = std::wcstol(text, &end, 10);
    if (end == text || end == nullptr || *end != L'\0' || value < 1 || value > 65535) {
        return fallback;
    }
    return static_cast<int32_t>(value);
}

void captureMenuSettings(MRTSFrontend *frontend) {
    if (frontend->window == nullptr || IsWindow(frontend->window) == FALSE) {
        return;
    }
    bool hasFaction = frontend->factionCombo != nullptr && IsWindow(frontend->factionCombo) != FALSE;
    bool hasDifficulty = frontend->difficultyCombo != nullptr &&
        IsWindow(frontend->difficultyCombo) != FALSE;
    LRESULT faction = hasFaction ? SendMessageW(frontend->factionCombo, CB_GETCURSEL, 0, 0) : CB_ERR;
    LRESULT difficulty = hasDifficulty ?
        SendMessageW(frontend->difficultyCombo, CB_GETCURSEL, 0, 0) : CB_ERR;
    if (faction >= 0 && faction < 4) {
        frontend->menuFaction = static_cast<int32_t>(faction);
    }
    if (difficulty >= 0 && difficulty < 4) {
        frontend->menuDifficulty = static_cast<int32_t>(difficulty);
    }
    frontend->menuPort = readPort(frontend->portEdit, frontend->menuPort);
    frontend->menuHost = utf8Text(trimmedHost(frontend->hostEdit), 255);
    if (frontend->menuHost.empty()) {
        frontend->menuHost = "127.0.0.1";
    }
    frontend->menuRoom = utf8Text(trimmedMenuText(frontend->roomEdit, L"", 12), 12);
    std::wstring normalizedHost = wideText(frontend->menuHost.c_str(), L"127.0.0.1", 255);
    std::wstring normalizedPort = std::to_wstring(frontend->menuPort);
    if (frontend->hostEdit != nullptr) {
        SetWindowTextW(frontend->hostEdit, normalizedHost.c_str());
    }
    if (frontend->portEdit != nullptr) {
        SetWindowTextW(frontend->portEdit, normalizedPort.c_str());
    }
    if (frontend->roomEdit != nullptr) {
        SetWindowTextW(frontend->roomEdit, wideText(frontend->menuRoom.c_str(), L"", 12).c_str());
    }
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
    layoutControls(frontend);
    invalidateMinimap(frontend);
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

bool worldToScreen(
    MRTSFrontend *frontend,
    float worldX,
    float worldY,
    float worldZ,
    float &screenX,
    float &screenY
) {
    using namespace DirectX;
    XMVECTOR clip = XMVector4Transform(
        XMVectorSet(worldX, worldY, worldZ, 1),
        cameraViewProjection(frontend)
    );
    float clipW = XMVectorGetW(clip);
    if (std::abs(clipW) < 0.0001f) {
        return false;
    }
    float normalizedX = XMVectorGetX(clip) / clipW;
    float normalizedY = XMVectorGetY(clip) / clipW;
    float normalizedZ = XMVectorGetZ(clip) / clipW;
    if (!std::isfinite(normalizedX) || !std::isfinite(normalizedY) || !std::isfinite(normalizedZ) ||
        normalizedZ < 0 || normalizedZ > 1) {
        return false;
    }
    screenX = (normalizedX + 1.0f) * 0.5f;
    screenY = (1.0f - normalizedY) * 0.5f;
    return true;
}

void normalizedScreenPoint(MRTSFrontend *frontend, POINT point, float &x, float &y) {
    float width = static_cast<float>(std::max<int32_t>(1, frontend->width));
    float height = static_cast<float>(std::max<int32_t>(1, frontend->height));
    x = clampFloat(static_cast<float>(point.x) / width, 0, 1);
    y = clampFloat(static_cast<float>(point.y) / height, 0, 1);
}

void beginSelection(MRTSFrontend *frontend, LPARAM coordinates) {
    if (frontend->screen != MRTS_SCREEN_GAME) {
        return;
    }
    SetFocus(frontend->window);
    frontend->selectionStart = {GET_X_LPARAM(coordinates), GET_Y_LPARAM(coordinates)};
    frontend->selectionCurrent = frontend->selectionStart;
    frontend->selecting = true;
    SetCapture(frontend->window);
}

void updateSelection(MRTSFrontend *frontend, LPARAM coordinates) {
    if (frontend->selecting) {
        frontend->selectionCurrent = {GET_X_LPARAM(coordinates), GET_Y_LPARAM(coordinates)};
    }
}

void endSelection(MRTSFrontend *frontend, LPARAM coordinates) {
    if (!frontend->selecting) {
        return;
    }
    frontend->selectionCurrent = {GET_X_LPARAM(coordinates), GET_Y_LPARAM(coordinates)};
    frontend->selecting = false;
    if (GetCapture() == frontend->window) {
        ReleaseCapture();
    }
    int64_t deltaX = static_cast<int64_t>(frontend->selectionCurrent.x) - frontend->selectionStart.x;
    int64_t deltaY = static_cast<int64_t>(frontend->selectionCurrent.y) - frontend->selectionStart.y;
    bool rectangle = deltaX * deltaX + deltaY * deltaY >= 36;
    MRTSFrontendEvent event = frontendEvent(
        rectangle ? MRTS_EVENT_SELECT_RECT : MRTS_EVENT_SELECT_POINT
    );
    normalizedScreenPoint(frontend, frontend->selectionStart, event.screenX0, event.screenY0);
    normalizedScreenPoint(frontend, frontend->selectionCurrent, event.screenX1, event.screenY1);
    readModifiers(event);
    float pixelX = clampFloat(
        static_cast<float>(frontend->selectionCurrent.x),
        0,
        static_cast<float>(frontend->width)
    );
    float pixelY = clampFloat(
        static_cast<float>(frontend->selectionCurrent.y),
        0,
        static_cast<float>(frontend->height)
    );
    screenToWorld(frontend, pixelX, pixelY, event.worldX, event.worldZ);
    frontend->clickWorldX = event.worldX;
    frontend->clickWorldZ = event.worldZ;
    frontend->leftPressed = true;
    frontend->shiftDown = event.shiftDown != 0;
    pushEvent(frontend, event);
}

void recordWorldCommand(MRTSFrontend *frontend, LPARAM coordinates) {
    if (frontend->screen != MRTS_SCREEN_GAME) {
        return;
    }
    POINT point{GET_X_LPARAM(coordinates), GET_Y_LPARAM(coordinates)};
    float pixelX = clampFloat(static_cast<float>(point.x), 0, static_cast<float>(frontend->width));
    float pixelY = clampFloat(static_cast<float>(point.y), 0, static_cast<float>(frontend->height));
    MRTSFrontendEvent event = frontendEvent(MRTS_EVENT_WORLD_COMMAND);
    normalizedScreenPoint(frontend, point, event.screenX0, event.screenY0);
    event.screenX1 = event.screenX0;
    event.screenY1 = event.screenY0;
    readModifiers(event);
    if (!screenToWorld(frontend, pixelX, pixelY, event.worldX, event.worldZ)) {
        return;
    }
    frontend->clickWorldX = event.worldX;
    frontend->clickWorldZ = event.worldZ;
    frontend->rightPressed = true;
    frontend->shiftDown = event.shiftDown != 0;
    pushEvent(frontend, event);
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

void resetCamera(MRTSFrontend *frontend) {
    clearCameraKeys(frontend);
    frontend->cameraTargetX = -82.0f;
    frontend->cameraTargetZ = -82.0f;
    frontend->cameraYaw = 0.72f;
    frontend->cameraSpan = 118.0f;
    frontend->lastCameraTick = GetTickCount64();
    invalidateMinimap(frontend);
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
    float previousTargetX = frontend->cameraTargetX;
    float previousTargetZ = frontend->cameraTargetZ;
    float previousYaw = frontend->cameraYaw;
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
    if (frontend->cameraTargetX != previousTargetX || frontend->cameraTargetZ != previousTargetZ ||
        frontend->cameraYaw != previousYaw) {
        invalidateMinimap(frontend);
    }
}

uint32_t minimapColor(uint8_t red, uint8_t green, uint8_t blue) {
    return static_cast<uint32_t>(red) << 16 |
        static_cast<uint32_t>(green) << 8 |
        static_cast<uint32_t>(blue);
}

uint32_t shadeMinimapColor(uint32_t color, float shade) {
    uint8_t red = static_cast<uint8_t>(static_cast<float>((color >> 16) & 0xff) * shade);
    uint8_t green = static_cast<uint8_t>(static_cast<float>((color >> 8) & 0xff) * shade);
    uint8_t blue = static_cast<uint8_t>(static_cast<float>(color & 0xff) * shade);
    return minimapColor(red, green, blue);
}

void paintMinimapMarker(
    MRTSFrontend *frontend,
    float worldX,
    float worldZ,
    int32_t radius,
    uint32_t color
) {
    int32_t centerX = static_cast<int32_t>(
        clampFloat((worldX + kTerrainHalf) / (kTerrainHalf * 2), 0, 0.9999f) * kMapGridSize
    );
    int32_t centerZ = static_cast<int32_t>(
        clampFloat((worldZ + kTerrainHalf) / (kTerrainHalf * 2), 0, 0.9999f) * kMapGridSize
    );
    for (int32_t z = centerZ - radius; z <= centerZ + radius; ++z) {
        for (int32_t x = centerX - radius; x <= centerX + radius; ++x) {
            if (x < 0 || x >= kMapGridSize || z < 0 || z >= kMapGridSize) {
                continue;
            }
            frontend->minimapPixels[static_cast<size_t>(z * kMapGridSize + x)] = color;
        }
    }
}

void rebuildMinimapPixels(MRTSFrontend *frontend) {
    if (frontend->minimapBackgroundDirty ||
        frontend->minimapBasePixels.size() != static_cast<size_t>(kMapCellCount)) {
        frontend->minimapBasePixels.assign(
            static_cast<size_t>(kMapCellCount),
            minimapColor(38, 65, 32)
        );
        bool hasTerrain = frontend->terrainHeights.size() == static_cast<size_t>(kMapCellCount) &&
            frontend->terrainWater.size() == static_cast<size_t>(kMapCellCount);
        bool hasVisibility = frontend->visibility.size() == static_cast<size_t>(kMapCellCount);
        for (int32_t z = 0; z < kMapGridSize; ++z) {
            for (int32_t x = 0; x < kMapGridSize; ++x) {
                size_t cell = static_cast<size_t>(z * kMapGridSize + x);
                uint32_t color;
                if (hasTerrain && frontend->terrainWater[cell] != 0) {
                    color = minimapColor(25, 83, 128);
                } else if (hasTerrain) {
                    int32_t height = frontend->terrainHeights[cell];
                    int32_t variation = std::abs(x * 17 + z * 29) % 9;
                    uint8_t red = static_cast<uint8_t>(std::max<int32_t>(30, std::min<int32_t>(104, 54 + height * 8 + variation)));
                    uint8_t green = static_cast<uint8_t>(std::max<int32_t>(45, std::min<int32_t>(132, 79 + height * 7 + variation)));
                    uint8_t blue = static_cast<uint8_t>(std::max<int32_t>(25, std::min<int32_t>(86, 39 + height * 5)));
                    color = minimapColor(red, green, blue);
                } else {
                    int32_t variation = std::abs(x * 13 + z * 7) % 10;
                    color = minimapColor(
                        static_cast<uint8_t>(43 + variation),
                        static_cast<uint8_t>(73 + variation),
                        static_cast<uint8_t>(36 + variation / 2)
                    );
                }
                if (hasVisibility) {
                    uint8_t state = frontend->visibility[cell];
                    color = state >= 2 ? color : shadeMinimapColor(color, state == 1 ? 0.42f : 0.08f);
                }
                frontend->minimapBasePixels[cell] = color;
            }
        }
        frontend->minimapBackgroundDirty = false;
    }
    frontend->minimapPixels = frontend->minimapBasePixels;
    for (const MRTSResourceVisual &resource : frontend->resources) {
        if (resource.amount > 0) {
            paintMinimapMarker(frontend, resource.x, resource.z, 1, minimapColor(222, 190, 70));
        }
    }
    for (const MRTSBuildingVisual &building : frontend->buildings) {
        if (building.health <= 0) {
            continue;
        }
        uint32_t color = building.enemy != 0 ? minimapColor(217, 61, 48) : minimapColor(93, 164, 244);
        paintMinimapMarker(frontend, building.x, building.z, 2, color);
    }
    for (const MRTSUnitVisual &unit : frontend->units) {
        if (unit.health <= 0) {
            continue;
        }
        uint32_t color = unit.selected != 0 ? minimapColor(255, 220, 74) :
            (unit.enemy != 0 ? minimapColor(236, 68, 56) : minimapColor(112, 187, 255));
        paintMinimapMarker(frontend, unit.x, unit.z, 1, color);
    }
    frontend->minimapDirty = false;
}

void invalidateMinimap(MRTSFrontend *frontend, bool background) {
    if (frontend == nullptr) {
        return;
    }
    frontend->minimapDirty = true;
    frontend->minimapBackgroundDirty = frontend->minimapBackgroundDirty || background;
    if (frontend->minimap != nullptr) {
        InvalidateRect(frontend->minimap, nullptr, FALSE);
    }
}

void drawMinimap(MRTSFrontend *frontend, const DRAWITEMSTRUCT *item) {
    if (frontend == nullptr || item == nullptr || item->hDC == nullptr) {
        return;
    }
    if (frontend->minimapDirty || frontend->minimapPixels.size() != kMapCellCount) {
        rebuildMinimapPixels(frontend);
    }
    RECT bounds = item->rcItem;
    FillRect(item->hDC, &bounds, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
    BITMAPINFO bitmap{};
    bitmap.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bitmap.bmiHeader.biWidth = kMapGridSize;
    bitmap.bmiHeader.biHeight = -kMapGridSize;
    bitmap.bmiHeader.biPlanes = 1;
    bitmap.bmiHeader.biBitCount = 32;
    bitmap.bmiHeader.biCompression = BI_RGB;
    int32_t drawWidth = std::max<LONG>(1, bounds.right - bounds.left - 4);
    int32_t drawHeight = std::max<LONG>(1, bounds.bottom - bounds.top - 4);
    StretchDIBits(
        item->hDC,
        bounds.left + 2,
        bounds.top + 2,
        drawWidth,
        drawHeight,
        0,
        0,
        kMapGridSize,
        kMapGridSize,
        frontend->minimapPixels.data(),
        &bitmap,
        DIB_RGB_COLORS,
        SRCCOPY
    );
    float aspect = static_cast<float>(std::max<int32_t>(1, frontend->width)) /
        static_cast<float>(std::max<int32_t>(1, frontend->height));
    float centerX = (frontend->cameraTargetX + kTerrainHalf) / (kTerrainHalf * 2);
    float centerZ = (frontend->cameraTargetZ + kTerrainHalf) / (kTerrainHalf * 2);
    float halfWidth = frontend->cameraSpan * aspect / (kTerrainHalf * 4);
    float halfHeight = frontend->cameraSpan / (kTerrainHalf * 4);
    RECT cameraRect{
        bounds.left + 2 + static_cast<LONG>(clampFloat(centerX - halfWidth, 0, 1) * drawWidth),
        bounds.top + 2 + static_cast<LONG>(clampFloat(centerZ - halfHeight, 0, 1) * drawHeight),
        bounds.left + 2 + static_cast<LONG>(clampFloat(centerX + halfWidth, 0, 1) * drawWidth),
        bounds.top + 2 + static_cast<LONG>(clampFloat(centerZ + halfHeight, 0, 1) * drawHeight)
    };
    HPEN pen = CreatePen(PS_SOLID, 1, RGB(255, 221, 83));
    HGDIOBJ previousPen = SelectObject(item->hDC, pen);
    HGDIOBJ previousBrush = SelectObject(item->hDC, GetStockObject(NULL_BRUSH));
    Rectangle(item->hDC, cameraRect.left, cameraRect.top, cameraRect.right, cameraRect.bottom);
    SelectObject(item->hDC, previousBrush);
    SelectObject(item->hDC, previousPen);
    DeleteObject(pen);
    FrameRect(item->hDC, &bounds, static_cast<HBRUSH>(GetStockObject(DKGRAY_BRUSH)));
}

RECT diplomacyRect(const RECT &bounds, int left, int top, int right, int bottom) {
    float width = static_cast<float>(std::max<LONG>(1, bounds.right - bounds.left));
    float height = static_cast<float>(std::max<LONG>(1, bounds.bottom - bounds.top));
    return RECT{
        bounds.left + static_cast<LONG>(left * width / 760.0f),
        bounds.top + static_cast<LONG>(top * height / 540.0f),
        bounds.left + static_cast<LONG>(right * width / 760.0f),
        bounds.top + static_cast<LONG>(bottom * height / 540.0f)
    };
}

RECT diplomacyRect(const RECT &bounds, MRTSUIRect rect) {
    return diplomacyRect(
        bounds,
        static_cast<int>(rect.x),
        static_cast<int>(rect.y),
        static_cast<int>(rect.x + rect.width),
        static_cast<int>(rect.y + rect.height)
    );
}

bool diplomacyContains(const RECT &bounds, const POINT &point) {
    return point.x >= bounds.left && point.x < bounds.right &&
        point.y >= bounds.top && point.y < bounds.bottom;
}

void fillDiplomacyRect(HDC dc, const RECT &bounds, COLORREF color) {
    HBRUSH brush = CreateSolidBrush(color);
    if (brush != nullptr) {
        FillRect(dc, &bounds, brush);
        DeleteObject(brush);
    }
}

void frameDiplomacyRect(HDC dc, const RECT &bounds, COLORREF color, int width = 1) {
    HPEN pen = CreatePen(PS_SOLID, width, color);
    if (pen == nullptr) {
        return;
    }
    HGDIOBJ previousPen = SelectObject(dc, pen);
    HGDIOBJ previousBrush = SelectObject(dc, GetStockObject(NULL_BRUSH));
    Rectangle(dc, bounds.left, bounds.top, bounds.right, bounds.bottom);
    SelectObject(dc, previousBrush);
    SelectObject(dc, previousPen);
    DeleteObject(pen);
}

void drawDiplomacyText(
    HDC dc,
    const std::wstring &text,
    RECT bounds,
    COLORREF color,
    UINT format = DT_LEFT | DT_VCENTER | DT_SINGLELINE
) {
    SetTextColor(dc, color);
    SetBkMode(dc, TRANSPARENT);
    DrawTextW(dc, text.c_str(), static_cast<int>(text.size()), &bounds, format | DT_END_ELLIPSIS);
}

bool isThemedButton(int32_t identifier) {
    bool menu = identifier >= kNewGameButton && identifier <= kJoinInternetButton;
    bool matchEnd = identifier == kMatchMenuButton || identifier == kMatchQuitButton;
    bool hud = identifier == kDiplomacyButton ||
        (identifier >= kHUDButtonBase && identifier < kHUDButtonBase + kMaximumHUDActions);
    return menu || matchEnd || hud;
}

void drawThemedButton(const DRAWITEMSTRUCT *item) {
    if (item == nullptr || item->hDC == nullptr || item->hwndItem == nullptr) {
        return;
    }
    RECT bounds = item->rcItem;
    bool enabled = (item->itemState & ODS_DISABLED) == 0;
    bool pressed = (item->itemState & ODS_SELECTED) != 0;
    bool primary = static_cast<int32_t>(item->CtlID) == kNewGameButton;
    COLORREF background = pressed || primary ? RGB(79, 46, 19) : RGB(25, 24, 23);
    COLORREF border = pressed || primary ? RGB(218, 166, 77) : RGB(135, 101, 58);
    COLORREF textColor = enabled ? RGB(240, 236, 226) : RGB(128, 128, 128);
    fillDiplomacyRect(item->hDC, bounds, background);
    frameDiplomacyRect(item->hDC, bounds, enabled ? border : RGB(78, 78, 78));
    RECT inner = bounds;
    InflateRect(&inner, -3, -3);
    frameDiplomacyRect(item->hDC, inner, RGB(56, 54, 50));

    int length = GetWindowTextLengthW(item->hwndItem);
    std::vector<wchar_t> buffer(static_cast<size_t>(std::max(0, length)) + 1, L'\0');
    GetWindowTextW(item->hwndItem, buffer.data(), length + 1);
    drawDiplomacyText(
        item->hDC,
        std::wstring(buffer.data()),
        bounds,
        textColor,
        DT_CENTER | DT_VCENTER | DT_SINGLELINE
    );
    if ((item->itemState & ODS_FOCUS) != 0) {
        RECT focus = bounds;
        InflateRect(&focus, -5, -5);
        DrawFocusRect(item->hDC, &focus);
    }
}

void drawDiplomacyBitmap(HDC dc, HBITMAP bitmap, int cell, int cellCount, const RECT &target) {
    if (bitmap == nullptr || cell < 0 || cell >= cellCount) {
        return;
    }
    BITMAP info{};
    if (GetObjectW(bitmap, sizeof(info), &info) == 0 || info.bmWidth <= 0 || info.bmHeight <= 0) {
        return;
    }
    HDC source = CreateCompatibleDC(dc);
    if (source == nullptr) {
        return;
    }
    HGDIOBJ previous = SelectObject(source, bitmap);
    int sourceWidth = info.bmWidth / cellCount;
    SetStretchBltMode(dc, HALFTONE);
    StretchBlt(
        dc,
        target.left,
        target.top,
        std::max<LONG>(1, target.right - target.left),
        std::max<LONG>(1, target.bottom - target.top),
        source,
        sourceWidth * cell,
        0,
        sourceWidth,
        info.bmHeight,
        SRCCOPY
    );
    SelectObject(source, previous);
    DeleteDC(source);
}

const wchar_t *diplomacyFactionName(int32_t faction) {
    constexpr const wchar_t *names[] = {L"Seleucidi", L"Tolemaici", L"Macedoni", L"Pergamo"};
    return names[std::max<int32_t>(0, std::min<int32_t>(3, faction))];
}

const wchar_t *diplomacyResourceName(int32_t kind) {
    constexpr const wchar_t *names[] = {L"Grano", L"Legname", L"Pietra", L"Argento"};
    return names[std::max<int32_t>(0, std::min<int32_t>(3, kind))];
}

const wchar_t *diplomacyRelationName(int32_t relation) {
    constexpr const wchar_t *names[] = {L"Alleato", L"Neutrale", L"Ostile"};
    return names[std::max<int32_t>(0, std::min<int32_t>(2, relation))];
}

COLORREF diplomacyRelationColor(int32_t relation) {
    if (relation == 0) return RGB(93, 188, 128);
    if (relation == 1) return RGB(218, 174, 79);
    return RGB(214, 82, 65);
}

bool diplomacyTradeEnabled(const MRTSFrontend *frontend) {
    int faction = frontend->diplomacySelectedFaction;
    int partnerIndex = faction * 4 + frontend->diplomacyRequestKind;
    int maximumReceive = frontend->diplomacyOfferAmount *
        frontend->diplomacyReceiveRatePercent / 100;
    return frontend->marketAvailable && faction >= 1 && faction <= 3 &&
        frontend->diplomacyRelations[static_cast<size_t>(faction)] == 0 &&
        frontend->diplomacyOfferKind != frontend->diplomacyRequestKind &&
        frontend->diplomacyOfferAmount > 0 && frontend->diplomacyRequestAmount > 0 &&
        frontend->diplomacyRequestAmount <= maximumReceive &&
        frontend->hudResources[static_cast<size_t>(frontend->diplomacyOfferKind)] >=
            frontend->diplomacyOfferAmount &&
        frontend->diplomacyPartnerResources[static_cast<size_t>(partnerIndex)] >=
            frontend->diplomacyRequestAmount;
}

void drawTechnologyProgress(MRTSFrontend *frontend, const DRAWITEMSTRUCT *item) {
    if (frontend == nullptr || item == nullptr || item->hDC == nullptr) return;
    RECT bounds = item->rcItem;
    HBRUSH background = CreateSolidBrush(RGB(25, 27, 31));
    FillRect(item->hDC, &bounds, background);
    DeleteObject(background);
    RECT fill = bounds;
    fill.left += 2;
    fill.top += 2;
    fill.bottom -= 2;
    fill.right = fill.left + (bounds.right - bounds.left - 4) *
        std::max<int32_t>(0, std::min<int32_t>(100, frontend->technologyProgressPercent)) / 100;
    if (fill.right > fill.left) {
        HBRUSH progress = CreateSolidBrush(RGB(193, 145, 62));
        FillRect(item->hDC, &fill, progress);
        DeleteObject(progress);
    }
    FrameRect(item->hDC, &bounds, reinterpret_cast<HBRUSH>(GetStockObject(GRAY_BRUSH)));
    std::wstring label = frontend->technologyName + L"  " +
        std::to_wstring(std::max<int32_t>(0, frontend->technologyProgressPercent)) + L"%";
    drawDiplomacyText(
        item->hDC, label, bounds, RGB(248, 238, 216),
        DT_CENTER | DT_VCENTER | DT_SINGLELINE
    );
}

void drawDiplomacyPanel(MRTSFrontend *frontend, const DRAWITEMSTRUCT *item) {
    if (frontend == nullptr || item == nullptr || item->hDC == nullptr) {
        return;
    }
    HDC dc = item->hDC;
    RECT bounds = item->rcItem;
    fillDiplomacyRect(dc, bounds, RGB(18, 20, 24));
    frameDiplomacyRect(dc, bounds, RGB(183, 135, 63), 3);
    fillDiplomacyRect(dc, diplomacyRect(bounds, 8, 8, 752, 36), RGB(48, 35, 27));
    drawDiplomacyText(
        dc, L"CONSIGLIO DIPLOMATICO", diplomacyRect(bounds, 16, 10, 580, 32),
        RGB(242, 214, 151), DT_LEFT | DT_VCENTER | DT_SINGLELINE
    );
    drawDiplomacyText(
        dc, frontend->marketAvailable ? L"Mercato operativo" : L"Costruisci un Mercato",
        diplomacyRect(bounds, 16, 39, 204, 83),
        frontend->marketAvailable ? RGB(106, 208, 142) : RGB(221, 106, 79),
        DT_CENTER | DT_VCENTER | DT_SINGLELINE
    );
    drawDiplomacyText(dc, L"T · CHIUDI", diplomacyRect(bounds, 660, 10, 744, 32), RGB(197, 164, 104), DT_RIGHT | DT_VCENTER | DT_SINGLELINE);

    drawDiplomacyText(dc, L"POTENZE", diplomacyRect(bounds, 16, 94, 204, 110), RGB(197, 164, 104));
    for (int faction = 1; faction <= 3; ++faction) {
        MRTSUIRect sharedCard = mrts_ui_diplomacy_faction_card(faction - 1);
        int top = static_cast<int>(sharedCard.y);
        RECT card = diplomacyRect(bounds, sharedCard);
        fillDiplomacyRect(
            dc, card,
            faction == frontend->diplomacySelectedFaction ? RGB(69, 55, 39) : RGB(34, 38, 43)
        );
        frameDiplomacyRect(dc, card, faction == frontend->diplomacySelectedFaction ? RGB(218, 166, 77) : RGB(78, 82, 87), 2);
        RECT portrait = diplomacyRect(bounds, 21, top + 5, 89, top + 73);
        drawDiplomacyBitmap(dc, frontend->diplomacyEnvoys, faction, 4, portrait);
        drawDiplomacyText(dc, diplomacyFactionName(faction), diplomacyRect(bounds, 96, top + 8, 196, top + 29), RGB(240, 222, 185));
        int relation = frontend->diplomacyRelations[static_cast<size_t>(faction)];
        drawDiplomacyText(dc, diplomacyRelationName(relation), diplomacyRect(bounds, 96, top + 50, 196, top + 72), diplomacyRelationColor(relation));
        int stock = faction * 4 + frontend->diplomacyRequestKind;
        std::wstring ledger = std::wstring(diplomacyResourceName(frontend->diplomacyRequestKind)) +
            L" " + std::to_wstring(frontend->diplomacyPartnerResources[static_cast<size_t>(stock)]);
        drawDiplomacyText(dc, ledger, diplomacyRect(bounds, 96, top + 29, 196, top + 50), RGB(164, 169, 174));
    }

    fillDiplomacyRect(dc, diplomacyRect(bounds, 218, 39, 744, 183), RGB(30, 33, 38));
    frameDiplomacyRect(dc, diplomacyRect(bounds, 218, 39, 744, 183), RGB(102, 82, 52));
    drawDiplomacyBitmap(
        dc, frontend->diplomacyEnvoys, frontend->diplomacySelectedFaction, 4,
        diplomacyRect(bounds, 226, 47, 354, 175)
    );
    drawDiplomacyText(dc, diplomacyFactionName(frontend->diplomacySelectedFaction), diplomacyRect(bounds, 368, 51, 728, 75), RGB(244, 220, 170));
    int selectedRelation = frontend->diplomacyRelations[static_cast<size_t>(frontend->diplomacySelectedFaction)];
    drawDiplomacyText(dc, diplomacyRelationName(selectedRelation), diplomacyRect(bounds, 368, 75, 728, 97), diplomacyRelationColor(selectedRelation));
    constexpr const wchar_t *relationButtons[] = {L"Richiedi alleanza", L"Proponi tregua", L"Dichiara guerra"};
    for (int relation = 0; relation < 3; ++relation) {
        RECT button = diplomacyRect(bounds, mrts_ui_diplomacy_relation_button(relation));
        bool active = relation == 2 ? relation == selectedRelation : relation == frontend->diplomacyRequestedRelation;
        fillDiplomacyRect(dc, button, active ? RGB(111, 78, 40) : RGB(48, 51, 56));
        frameDiplomacyRect(dc, button, diplomacyRelationColor(relation));
        drawDiplomacyText(dc, relationButtons[relation], button, RGB(238, 225, 198), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }
    int faction = frontend->diplomacySelectedFaction;
    std::wstring treatyStatus = frontend->diplomacyMapKnowledge[static_cast<size_t>(faction)] != 0
        ? L"Trattati: mappa acquisita" : L"Trattati: mappa non condivisa";
    int incomingKind = frontend->diplomacyIncomingTributes[static_cast<size_t>(faction * 2)];
    int incomingAmount = frontend->diplomacyIncomingTributes[static_cast<size_t>(faction * 2 + 1)];
    int outgoingKind = frontend->diplomacyOutgoingTributes[static_cast<size_t>(faction * 2)];
    int outgoingAmount = frontend->diplomacyOutgoingTributes[static_cast<size_t>(faction * 2 + 1)];
    if (incomingAmount > 0) treatyStatus += L"  ·  Ricevi " + std::to_wstring(incomingAmount) + L" " + diplomacyResourceName(incomingKind) + L"/min";
    if (outgoingAmount > 0) treatyStatus += L"  ·  Versi " + std::to_wstring(outgoingAmount) + L" " + diplomacyResourceName(outgoingKind) + L"/min";
    drawDiplomacyText(dc, treatyStatus, diplomacyRect(bounds, 368, 111, 728, 137), RGB(164, 169, 174));

    fillDiplomacyRect(dc, diplomacyRect(bounds, 218, 195, 744, 469), RGB(30, 33, 38));
    frameDiplomacyRect(dc, diplomacyRect(bounds, 218, 195, 744, 469), RGB(102, 82, 52));
    drawDiplomacyText(dc, L"TRATTATIVA COMMERCIALE", diplomacyRect(bounds, 230, 207, 732, 223), RGB(197, 164, 104));
    drawDiplomacyText(dc, L"LA TUA OFFERTA", diplomacyRect(bounds, 232, 234, 470, 250), RGB(210, 210, 207));
    drawDiplomacyText(dc, L"LA TUA RICHIESTA", diplomacyRect(bounds, 502, 234, 734, 250), RGB(210, 210, 207));
    for (int kind = 0; kind < 4; ++kind) {
        MRTSUIRect sharedOffer = mrts_ui_diplomacy_offer_resource(kind);
        MRTSUIRect sharedRequest = mrts_ui_diplomacy_request_resource(kind);
        RECT offer = diplomacyRect(bounds, sharedOffer);
        RECT request = diplomacyRect(bounds, sharedRequest);
        fillDiplomacyRect(dc, offer, kind == frontend->diplomacyOfferKind ? RGB(111, 78, 40) : RGB(43, 46, 51));
        fillDiplomacyRect(dc, request, kind == frontend->diplomacyRequestKind ? RGB(111, 78, 40) : RGB(43, 46, 51));
        int offerLeft = static_cast<int>(sharedOffer.x + 9);
        int requestLeft = static_cast<int>(sharedRequest.x + 9);
        drawDiplomacyBitmap(dc, frontend->diplomacyResourceIcons, kind, 4, diplomacyRect(bounds, offerLeft, 256, offerLeft + 34, 290));
        drawDiplomacyBitmap(dc, frontend->diplomacyResourceIcons, kind, 4, diplomacyRect(bounds, requestLeft, 256, requestLeft + 34, 290));
        frameDiplomacyRect(dc, offer, RGB(118, 102, 78));
        frameDiplomacyRect(dc, request, RGB(118, 102, 78));
        int partnerIndex = frontend->diplomacySelectedFaction * 4 + kind;
        drawDiplomacyText(dc, std::to_wstring(frontend->hudResources[static_cast<size_t>(kind)]), diplomacyRect(bounds, static_cast<int>(sharedOffer.x), 290, static_cast<int>(sharedOffer.x + sharedOffer.width), 308), RGB(238, 225, 198), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        drawDiplomacyText(dc, std::to_wstring(frontend->diplomacyPartnerResources[static_cast<size_t>(partnerIndex)]), diplomacyRect(bounds, static_cast<int>(sharedRequest.x), 290, static_cast<int>(sharedRequest.x + sharedRequest.width), 308), RGB(238, 225, 198), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }
    RECT offerMinus = diplomacyRect(bounds, mrts_ui_diplomacy_offer_minus());
    RECT offerPlus = diplomacyRect(bounds, mrts_ui_diplomacy_offer_plus());
    RECT requestMinus = diplomacyRect(bounds, mrts_ui_diplomacy_request_minus());
    RECT requestPlus = diplomacyRect(bounds, mrts_ui_diplomacy_request_plus());
    for (RECT button : {offerMinus, offerPlus, requestMinus, requestPlus}) {
        fillDiplomacyRect(dc, button, RGB(55, 58, 63));
        frameDiplomacyRect(dc, button, RGB(135, 113, 77));
    }
    drawDiplomacyText(dc, L"−", offerMinus, RGB(245, 225, 188), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    drawDiplomacyText(dc, L"+", offerPlus, RGB(245, 225, 188), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    drawDiplomacyText(dc, L"−", requestMinus, RGB(245, 225, 188), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    drawDiplomacyText(dc, L"+", requestPlus, RGB(245, 225, 188), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    drawDiplomacyText(dc, std::to_wstring(frontend->diplomacyOfferAmount), diplomacyRect(bounds, 278, 330, 418, 364), RGB(244, 232, 205), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    drawDiplomacyText(dc, std::to_wstring(frontend->diplomacyRequestAmount), diplomacyRect(bounds, 548, 330, 688, 364), RGB(244, 232, 205), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    constexpr int mapOfferFlag = 1;
    constexpr int mapRequestFlag = 2;
    constexpr int tributeOfferFlag = 4;
    constexpr int tributeRequestFlag = 8;
    struct ProposalButton { RECT rect; int flag; const wchar_t *label; };
    ProposalButton proposalButtons[] = {
        {diplomacyRect(bounds, mrts_ui_diplomacy_offer_map()), mapOfferFlag, L"Info mappa"},
        {diplomacyRect(bounds, mrts_ui_diplomacy_offer_tribute()), tributeOfferFlag, L"Tributo/min"},
        {diplomacyRect(bounds, mrts_ui_diplomacy_request_map()), mapRequestFlag, L"Info mappa"},
        {diplomacyRect(bounds, mrts_ui_diplomacy_request_tribute()), tributeRequestFlag, L"Tributo/min"}
    };
    for (const ProposalButton &proposal : proposalButtons) {
        bool active = (frontend->diplomacyProposalFlags & proposal.flag) != 0;
        fillDiplomacyRect(dc, proposal.rect, active ? RGB(111, 78, 40) : RGB(48, 51, 56));
        frameDiplomacyRect(dc, proposal.rect, RGB(135, 113, 77));
        drawDiplomacyText(dc, proposal.label, proposal.rect, RGB(238, 225, 198), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }

    bool enabled = diplomacyTradeEnabled(frontend);
    RECT execute = diplomacyRect(bounds, mrts_ui_diplomacy_execute_trade());
    fillDiplomacyRect(dc, execute, enabled ? RGB(126, 83, 39) : RGB(61, 61, 61));
    frameDiplomacyRect(dc, execute, enabled ? RGB(227, 171, 79) : RGB(102, 102, 102), 2);
    drawDiplomacyText(dc, L"SCAMBIO IMMEDIATO", execute, enabled ? RGB(255, 235, 194) : RGB(151, 151, 151), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    bool proposalEnabled = frontend->diplomacyRequestedRelation >= 0 || frontend->diplomacyProposalFlags != 0;
    RECT propose = diplomacyRect(bounds, mrts_ui_diplomacy_execute_treaty());
    fillDiplomacyRect(dc, propose, proposalEnabled ? RGB(126, 83, 39) : RGB(61, 61, 61));
    frameDiplomacyRect(dc, propose, proposalEnabled ? RGB(227, 171, 79) : RGB(102, 102, 102), 2);
    drawDiplomacyText(dc, L"INVIA PROPOSTA", propose, proposalEnabled ? RGB(255, 235, 194) : RGB(151, 151, 151), DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    drawDiplomacyText(dc, frontend->diplomacyMessage, diplomacyRect(bounds, 218, 481, 744, 526), RGB(195, 199, 202), DT_LEFT | DT_WORDBREAK);
}

void handleDiplomacyPanelClick(MRTSFrontend *frontend) {
    POINT cursor{};
    RECT bounds{};
    if (frontend->diplomacyPanel == nullptr || GetCursorPos(&cursor) == FALSE ||
        ScreenToClient(frontend->diplomacyPanel, &cursor) == FALSE ||
        GetClientRect(frontend->diplomacyPanel, &bounds) == FALSE) {
        return;
    }
    for (int faction = 1; faction <= 3; ++faction) {
        if (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_faction_card(faction - 1)), cursor)) {
            frontend->diplomacySelectedFaction = faction;
            InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
            return;
        }
    }
    for (int relation = 0; relation < 3; ++relation) {
        if (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_relation_button(relation)), cursor)) {
            if (relation == 2) {
                pushDiplomacyRelation(frontend, relation);
            } else {
                frontend->diplomacyRequestedRelation = relation;
                InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
            }
            return;
        }
    }
    for (int kind = 0; kind < 4; ++kind) {
        if (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_offer_resource(kind)), cursor)) {
            frontend->diplomacyOfferKind = kind;
            if (frontend->diplomacyRequestKind == kind) frontend->diplomacyRequestKind = (kind + 1) % 4;
            InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
            return;
        }
        if (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_request_resource(kind)), cursor)) {
            frontend->diplomacyRequestKind = kind;
            if (frontend->diplomacyOfferKind == kind) frontend->diplomacyOfferKind = (kind + 1) % 4;
            InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
            return;
        }
    }
    int offerDelta = diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_offer_minus()), cursor) ? -25 :
        (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_offer_plus()), cursor) ? 25 : 0);
    int requestDelta = diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_request_minus()), cursor) ? -10 :
        (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_request_plus()), cursor) ? 10 : 0);
    if (offerDelta != 0 || requestDelta != 0) {
        frontend->diplomacyOfferAmount = std::max(25, std::min(500, frontend->diplomacyOfferAmount + offerDelta));
        frontend->diplomacyRequestAmount = std::max(10, std::min(500, frontend->diplomacyRequestAmount + requestDelta));
        InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
        return;
    }
    struct ProposalHit { RECT rect; int flag; };
    ProposalHit proposalHits[] = {
        {diplomacyRect(bounds, mrts_ui_diplomacy_offer_map()), 1},
        {diplomacyRect(bounds, mrts_ui_diplomacy_offer_tribute()), 4},
        {diplomacyRect(bounds, mrts_ui_diplomacy_request_map()), 2},
        {diplomacyRect(bounds, mrts_ui_diplomacy_request_tribute()), 8}
    };
    for (const ProposalHit &proposal : proposalHits) {
        if (diplomacyContains(proposal.rect, cursor)) {
            frontend->diplomacyProposalFlags ^= proposal.flag;
            InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
            return;
        }
    }
    if (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_execute_trade()), cursor) && diplomacyTradeEnabled(frontend)) {
        pushDiplomacyTrade(frontend);
        return;
    }
    if (diplomacyContains(diplomacyRect(bounds, mrts_ui_diplomacy_execute_treaty()), cursor) &&
        (frontend->diplomacyRequestedRelation >= 0 || frontend->diplomacyProposalFlags != 0)) {
        pushDiplomacyProposal(frontend);
        InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
    }
}

void moveCameraFromMinimap(MRTSFrontend *frontend) {
    if (frontend->screen != MRTS_SCREEN_GAME || frontend->minimap == nullptr) {
        return;
    }
    POINT cursor{};
    RECT bounds{};
    if (GetCursorPos(&cursor) == FALSE || ScreenToClient(frontend->minimap, &cursor) == FALSE ||
        GetClientRect(frontend->minimap, &bounds) == FALSE) {
        return;
    }
    float width = static_cast<float>(std::max<LONG>(1, bounds.right - bounds.left));
    float height = static_cast<float>(std::max<LONG>(1, bounds.bottom - bounds.top));
    float normalizedX = clampFloat(static_cast<float>(cursor.x) / width, 0, 1);
    float normalizedZ = clampFloat(static_cast<float>(cursor.y) / height, 0, 1);
    frontend->cameraTargetX = -kTerrainHalf + normalizedX * kTerrainHalf * 2;
    frontend->cameraTargetZ = -kTerrainHalf + normalizedZ * kTerrainHalf * 2;
    float targetLimit = kTerrainHalf - 2.0f;
    frontend->cameraTargetX = clampFloat(frontend->cameraTargetX, -targetLimit, targetLimit);
    frontend->cameraTargetZ = clampFloat(frontend->cameraTargetZ, -targetLimit, targetLimit);
    SetFocus(frontend->window);
    invalidateMinimap(frontend);
}

void drawSelectionFeedback(MRTSFrontend *frontend) {
    if (!frontend->selecting || frontend->window == nullptr) {
        return;
    }
    int32_t left = std::min<LONG>(frontend->selectionStart.x, frontend->selectionCurrent.x);
    int32_t top = std::min<LONG>(frontend->selectionStart.y, frontend->selectionCurrent.y);
    int32_t right = std::max<LONG>(frontend->selectionStart.x, frontend->selectionCurrent.x);
    int32_t bottom = std::max<LONG>(frontend->selectionStart.y, frontend->selectionCurrent.y);
    if (right - left < 3 && bottom - top < 3) {
        return;
    }
    HDC deviceContext = GetDC(frontend->window);
    if (deviceContext == nullptr) {
        return;
    }
    HPEN pen = CreatePen(PS_SOLID, 2, RGB(255, 214, 64));
    if (pen != nullptr) {
        HGDIOBJ previousPen = SelectObject(deviceContext, pen);
        HGDIOBJ previousBrush = SelectObject(deviceContext, GetStockObject(NULL_BRUSH));
        Rectangle(deviceContext, left, top, right, bottom);
        SelectObject(deviceContext, previousBrush);
        SelectObject(deviceContext, previousPen);
        DeleteObject(pen);
    }
    ReleaseDC(frontend->window, deviceContext);
}

void requestQuit(MRTSFrontend *frontend) {
    if (frontend->quitRequested) {
        return;
    }
    pushEvent(frontend, frontendEvent(MRTS_EVENT_QUIT));
    frontend->quitRequested = true;
    if (frontend->window != nullptr) {
        DestroyWindow(frontend->window);
    }
}

bool handleControlCommand(MRTSFrontend *frontend, WPARAM wParam) {
    if (HIWORD(wParam) != BN_CLICKED) {
        return false;
    }
    int32_t identifier = static_cast<int32_t>(LOWORD(wParam));
    if (identifier == kMinimapButton) {
        moveCameraFromMinimap(frontend);
        return true;
    }
    if (identifier == kDiplomacyButton) {
        frontend->diplomacyVisible = !frontend->diplomacyVisible;
        refreshControlVisibility(frontend);
        if (frontend->diplomacyVisible && frontend->diplomacyPanel != nullptr) {
            SetWindowPos(frontend->diplomacyPanel, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
            InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
        }
        SetFocus(frontend->window);
        return true;
    }
    if (identifier == kDiplomacyPanel) {
        handleDiplomacyPanelClick(frontend);
        return true;
    }
    int32_t menuAction = MRTS_ACTION_NONE;
    if (identifier == kNewGameButton) {
        menuAction = MRTS_ACTION_NEW_GAME;
    } else if (identifier == kHostGameButton) {
        menuAction = MRTS_ACTION_HOST_GAME;
    } else if (identifier == kJoinGameButton) {
        menuAction = MRTS_ACTION_JOIN_GAME;
    } else if (identifier == kHostInternetButton) {
        menuAction = MRTS_ACTION_HOST_INTERNET;
    } else if (identifier == kJoinInternetButton) {
        menuAction = MRTS_ACTION_JOIN_INTERNET;
    } else if (identifier == kQuitGameButton) {
        menuAction = MRTS_ACTION_QUIT_GAME;
    }
    if (menuAction != MRTS_ACTION_NONE) {
        captureMenuSettings(frontend);
        pushAction(frontend, MRTS_EVENT_MENU_ACTION, menuAction);
        if (menuAction == MRTS_ACTION_QUIT_GAME) {
            requestQuit(frontend);
        }
        return true;
    }
    if (identifier == kMatchMenuButton) {
        pushAction(frontend, MRTS_EVENT_MENU_ACTION, MRTS_ACTION_RETURN_TO_MENU);
        return true;
    }
    if (identifier == kMatchQuitButton) {
        pushAction(frontend, MRTS_EVENT_MENU_ACTION, MRTS_ACTION_QUIT_GAME);
        requestQuit(frontend);
        return true;
    }
    int32_t actionIndex = identifier - kHUDButtonBase;
    if (actionIndex < 0 || actionIndex >= kMaximumHUDActions ||
        static_cast<size_t>(actionIndex) >= frontend->hudActions.size()) {
        return false;
    }
    const HUDActionsCopy &action = frontend->hudActions[static_cast<size_t>(actionIndex)];
    if (action.enabled) {
        pushAction(frontend, MRTS_EVENT_HUD_ACTION, action.actionID, action.argument);
    }
    SetFocus(frontend->window);
    return true;
}

bool handleKeyDown(MRTSFrontend *frontend, WPARAM key, LPARAM flags) {
    if (frontend->screen == MRTS_SCREEN_GAME && setCameraKey(frontend, key, true)) {
        return true;
    }
    if ((flags & (static_cast<LPARAM>(1) << 30)) != 0) {
        return true;
    }
    if (key == VK_ESCAPE) {
        if (frontend->screen == MRTS_SCREEN_GAME && frontend->diplomacyVisible) {
            frontend->diplomacyVisible = false;
            refreshControlVisibility(frontend);
            SetFocus(frontend->window);
            return true;
        }
        frontend->escapePressed = true;
        pushAction(frontend, MRTS_EVENT_ESCAPE, MRTS_ACTION_NONE);
        return true;
    }
    if (frontend->screen != MRTS_SCREEN_GAME) {
        return false;
    }
    if (key == 'T') {
        frontend->diplomacyVisible = !frontend->diplomacyVisible;
        refreshControlVisibility(frontend);
        if (frontend->diplomacyPanel != nullptr) {
            if (frontend->diplomacyVisible) {
                SetWindowPos(frontend->diplomacyPanel, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
            }
            InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
        }
        SetFocus(frontend->window);
        return true;
    }
    if (key == 'A') {
        pushAction(frontend, MRTS_EVENT_ACTION_MODE, MRTS_ACTION_ATTACK_MOVE);
        return true;
    }
    if (key == 'P') {
        pushAction(frontend, MRTS_EVENT_ACTION_MODE, MRTS_ACTION_PATROL);
        return true;
    }
    if (key == 'S') {
        frontend->stopPressed = true;
        pushAction(frontend, MRTS_EVENT_HUD_ACTION, MRTS_ACTION_STOP);
        return true;
    }
    if (key == 'H') {
        frontend->holdPressed = true;
        pushAction(frontend, MRTS_EVENT_HUD_ACTION, MRTS_ACTION_HOLD);
        return true;
    }
    if (key >= '1' && key <= '4') {
        int32_t kind = static_cast<int32_t>(key - '1');
        frontend->productionKindPressed = kind;
        frontend->shiftDown = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
        pushAction(
            frontend,
            MRTS_EVENT_HUD_ACTION,
            frontend->shiftDown ? MRTS_ACTION_UNIT_UPGRADE : MRTS_ACTION_PRODUCE,
            kind
        );
        return true;
    }
    if (key >= VK_F1 && key <= VK_F12) {
        int32_t kind = static_cast<int32_t>(key - VK_F1);
        frontend->buildKindPressed = kind;
        pushAction(frontend, MRTS_EVENT_HUD_ACTION, MRTS_ACTION_BUILD, kind);
        return true;
    }
    if (key == 'U') {
        frontend->upgradePressed = true;
        pushAction(frontend, MRTS_EVENT_HUD_ACTION, MRTS_ACTION_UPGRADE);
        return true;
    }
    if (key == 'C') {
        frontend->cancelQueuePressed = true;
        pushAction(frontend, MRTS_EVENT_HUD_ACTION, MRTS_ACTION_CANCEL_QUEUE);
        return true;
    }
    if (key == 'E') {
        frontend->ejectPressed = true;
        pushAction(frontend, MRTS_EVENT_HUD_ACTION, MRTS_ACTION_EJECT);
        return true;
    }
    return false;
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
    case WM_GETMINMAXINFO: {
        auto *bounds = reinterpret_cast<MINMAXINFO *>(lParam);
        RECT minimumClient{0, 0, 640, 480};
        DWORD style = static_cast<DWORD>(GetWindowLongPtrW(window, GWL_STYLE));
        DWORD extendedStyle = static_cast<DWORD>(GetWindowLongPtrW(window, GWL_EXSTYLE));
        if (AdjustWindowRectEx(&minimumClient, style, FALSE, extendedStyle) != FALSE) {
            bounds->ptMinTrackSize.x = minimumClient.right - minimumClient.left;
            bounds->ptMinTrackSize.y = minimumClient.bottom - minimumClient.top;
        }
        return 0;
    }
    case WM_SIZE:
        resizeRenderTarget(frontend, LOWORD(lParam), HIWORD(lParam));
        return 0;
    case WM_LBUTTONDOWN:
        beginSelection(frontend, lParam);
        return 0;
    case WM_MOUSEMOVE:
        updateSelection(frontend, lParam);
        return 0;
    case WM_LBUTTONUP:
        endSelection(frontend, lParam);
        return 0;
    case WM_RBUTTONDOWN:
        recordWorldCommand(frontend, lParam);
        return 0;
    case WM_MOUSEWHEEL: {
        if (frontend->screen != MRTS_SCREEN_GAME) {
            return 0;
        }
        float wheelSteps = static_cast<float>(GET_WHEEL_DELTA_WPARAM(wParam)) /
            static_cast<float>(WHEEL_DELTA);
        frontend->cameraSpan *= std::pow(0.84f, wheelSteps);
        frontend->cameraSpan = clampFloat(frontend->cameraSpan, 34.0f, 190.0f);
        invalidateMinimap(frontend);
        return 0;
    }
    case WM_CTLCOLORSTATIC: {
        HDC dc = reinterpret_cast<HDC>(wParam);
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, RGB(232, 225, 210));
        return reinterpret_cast<LRESULT>(GetStockObject(BLACK_BRUSH));
    }
    case WM_CTLCOLOREDIT:
    case WM_CTLCOLORLISTBOX: {
        HDC dc = reinterpret_cast<HDC>(wParam);
        SetBkColor(dc, RGB(32, 31, 29));
        SetTextColor(dc, RGB(240, 236, 226));
        return reinterpret_cast<LRESULT>(GetStockObject(DKGRAY_BRUSH));
    }
    case WM_DRAWITEM: {
        auto *item = reinterpret_cast<DRAWITEMSTRUCT *>(lParam);
        if (item != nullptr && isThemedButton(static_cast<int32_t>(item->CtlID))) {
            drawThemedButton(item);
            return TRUE;
        }
        if (item != nullptr && item->CtlID == kMinimapButton) {
            drawMinimap(frontend, item);
            return TRUE;
        }
        if (item != nullptr && item->CtlID == kDiplomacyPanel) {
            drawDiplomacyPanel(frontend, item);
            return TRUE;
        }
        if (item != nullptr && item->CtlID == kTechnologyProgress) {
            drawTechnologyProgress(frontend, item);
            return TRUE;
        }
        break;
    }
    case WM_KEYDOWN:
        if (handleKeyDown(frontend, wParam, lParam)) {
            return 0;
        }
        break;
    case WM_SYSKEYDOWN:
        if (wParam == VK_F10 && handleKeyDown(frontend, wParam, lParam)) {
            return 0;
        }
        break;
    case WM_KEYUP:
        if (setCameraKey(frontend, wParam, false)) {
            return 0;
        }
        break;
    case WM_SYSKEYUP:
        if (wParam == VK_F10) {
            return 0;
        }
        break;
    case WM_COMMAND:
        if (handleControlCommand(frontend, wParam)) {
            return 0;
        }
        break;
    case WM_CAPTURECHANGED:
        if (reinterpret_cast<HWND>(lParam) != frontend->window) {
            frontend->selecting = false;
        }
        return 0;
    case WM_KILLFOCUS:
        clearCameraKeys(frontend);
        return 0;
    case WM_CLOSE:
        requestQuit(frontend);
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
    windowClass.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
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
    constexpr DWORD windowStyle = WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN;
    RECT bounds{0, 0, std::max<int32_t>(640, width), std::max<int32_t>(480, height)};
    AdjustWindowRect(&bounds, windowStyle, FALSE);
    std::wstring windowTitle = wideString(title);
    frontend->window = CreateWindowExW(
        0,
        kWindowClassName,
        windowTitle.c_str(),
        windowStyle,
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
    createControls(frontend);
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
            row_major float4x4 model;
            row_major float4x4 normalTransform;
            float4 lightDirection;
            float4 tint;
            float4 material;
        };
        Texture2D diffuseTexture : register(t0);
        Texture2D fogTexture : register(t1);
        SamplerState diffuseSampler : register(s0);
        struct VertexInput {
            float3 position : POSITION;
            float3 normal : NORMAL;
            float4 color : COLOR;
            float2 uv : TEXCOORD0;
        };
        struct VertexOutput {
            float4 position : SV_POSITION;
            float4 color : COLOR;
            float2 uv : TEXCOORD0;
            float lighting : TEXCOORD1;
            float3 worldPosition : TEXCOORD2;
            float teamMask : TEXCOORD3;
        };
        VertexOutput vertexMain(VertexInput input) {
            VertexOutput output;
            float4 worldPosition = mul(float4(input.position, 1.0), model);
            output.position = mul(worldPosition, viewProjection);
            float3 worldNormal = mul(float4(input.normal, 0.0), normalTransform).xyz;
            float normalLength = dot(worldNormal, worldNormal);
            output.lighting = 1.0;
            if (normalLength > 0.001) {
                output.lighting = 0.48 + 0.52 * saturate(dot(normalize(worldNormal), normalize(lightDirection.xyz)));
            }
            output.color = input.color;
            output.uv = input.uv;
            output.worldPosition = worldPosition.xyz;
            output.teamMask = 1.0;
            return output;
        }
        struct AnimatedVertexInput {
            float3 positionA : POSITION0;
            float3 normalA : NORMAL0;
            float4 colorA : COLOR0;
            float2 uvA : TEXCOORD0;
            float3 positionB : POSITION1;
            float3 normalB : NORMAL1;
            float4 colorB : COLOR1;
            float2 uvB : TEXCOORD1;
        };
        VertexOutput animatedVertexMain(AnimatedVertexInput input) {
            VertexOutput output;
            float frameBlend = saturate(material.w);
            float3 localPosition = lerp(input.positionA, input.positionB, frameBlend);
            float3 localNormal = normalize(lerp(input.normalA, input.normalB, frameBlend));
            float4 worldPosition = mul(float4(localPosition, 1.0), model);
            output.position = mul(worldPosition, viewProjection);
            float3 worldNormal = mul(float4(localNormal, 0.0), normalTransform).xyz;
            float normalLength = dot(worldNormal, worldNormal);
            output.lighting = normalLength > 0.001
                ? 0.48 + 0.52 * saturate(dot(normalize(worldNormal), normalize(lightDirection.xyz)))
                : 1.0;
            output.color = float4(1.0, 1.0, 1.0, 1.0);
            output.uv = lerp(input.uvA, input.uvB, frameBlend);
            output.worldPosition = worldPosition.xyz;
            output.teamMask = saturate(lerp(input.colorA.x, input.colorB.x, frameBlend));
            return output;
        }
        float4 pixelMain(VertexOutput input) : SV_TARGET {
            float4 baseColor = input.color;
            if (material.x > 0.5) {
                float4 sampled = diffuseTexture.Sample(diffuseSampler, input.uv);
                baseColor.rgb = sampled.rgb * lerp(input.color.rgb, float3(1.0, 1.0, 1.0), 0.72);
                baseColor.a *= sampled.a;
            }
            float tintWeight = material.w >= 0.0 ? input.teamMask : 1.0;
            float3 tintScale = lerp(
                float3(1.0, 1.0, 1.0),
                saturate(tint.rgb * 1.35),
                saturate(material.y * tintWeight)
            );
            float fogShade = 1.0;
            if (material.z > 0.5) {
                float2 fogUV = clamp((input.worldPosition.xz + 96.0) / 192.0, 0.001, 0.999);
                float visibilityValue = fogTexture.SampleLevel(diffuseSampler, fogUV, 0).r;
                fogShade = visibilityValue < 0.25 ? 0.08 : (visibilityValue < 0.78 ? 0.43 : 1.0);
            }
            return float4(baseColor.rgb * tintScale * input.lighting * fogShade, baseColor.a * tint.a);
        }
    )hlsl";
    ID3DBlob *vertexBytecode = nullptr;
    ID3DBlob *animatedVertexBytecode = nullptr;
    ID3DBlob *pixelBytecode = nullptr;
    if (!compileShader(shaderSource, "vertexMain", "vs_4_0", &vertexBytecode) ||
        !compileShader(shaderSource, "animatedVertexMain", "vs_4_0", &animatedVertexBytecode) ||
        !compileShader(shaderSource, "pixelMain", "ps_4_0", &pixelBytecode)) {
        releaseCOM(vertexBytecode);
        releaseCOM(animatedVertexBytecode);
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
        result = frontend->device->CreateVertexShader(
            animatedVertexBytecode->GetBufferPointer(),
            animatedVertexBytecode->GetBufferSize(),
            nullptr,
            &frontend->animatedVertexShader
        );
    }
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
        {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 24, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 40, D3D11_INPUT_PER_VERTEX_DATA, 0}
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
    D3D11_INPUT_ELEMENT_DESC animatedLayout[] = {
        {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"NORMAL", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 12, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 24, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 40, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"POSITION", 1, DXGI_FORMAT_R32G32B32_FLOAT, 1, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"NORMAL", 1, DXGI_FORMAT_R32G32B32_FLOAT, 1, 12, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"COLOR", 1, DXGI_FORMAT_R32G32B32A32_FLOAT, 1, 24, D3D11_INPUT_PER_VERTEX_DATA, 0},
        {"TEXCOORD", 1, DXGI_FORMAT_R32G32_FLOAT, 1, 40, D3D11_INPUT_PER_VERTEX_DATA, 0}
    };
    if (SUCCEEDED(result)) {
        result = frontend->device->CreateInputLayout(
            animatedLayout,
            static_cast<UINT>(sizeof(animatedLayout) / sizeof(animatedLayout[0])),
            animatedVertexBytecode->GetBufferPointer(),
            animatedVertexBytecode->GetBufferSize(),
            &frontend->animatedInputLayout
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
    animatedVertexBytecode->Release();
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
    frontend->assets.load(frontend->device);
    if (!frontend->assets.root.empty()) {
        std::wstring iconPath = frontend->assets.root + L"\\Generated\\AppIcon\\DiadochiRTS-Windows.ico";
        std::wstring envoyPath = frontend->assets.root +
            L"\\Generated\\GUI\\diadochi-diplomacy-envoys-windows.bmp";
        std::wstring resourcePath = frontend->assets.root +
            L"\\Generated\\GUI\\diadochi-resource-icons-windows.bmp";
        frontend->diplomacyEnvoys = static_cast<HBITMAP>(LoadImageW(
            nullptr, envoyPath.c_str(), IMAGE_BITMAP, 0, 0, LR_LOADFROMFILE | LR_CREATEDIBSECTION
        ));
        frontend->diplomacyResourceIcons = static_cast<HBITMAP>(LoadImageW(
            nullptr, resourcePath.c_str(), IMAGE_BITMAP, 0, 0, LR_LOADFROMFILE | LR_CREATEDIBSECTION
        ));
        frontend->applicationIconLarge = static_cast<HICON>(LoadImageW(
            nullptr, iconPath.c_str(), IMAGE_ICON,
            GetSystemMetrics(SM_CXICON), GetSystemMetrics(SM_CYICON), LR_LOADFROMFILE
        ));
        frontend->applicationIconSmall = static_cast<HICON>(LoadImageW(
            nullptr, iconPath.c_str(), IMAGE_ICON,
            GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_LOADFROMFILE
        ));
        if (frontend->applicationIconLarge != nullptr) {
            SendMessageW(frontend->window, WM_SETICON, ICON_BIG,
                         reinterpret_cast<LPARAM>(frontend->applicationIconLarge));
        }
        if (frontend->applicationIconSmall != nullptr) {
            SendMessageW(frontend->window, WM_SETICON, ICON_SMALL,
                         reinterpret_cast<LPARAM>(frontend->applicationIconSmall));
        }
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

Vertex vertex(Point3 position, Point3 normal, Color color, float u = 0, float v = 0) {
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
        color.a,
        u,
        v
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
    if (enemy) {
        result = {0.96f, 0.43f, 0.06f, 1.0f};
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

float terrainCellHeight(const MRTSFrontend *frontend, int32_t x, int32_t z) {
    x = std::max<int32_t>(0, std::min<int32_t>(kMapGridSize - 1, x));
    z = std::max<int32_t>(0, std::min<int32_t>(kMapGridSize - 1, z));
    size_t cell = static_cast<size_t>(z * kMapGridSize + x);
    if (frontend->terrainWater[cell] != 0) {
        return -0.22f;
    }
    return static_cast<float>(frontend->terrainHeights[cell]) * 0.28f;
}

float terrainCornerHeight(const MRTSFrontend *frontend, int32_t x, int32_t z) {
    float total = 0;
    int32_t count = 0;
    for (int32_t sampleZ = z - 1; sampleZ <= z; ++sampleZ) {
        for (int32_t sampleX = x - 1; sampleX <= x; ++sampleX) {
            if (sampleX < 0 || sampleX >= kMapGridSize || sampleZ < 0 || sampleZ >= kMapGridSize) {
                continue;
            }
            total += terrainCellHeight(frontend, sampleX, sampleZ);
            ++count;
        }
    }
    return count > 0 ? total / static_cast<float>(count) : 0;
}

void appendTerrainTriangle(
    std::vector<Vertex> &vertices,
    Point3 first,
    Point3 second,
    Point3 third,
    Color color,
    float firstU,
    float firstV,
    float secondU,
    float secondV,
    float thirdU,
    float thirdV
) {
    Point3 normal = normalized(cross(subtract(second, first), subtract(third, first)));
    vertices.push_back(vertex(first, normal, color, firstU, firstV));
    vertices.push_back(vertex(second, normal, color, secondU, secondV));
    vertices.push_back(vertex(third, normal, color, thirdU, thirdV));
}

bool createStaticMapBuffer(
    MRTSFrontend *frontend,
    const std::vector<Vertex> &vertices,
    ID3D11Buffer *&buffer,
    UINT &vertexCount
) {
    releaseCOM(buffer);
    vertexCount = 0;
    if (vertices.empty() || frontend->device == nullptr ||
        vertices.size() > static_cast<size_t>(UINT_MAX) / sizeof(Vertex)) {
        return vertices.empty();
    }
    D3D11_BUFFER_DESC description{};
    description.ByteWidth = static_cast<UINT>(vertices.size() * sizeof(Vertex));
    description.Usage = D3D11_USAGE_IMMUTABLE;
    description.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    D3D11_SUBRESOURCE_DATA data{};
    data.pSysMem = vertices.data();
    if (FAILED(frontend->device->CreateBuffer(&description, &data, &buffer))) {
        return false;
    }
    vertexCount = static_cast<UINT>(vertices.size());
    return true;
}

void rebuildMapGeometry(MRTSFrontend *frontend) {
    releaseCOM(frontend->mapTerrainBuffer);
    releaseCOM(frontend->mapWaterBuffer);
    frontend->mapTerrainVertexCount = 0;
    frontend->mapWaterVertexCount = 0;
    if (frontend->terrainHeights.size() != kMapCellCount ||
        frontend->terrainWater.size() != kMapCellCount) {
        return;
    }
    std::vector<Vertex> terrain;
    std::vector<Vertex> water;
    constexpr int32_t sampledWidth = kMapGridSize / kTerrainSampleStep;
    terrain.reserve(static_cast<size_t>(sampledWidth * sampledWidth * 6));
    water.reserve(static_cast<size_t>(sampledWidth * sampledWidth));
    bool textured = frontend->assets.terrainTexture != nullptr && frontend->assets.sampler != nullptr;
    for (int32_t z = 0; z < kMapGridSize; z += kTerrainSampleStep) {
        for (int32_t x = 0; x < kMapGridSize; x += kTerrainSampleStep) {
            int32_t x1 = std::min<int32_t>(kMapGridSize, x + kTerrainSampleStep);
            int32_t z1 = std::min<int32_t>(kMapGridSize, z + kTerrainSampleStep);
            Point3 first{
                -kTerrainHalf + static_cast<float>(x),
                terrainCornerHeight(frontend, x, z),
                -kTerrainHalf + static_cast<float>(z)
            };
            Point3 second{
                -kTerrainHalf + static_cast<float>(x1),
                terrainCornerHeight(frontend, x1, z),
                -kTerrainHalf + static_cast<float>(z)
            };
            Point3 third{
                -kTerrainHalf + static_cast<float>(x1),
                terrainCornerHeight(frontend, x1, z1),
                -kTerrainHalf + static_cast<float>(z1)
            };
            Point3 fourth{
                -kTerrainHalf + static_cast<float>(x),
                terrainCornerHeight(frontend, x, z1),
                -kTerrainHalf + static_cast<float>(z1)
            };
            int32_t centerCell = std::min<int32_t>(kMapCellCount - 1, (z + 1) * kMapGridSize + x + 1);
            float heightTint = clampFloat(
                static_cast<float>(frontend->terrainHeights[static_cast<size_t>(centerCell)]) * 0.025f,
                -0.04f,
                0.12f
            );
            int32_t variant = std::abs((x / kTerrainSampleStep) * 3 + z / kTerrainSampleStep) % 3;
            Color color = textured ?
                Color{0.79f + heightTint, 0.86f + heightTint, 0.73f + heightTint, 1.0f} :
                Color{0.19f + 0.018f * variant + heightTint,
                      0.31f + 0.016f * variant + heightTint,
                      0.15f + heightTint * 0.55f,
                      1.0f};
            constexpr float uv0 = 0.004f;
            constexpr float uv1 = 0.246f;
            appendTerrainTriangle(
                terrain, first, third, second, color,
                uv0, uv0, uv1, uv1, uv1, uv0
            );
            appendTerrainTriangle(
                terrain, first, fourth, third, color,
                uv0, uv0, uv0, uv1, uv1, uv1
            );

            int32_t waterCells = 0;
            for (int32_t cellZ = z; cellZ < z1; ++cellZ) {
                for (int32_t cellX = x; cellX < x1; ++cellX) {
                    size_t cell = static_cast<size_t>(cellZ * kMapGridSize + cellX);
                    waterCells += frontend->terrainWater[cell] != 0 ? 1 : 0;
                }
            }
            int32_t sampledCells = (x1 - x) * (z1 - z);
            if (waterCells * 2 >= sampledCells) {
                Color waterColor{0.10f, 0.40f, 0.68f, 0.78f};
                Point3 waterFirst{first.x, 0.015f, first.z};
                Point3 waterSecond{second.x, 0.015f, second.z};
                Point3 waterThird{third.x, 0.015f, third.z};
                Point3 waterFourth{fourth.x, 0.015f, fourth.z};
                appendTriangle(water, waterFirst, waterThird, waterSecond, waterColor);
                appendTriangle(water, waterFirst, waterFourth, waterThird, waterColor);
            }
        }
    }
    if (!createStaticMapBuffer(
            frontend,
            terrain,
            frontend->mapTerrainBuffer,
            frontend->mapTerrainVertexCount
        )) {
        frontend->terrainHeights.clear();
        frontend->terrainWater.clear();
        return;
    }
    createStaticMapBuffer(
        frontend,
        water,
        frontend->mapWaterBuffer,
        frontend->mapWaterVertexCount
    );
}

void releaseVisibilityTexture(MRTSFrontend *frontend) {
    releaseCOM(frontend->visibilityTextureView);
    releaseCOM(frontend->visibilityTexture);
}

bool uploadVisibilityTexture(MRTSFrontend *frontend) {
    if (frontend->device == nullptr || frontend->context == nullptr ||
        frontend->visibility.size() != kMapCellCount) {
        return false;
    }
    if (frontend->visibilityTexture == nullptr) {
        D3D11_TEXTURE2D_DESC description{};
        description.Width = kMapGridSize;
        description.Height = kMapGridSize;
        description.MipLevels = 1;
        description.ArraySize = 1;
        description.Format = DXGI_FORMAT_R8_UNORM;
        description.SampleDesc.Count = 1;
        description.Usage = D3D11_USAGE_DYNAMIC;
        description.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        description.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
        if (FAILED(frontend->device->CreateTexture2D(
                &description,
                nullptr,
                &frontend->visibilityTexture
            ))) {
            return false;
        }
        if (FAILED(frontend->device->CreateShaderResourceView(
                frontend->visibilityTexture,
                nullptr,
                &frontend->visibilityTextureView
            ))) {
            releaseVisibilityTexture(frontend);
            return false;
        }
    }
    ID3D11ShaderResourceView *unboundView = nullptr;
    frontend->context->PSSetShaderResources(1, 1, &unboundView);
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(frontend->context->Map(
            frontend->visibilityTexture,
            0,
            D3D11_MAP_WRITE_DISCARD,
            0,
            &mapped
        ))) {
        return false;
    }
    for (int32_t z = 0; z < kMapGridSize; ++z) {
        auto *row = static_cast<uint8_t *>(mapped.pData) + static_cast<size_t>(z) * mapped.RowPitch;
        for (int32_t x = 0; x < kMapGridSize; ++x) {
            uint8_t value = frontend->visibility[static_cast<size_t>(z * kMapGridSize + x)];
            row[x] = value >= 2 ? 255 : (value == 1 ? 128 : 0);
        }
    }
    frontend->context->Unmap(frontend->visibilityTexture, 0);
    return true;
}

void buildTerrain(std::vector<Vertex> &terrain, bool textured) {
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
            if (textured) {
                color = {
                    0.82f + 0.025f * static_cast<float>(variant),
                    0.88f + 0.018f * static_cast<float>(variant),
                    0.76f,
                    1.0f
                };
            }
            Point3 first{static_cast<float>(x), -0.08f, static_cast<float>(z)};
            Point3 second{static_cast<float>(x + tileSize), -0.08f, static_cast<float>(z)};
            Point3 third{static_cast<float>(x + tileSize), -0.08f, static_cast<float>(z + tileSize)};
            Point3 fourth{static_cast<float>(x), -0.08f, static_cast<float>(z + tileSize)};
            constexpr float uv0 = 0.004f;
            constexpr float uv1 = 0.246f;
            terrain.push_back(vertex(first, up, color, uv0, uv0));
            terrain.push_back(vertex(third, up, color, uv1, uv1));
            terrain.push_back(vertex(second, up, color, uv1, uv0));
            terrain.push_back(vertex(first, up, color, uv0, uv0));
            terrain.push_back(vertex(fourth, up, color, uv0, uv1));
            terrain.push_back(vertex(third, up, color, uv1, uv1));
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
        bool wallSegment = building.constructionGroup >= 0 &&
            (building.kind == 5 || building.kind == 6);
        if (frontend->assets.buildingMesh(building.kind, wallSegment) == nullptr) {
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
        }
        if (building.selected != 0) {
            appendGroundRing(overlays, building.x, building.y, building.z, half * 1.5f, selection);
        }
    }
    for (const MRTSUnitVisual &unit : frontend->units) {
        if (unit.health <= 0) {
            continue;
        }
        float radius = unit.kind == 3 ? 1.35f : (unit.kind == 2 ? 1.12f : 0.92f);
        if (frontend->assets.unitMesh(unit.kind) == nullptr &&
            frontend->assets.animatedUnitMesh(unit.kind, 0) == nullptr) {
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
        }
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

void drawCachedVertices(
    MRTSFrontend *frontend,
    ID3D11Buffer *buffer,
    UINT vertexCount,
    D3D11_PRIMITIVE_TOPOLOGY topology
) {
    if (buffer == nullptr || vertexCount == 0) {
        return;
    }
    UINT stride = sizeof(Vertex);
    UINT offset = 0;
    frontend->context->IASetVertexBuffers(0, 1, &buffer, &stride, &offset);
    frontend->context->IASetPrimitiveTopology(topology);
    frontend->context->Draw(vertexCount, 0);
}

void updateSceneConstants(
    MRTSFrontend *frontend,
    DirectX::XMMATRIX model,
    Color tint,
    bool textured,
    float tintStrength,
    float animationBlend
) {
    using namespace DirectX;
    SceneConstants constants{};
    XMStoreFloat4x4(
        &constants.viewProjection,
        cameraViewProjection(frontend)
    );
    XMStoreFloat4x4(&constants.model, model);
    XMStoreFloat4x4(
        &constants.normalTransform,
        XMMatrixTranspose(XMMatrixInverse(nullptr, model))
    );
    constants.lightDirection = XMFLOAT4(-0.42f, 0.86f, -0.29f, 0);
    constants.tint = XMFLOAT4(tint.r, tint.g, tint.b, tint.a);
    bool fogEnabled = frontend->visibilityTextureView != nullptr && frontend->assets.sampler != nullptr;
    constants.material = XMFLOAT4(
        textured ? 1.0f : 0.0f,
        tintStrength,
        fogEnabled ? 1.0f : 0.0f,
        animationBlend
    );
    frontend->context->UpdateSubresource(frontend->constantBuffer, 0, nullptr, &constants, 0, 0);
    frontend->context->VSSetConstantBuffers(0, 1, &frontend->constantBuffer);
    frontend->context->PSSetConstantBuffers(0, 1, &frontend->constantBuffer);
}

void bindTexture(MRTSFrontend *frontend, ID3D11ShaderResourceView *texture) {
    ID3D11ShaderResourceView *view = texture != nullptr ? texture : frontend->assets.whiteTexture;
    frontend->context->PSSetShaderResources(0, 1, &view);
    frontend->context->PSSetShaderResources(1, 1, &frontend->visibilityTextureView);
    frontend->context->PSSetSamplers(0, 1, &frontend->assets.sampler);
}

void prepareDraw(
    MRTSFrontend *frontend,
    DirectX::XMMATRIX model,
    Color tint,
    ID3D11ShaderResourceView *texture,
    float tintStrength,
    float animationBlend = -1.0f
) {
    bool textured = texture != nullptr && frontend->assets.sampler != nullptr;
    bindTexture(frontend, textured ? texture : nullptr);
    updateSceneConstants(frontend, model, tint, textured, tintStrength, animationBlend);
}

void drawAssetMesh(
    MRTSFrontend *frontend,
    const MRTSAssetMesh *mesh,
    DirectX::XMMATRIX model,
    Color tint,
    ID3D11ShaderResourceView *texture,
    float tintStrength
) {
    if (mesh == nullptr || !mesh->available()) {
        return;
    }
    frontend->context->IASetInputLayout(frontend->inputLayout);
    frontend->context->VSSetShader(frontend->vertexShader, nullptr, 0);
    prepareDraw(frontend, model, tint, texture, tintStrength);
    UINT stride = sizeof(Vertex);
    UINT offset = 0;
    frontend->context->IASetVertexBuffers(0, 1, &mesh->vertexBuffer, &stride, &offset);
    frontend->context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    frontend->context->Draw(mesh->vertexCount, 0);
}

const char *unitAnimationName(int32_t animation) {
    static const char *names[] = {
        "idle", "move", "attack", "defend", "build",
        "berries", "mine", "farm", "livestock", "woodcut"
    };
    return animation >= 0 && animation < static_cast<int32_t>(sizeof(names) / sizeof(names[0]))
        ? names[animation] : names[0];
}

const MRTSUnitAnimationClip *findUnitAnimationClip(
    const MRTSAnimatedUnitMesh &mesh,
    const char *name
) {
    auto match = std::find_if(mesh.clips.begin(), mesh.clips.end(), [&](const auto &clip) {
        return clip.name == name;
    });
    if (match != mesh.clips.end()) {
        return &*match;
    }
    match = std::find_if(mesh.clips.begin(), mesh.clips.end(), [](const auto &clip) {
        return clip.name == "idle";
    });
    return match != mesh.clips.end() ? &*match : &mesh.clips.front();
}

int32_t unitLOD(const MRTSFrontend *frontend, const MRTSUnitVisual &unit) {
    if (unit.selected != 0) {
        return 0;
    }
    float unitHeight = unit.kind == 3 ? 3.8f : (unit.kind == 2 ? 3.2f : 2.8f);
    float projectedPixels = unitHeight * static_cast<float>(frontend->height) /
        std::max(frontend->cameraSpan, 1.0f);
    if (projectedPixels >= 110.0f) {
        return 0;
    }
    return projectedPixels >= 45.0f ? 1 : 2;
}

void drawAnimatedUnit(
    MRTSFrontend *frontend,
    const MRTSAnimatedUnitMesh *mesh,
    const MRTSUnitVisual &unit,
    DirectX::XMMATRIX model,
    Color tint
) {
    if (mesh == nullptr || !mesh->available() || frontend->animatedVertexShader == nullptr ||
        frontend->animatedInputLayout == nullptr) {
        return;
    }
    const MRTSUnitAnimationClip *clip = findUnitAnimationClip(
        *mesh, unitAnimationName(unit.animation)
    );
    double phase = static_cast<double>((unit.unitID * 37) % 97) / 97.0;
    double frameTime = (static_cast<double>(GetTickCount64()) / 1000.0 + phase) * clip->fps;
    double localFrame = std::fmod(frameTime, static_cast<double>(clip->frameCount));
    uint32_t frameA = clip->firstFrame + static_cast<uint32_t>(localFrame);
    uint32_t frameB = clip->firstFrame +
        (static_cast<uint32_t>(localFrame) + 1) % clip->frameCount;
    float blend = static_cast<float>(localFrame - std::floor(localFrame));

    prepareDraw(frontend, model, tint, frontend->assets.unitTexture, 0.92f, blend);
    frontend->context->IASetInputLayout(frontend->animatedInputLayout);
    frontend->context->VSSetShader(frontend->animatedVertexShader, nullptr, 0);
    ID3D11Buffer *buffers[] = {mesh->vertexBuffer, mesh->vertexBuffer};
    UINT strides[] = {sizeof(Vertex), sizeof(Vertex)};
    UINT frameStride = mesh->vertexCount * sizeof(Vertex);
    UINT offsets[] = {frameA * frameStride, frameB * frameStride};
    frontend->context->IASetVertexBuffers(0, 2, buffers, strides, offsets);
    frontend->context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    frontend->context->Draw(mesh->vertexCount, 0);
}

void drawAssetScene(MRTSFrontend *frontend) {
    using namespace DirectX;
    for (const MRTSBuildingVisual &building : frontend->buildings) {
        if (building.health <= 0) {
            continue;
        }
        bool wallSegment = building.constructionGroup >= 0 &&
            (building.kind == 5 || building.kind == 6);
        const MRTSAssetMesh *mesh = frontend->assets.buildingMesh(building.kind, wallSegment);
        if (mesh == nullptr) {
            continue;
        }
        float progress = clampFloat(building.constructionProgress, 0.0f, 1.0f);
        float heightScale = 0.16f + progress * 0.84f;
        XMMATRIX model = XMMatrixScaling(1, heightScale, 1) *
            XMMatrixRotationY(building.rotationY) *
            XMMatrixTranslation(building.x, building.y, building.z);
        Color tint = factionColor(building.faction, building.enemy != 0, building.health);
        tint.a = 0.68f + progress * 0.32f;
        drawAssetMesh(frontend, mesh, model, tint, frontend->assets.buildingTexture, 0.34f);
    }
    for (const MRTSUnitVisual &unit : frontend->units) {
        if (unit.health <= 0) {
            continue;
        }
        int32_t lod = unitLOD(frontend, unit);
        const MRTSAnimatedUnitMesh *animatedMesh = frontend->assets.animatedUnitMesh(unit.kind, lod);
        if (animatedMesh == nullptr && lod != 0) {
            animatedMesh = frontend->assets.animatedUnitMesh(unit.kind, 0);
        }
        XMMATRIX model = XMMatrixRotationY(-unit.facing) *
            XMMatrixTranslation(unit.x, unit.y, unit.z);
        Color tint = factionColor(unit.faction, unit.enemy != 0, unit.health);
        if (animatedMesh != nullptr) {
            drawAnimatedUnit(frontend, animatedMesh, unit, model, tint);
        } else {
            drawAssetMesh(
                frontend, frontend->assets.unitMesh(unit.kind), model, tint,
                frontend->assets.unitTexture, 0.40f
            );
        }
    }
    frontend->context->IASetInputLayout(frontend->inputLayout);
    frontend->context->VSSetShader(frontend->vertexShader, nullptr, 0);
}

void releaseGraphics(MRTSFrontend *frontend) {
    if (frontend->context != nullptr) {
        frontend->context->ClearState();
    }
    frontend->assets.release();
    releaseVisibilityTexture(frontend);
    releaseCOM(frontend->mapWaterBuffer);
    releaseCOM(frontend->mapTerrainBuffer);
    releaseCOM(frontend->rasterizerState);
    releaseCOM(frontend->depthState);
    releaseCOM(frontend->blendState);
    releaseCOM(frontend->constantBuffer);
    releaseCOM(frontend->vertexBuffer);
    releaseCOM(frontend->animatedInputLayout);
    releaseCOM(frontend->inputLayout);
    releaseCOM(frontend->pixelShader);
    releaseCOM(frontend->animatedVertexShader);
    releaseCOM(frontend->vertexShader);
    releaseRenderTarget(frontend);
    releaseDevice(frontend);
}

void releaseApplicationIcons(MRTSFrontend *frontend) {
    if (frontend->applicationIconLarge != nullptr) {
        DestroyIcon(frontend->applicationIconLarge);
        frontend->applicationIconLarge = nullptr;
    }
    if (frontend->applicationIconSmall != nullptr) {
        DestroyIcon(frontend->applicationIconSmall);
        frontend->applicationIconSmall = nullptr;
    }
    if (frontend->diplomacyEnvoys != nullptr) {
        DeleteObject(frontend->diplomacyEnvoys);
        frontend->diplomacyEnvoys = nullptr;
    }
    if (frontend->diplomacyResourceIcons != nullptr) {
        DeleteObject(frontend->diplomacyResourceIcons);
        frontend->diplomacyResourceIcons = nullptr;
    }
}

} // namespace

extern "C" MRTSFrontend *mrts_frontend_create(int32_t width, int32_t height, const char *titleUTF8) {
    auto *frontend = new MRTSFrontend();
    if (!createWindow(frontend, width, height, titleUTF8) || !createGraphics(frontend)) {
        releaseGraphics(frontend);
        if (frontend->window != nullptr) {
            DestroyWindow(frontend->window);
        }
        releaseApplicationIcons(frontend);
        releaseControls(frontend);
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
    releaseApplicationIcons(frontend);
    releaseControls(frontend);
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
        bool globalGameKey = frontend->screen == MRTS_SCREEN_GAME &&
            message.message == WM_KEYDOWN &&
            (message.wParam == VK_ESCAPE || message.wParam == 'T');
        if (globalGameKey && message.hwnd != frontend->window) {
            handleKeyDown(frontend, message.wParam, message.lParam);
            continue;
        }
        if ((frontend->screen == MRTS_SCREEN_MENU || frontend->screen == MRTS_SCREEN_MATCH_END) &&
            IsDialogMessageW(frontend->window, &message) != FALSE) {
            continue;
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

extern "C" void mrts_frontend_set_screen(MRTSFrontend *frontend, int32_t screen) {
    if (frontend == nullptr || screen < MRTS_SCREEN_MENU || screen > MRTS_SCREEN_MATCH_END) {
        return;
    }
    MRTSScreen nextScreen = static_cast<MRTSScreen>(screen);
    bool changed = frontend->screen != nextScreen;
    frontend->screen = nextScreen;
    if (nextScreen == MRTS_SCREEN_GAME) {
        resetCamera(frontend);
    } else {
        frontend->diplomacyVisible = false;
    }
    if (frontend->screen != MRTS_SCREEN_GAME && frontend->selecting) {
        frontend->selecting = false;
        if (GetCapture() == frontend->window) {
            ReleaseCapture();
        }
    }
    refreshControlVisibility(frontend);
    layoutControls(frontend);
    if (!changed || frontend->window == nullptr) {
        return;
    }
    if (frontend->screen == MRTS_SCREEN_MENU && frontend->factionCombo != nullptr) {
        SetFocus(frontend->factionCombo);
    } else if (frontend->screen == MRTS_SCREEN_MATCH_END && frontend->matchMenuButton != nullptr) {
        SetFocus(frontend->matchMenuButton);
    } else {
        SetFocus(frontend->window);
    }
}

extern "C" int32_t mrts_frontend_drain_events(
    MRTSFrontend *frontend,
    MRTSFrontendEvent *events,
    int32_t capacity
) {
    if (frontend == nullptr || events == nullptr || capacity <= 0) {
        return 0;
    }
    int32_t count = std::min<int32_t>(
        capacity,
        static_cast<int32_t>(std::min<size_t>(frontend->events.size(), INT32_MAX))
    );
    for (int32_t index = 0; index < count; ++index) {
        events[index] = frontend->events.front();
        frontend->events.pop_front();
    }
    return count;
}

extern "C" int32_t mrts_frontend_get_menu_settings(
    MRTSFrontend *frontend,
    MRTSMenuSettings *settings
) {
    if (frontend == nullptr || settings == nullptr) {
        return 0;
    }
    captureMenuSettings(frontend);
    std::memset(settings, 0, sizeof(*settings));
    settings->faction = frontend->menuFaction;
    settings->difficulty = frontend->menuDifficulty;
    settings->port = frontend->menuPort;
    size_t length = std::min<size_t>(frontend->menuHost.size(), sizeof(settings->hostUTF8) - 1);
    std::memcpy(settings->hostUTF8, frontend->menuHost.data(), length);
    settings->hostUTF8[length] = '\0';
    size_t roomLength = std::min<size_t>(frontend->menuRoom.size(), sizeof(settings->roomUTF8) - 1);
    std::memcpy(settings->roomUTF8, frontend->menuRoom.data(), roomLength);
    settings->roomUTF8[roomLength] = '\0';
    return 1;
}

extern "C" void mrts_frontend_set_hud(MRTSFrontend *frontend, const MRTSHUDState *hud) {
    if (frontend == nullptr) {
        return;
    }
    frontend->hudResources.fill(0);
    frontend->hudPopulation = 0;
    frontend->hudPopulationCap = 0;
    frontend->hudElapsedSeconds = 0;
    frontend->hudSelectedCount = 0;
    frontend->hudStatus.clear();
    frontend->hudNetwork.clear();
    frontend->hudSelection.clear();
    frontend->hudMessage.clear();
    frontend->technologyProgressPercent = -1;
    frontend->technologyName.clear();
    frontend->hudActions.clear();
    if (hud != nullptr) {
        for (size_t index = 0; index < frontend->hudResources.size(); ++index) {
            frontend->hudResources[index] = std::max<int32_t>(0, hud->resources[index]);
        }
        frontend->hudPopulation = std::max<int32_t>(0, hud->population);
        frontend->hudPopulationCap = std::max<int32_t>(0, hud->populationCap);
        frontend->hudElapsedSeconds = std::max<int32_t>(0, hud->elapsedSeconds);
        frontend->hudSelectedCount = std::max<int32_t>(0, hud->selectedCount);
        frontend->hudStatus = wideText(hud->statusUTF8, L"", 1024);
        frontend->hudNetwork = wideText(hud->networkUTF8, L"", 1024);
        frontend->hudSelection = wideText(hud->selectionUTF8, L"", 1024);
        frontend->hudMessage = wideText(hud->messageUTF8, L"", 1024);
        frontend->technologyProgressPercent = std::max<int32_t>(
            -1, std::min<int32_t>(100, hud->technologyProgressPercent)
        );
        frontend->technologyName = wideText(hud->technologyNameUTF8, L"", 256);
        int32_t actionCount = hud->actions == nullptr ? 0 :
            std::max<int32_t>(0, std::min<int32_t>(kMaximumHUDActions, hud->actionCount));
        frontend->hudActions.reserve(static_cast<size_t>(actionCount));
        for (int32_t index = 0; index < actionCount; ++index) {
            const MRTSHUDAction &source = hud->actions[index];
            HUDActionsCopy action;
            action.actionID = source.actionID;
            action.argument = source.argument;
            action.enabled = source.enabled != 0;
            action.label = wideText(source.labelUTF8, L"", 128);
            frontend->hudActions.push_back(std::move(action));
        }
    }
    refreshHUDText(frontend);
    refreshHUDButtons(frontend);
    refreshControlVisibility(frontend);
    if (frontend->technologyProgress != nullptr) {
        InvalidateRect(frontend->technologyProgress, nullptr, FALSE);
    }
}

extern "C" void mrts_frontend_set_diplomacy(
    MRTSFrontend *frontend,
    const MRTSDiplomacyState *diplomacy
) {
    if (frontend == nullptr) {
        return;
    }
    frontend->marketAvailable = diplomacy != nullptr && diplomacy->marketAvailable != 0;
    frontend->diplomacyReceiveRatePercent = diplomacy == nullptr ? 80 :
        std::max<int32_t>(1, std::min<int32_t>(100, diplomacy->receiveRatePercent));
    frontend->diplomacyRelations = {0, 2, 2, 2};
    frontend->diplomacyPartnerResources.fill(0);
    frontend->diplomacyMapKnowledge.fill(0);
    frontend->diplomacyIncomingTributes.fill(0);
    frontend->diplomacyOutgoingTributes.fill(0);
    frontend->diplomacyMessage = L"Costruisci un Mercato e stringi un'alleanza per commerciare.";
    if (diplomacy != nullptr) {
        for (size_t index = 0; index < frontend->diplomacyRelations.size(); ++index) {
            frontend->diplomacyRelations[index] =
                std::max<int32_t>(0, std::min<int32_t>(2, diplomacy->relations[index]));
        }
        for (size_t index = 0; index < frontend->diplomacyPartnerResources.size(); ++index) {
            frontend->diplomacyPartnerResources[index] =
                std::max<int32_t>(0, diplomacy->partnerResources[index]);
        }
        for (size_t index = 0; index < frontend->diplomacyMapKnowledge.size(); ++index) {
            frontend->diplomacyMapKnowledge[index] = diplomacy->mapKnowledge[index] != 0 ? 1 : 0;
        }
        for (size_t index = 0; index < frontend->diplomacyIncomingTributes.size(); ++index) {
            frontend->diplomacyIncomingTributes[index] = diplomacy->incomingTributes[index];
            frontend->diplomacyOutgoingTributes[index] = diplomacy->outgoingTributes[index];
        }
        frontend->diplomacyMessage = wideText(
            diplomacy->messageUTF8,
            L"Scegli un interlocutore e prepara i termini dell'accordo.",
            1024
        );
    }
    if (frontend->diplomacyPanel != nullptr) {
        InvalidateRect(frontend->diplomacyPanel, nullptr, FALSE);
    }
}

extern "C" void mrts_frontend_set_map(
    MRTSFrontend *frontend,
    const int8_t *heights,
    const uint8_t *water,
    int32_t width,
    int32_t height
) {
    if (frontend == nullptr) {
        return;
    }
    if (heights == nullptr || water == nullptr || width != kMapGridSize || height != kMapGridSize) {
        frontend->terrainHeights.clear();
        frontend->terrainWater.clear();
        releaseCOM(frontend->mapTerrainBuffer);
        releaseCOM(frontend->mapWaterBuffer);
        frontend->mapTerrainVertexCount = 0;
        frontend->mapWaterVertexCount = 0;
        invalidateMinimap(frontend, true);
        return;
    }
    std::vector<int8_t> nextHeights(heights, heights + kMapCellCount);
    std::vector<uint8_t> nextWater(water, water + kMapCellCount);
    for (uint8_t &value : nextWater) {
        value = value == 0 ? 0 : 1;
    }
    if (nextHeights == frontend->terrainHeights && nextWater == frontend->terrainWater) {
        return;
    }
    frontend->terrainHeights = std::move(nextHeights);
    frontend->terrainWater = std::move(nextWater);
    rebuildMapGeometry(frontend);
    invalidateMinimap(frontend, true);
}

extern "C" void mrts_frontend_set_visibility(
    MRTSFrontend *frontend,
    const uint8_t *visibility,
    int32_t width,
    int32_t height
) {
    if (frontend == nullptr) {
        return;
    }
    if (visibility == nullptr || width != kMapGridSize || height != kMapGridSize) {
        if (frontend->visibility.empty() && frontend->visibilityTextureView == nullptr) {
            return;
        }
        frontend->visibility.clear();
        releaseVisibilityTexture(frontend);
        invalidateMinimap(frontend, true);
        return;
    }
    std::vector<uint8_t> next(visibility, visibility + kMapCellCount);
    for (uint8_t &value : next) {
        value = std::min<uint8_t>(2, value);
    }
    if (next == frontend->visibility) {
        return;
    }
    frontend->visibility = std::move(next);
    if (!uploadVisibilityTexture(frontend)) {
        releaseVisibilityTexture(frontend);
    }
    invalidateMinimap(frontend, true);
}

extern "C" int32_t mrts_frontend_project_world(
    MRTSFrontend *frontend,
    float worldX,
    float worldY,
    float worldZ,
    float *screenX,
    float *screenY
) {
    if (frontend == nullptr || screenX == nullptr || screenY == nullptr) {
        return 0;
    }
    float projectedX = 0;
    float projectedY = 0;
    if (!worldToScreen(frontend, worldX, worldY, worldZ, projectedX, projectedY)) {
        *screenX = 0;
        *screenY = 0;
        return 0;
    }
    *screenX = projectedX;
    *screenY = projectedY;
    return 1;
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
    invalidateMinimap(frontend);
}

extern "C" int32_t mrts_frontend_animated_unit_mesh_count(MRTSFrontend *frontend) {
    if (frontend == nullptr) {
        return 0;
    }
    int32_t count = 0;
    for (int32_t lod = 0; lod < MRTSWindowsAssets::unitLODCount; ++lod) {
        for (int32_t kind = 0; kind < MRTSWindowsAssets::unitMeshCount; ++kind) {
            if (frontend->assets.animatedUnitMesh(kind, lod) != nullptr) {
                ++count;
            }
        }
    }
    return count;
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
    float blendFactor[] = {0, 0, 0, 0};
    frontend->context->OMSetBlendState(frontend->blendState, blendFactor, 0xffffffff);

    std::vector<Vertex> terrain;
    std::vector<Vertex> grid;
    std::vector<Vertex> triangles;
    std::vector<Vertex> overlays;
    bool hasMapTerrain = frontend->mapTerrainBuffer != nullptr && frontend->mapTerrainVertexCount > 0;
    if (!hasMapTerrain) {
        terrain.reserve(1536);
        grid.reserve(80);
    }
    triangles.reserve(
        frontend->units.size() * 48 +
        frontend->buildings.size() * 42 +
        frontend->resources.size() * 54
    );
    overlays.reserve(frontend->units.size() * 48 + frontend->buildings.size() * 48);
    bool terrainTextured = frontend->assets.terrainTexture != nullptr && frontend->assets.sampler != nullptr;
    if (!hasMapTerrain) {
        buildTerrain(terrain, terrainTextured);
        buildGrid(grid);
    }
    buildScene(frontend, triangles, overlays);
    Color neutral{1, 1, 1, 1};
    DirectX::XMMATRIX identity = DirectX::XMMatrixIdentity();
    prepareDraw(frontend, identity, neutral, terrainTextured ? frontend->assets.terrainTexture : nullptr, 0);
    if (hasMapTerrain) {
        drawCachedVertices(
            frontend,
            frontend->mapTerrainBuffer,
            frontend->mapTerrainVertexCount,
            D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST
        );
    } else {
        drawVertices(frontend, terrain, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    }
    prepareDraw(frontend, identity, neutral, nullptr, 0);
    if (hasMapTerrain) {
        drawCachedVertices(
            frontend,
            frontend->mapWaterBuffer,
            frontend->mapWaterVertexCount,
            D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST
        );
    } else {
        drawVertices(frontend, grid, D3D11_PRIMITIVE_TOPOLOGY_LINELIST);
    }
    drawVertices(frontend, triangles, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    drawAssetScene(frontend);
    prepareDraw(frontend, identity, neutral, nullptr, 0);
    drawVertices(frontend, overlays, D3D11_PRIMITIVE_TOPOLOGY_LINELIST);
    HRESULT presentResult = frontend->swapChain->Present(1, 0);
    if (FAILED(presentResult)) {
        frontend->quitRequested = true;
    } else {
        drawSelectionFeedback(frontend);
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

extern "C" void mrts_frontend_set_screen(MRTSFrontend *, int32_t) {}

extern "C" int32_t mrts_frontend_drain_events(
    MRTSFrontend *,
    MRTSFrontendEvent *,
    int32_t
) {
    return 0;
}

extern "C" int32_t mrts_frontend_get_menu_settings(
    MRTSFrontend *,
    MRTSMenuSettings *settings
) {
    if (settings != nullptr) {
        std::memset(settings, 0, sizeof(*settings));
    }
    return 0;
}

extern "C" void mrts_frontend_set_hud(MRTSFrontend *, const MRTSHUDState *) {}

extern "C" void mrts_frontend_set_diplomacy(MRTSFrontend *, const MRTSDiplomacyState *) {}

extern "C" void mrts_frontend_set_map(
    MRTSFrontend *,
    const int8_t *,
    const uint8_t *,
    int32_t,
    int32_t
) {}

extern "C" void mrts_frontend_set_visibility(
    MRTSFrontend *,
    const uint8_t *,
    int32_t,
    int32_t
) {}

extern "C" int32_t mrts_frontend_project_world(
    MRTSFrontend *,
    float,
    float,
    float,
    float *screenX,
    float *screenY
) {
    if (screenX != nullptr) {
        *screenX = 0;
    }
    if (screenY != nullptr) {
        *screenY = 0;
    }
    return 0;
}

extern "C" void mrts_frontend_set_scene(
    MRTSFrontend *,
    const MRTSUnitVisual *,
    int32_t,
    const MRTSBuildingVisual *,
    int32_t,
    const MRTSResourceVisual *,
    int32_t
) {}

extern "C" int32_t mrts_frontend_animated_unit_mesh_count(MRTSFrontend *) {
    return 0;
}

extern "C" void mrts_frontend_render(MRTSFrontend *) {}

#endif
