#ifndef MINI_RTS_WINDOWS_FRONTEND_H
#define MINI_RTS_WINDOWS_FRONTEND_H

#include <stdint.h>
#include "WindowsAudio.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MRTSFrontend MRTSFrontend;

typedef enum MRTSScreen {
    MRTS_SCREEN_MENU = 0,
    MRTS_SCREEN_GAME = 1,
    MRTS_SCREEN_MATCH_END = 2
} MRTSScreen;

typedef enum MRTSFrontendEventKind {
    MRTS_EVENT_NONE = 0,
    MRTS_EVENT_MENU_ACTION = 1,
    MRTS_EVENT_HUD_ACTION = 2,
    MRTS_EVENT_SELECT_POINT = 3,
    MRTS_EVENT_SELECT_RECT = 4,
    MRTS_EVENT_WORLD_COMMAND = 5,
    MRTS_EVENT_ACTION_MODE = 6,
    MRTS_EVENT_ESCAPE = 7,
    MRTS_EVENT_QUIT = 8
} MRTSFrontendEventKind;

typedef enum MRTSFrontendActionID {
    MRTS_ACTION_NONE = 0,
    MRTS_ACTION_STOP = 1,
    MRTS_ACTION_HOLD = 2,
    MRTS_ACTION_ATTACK_MOVE = 3,
    MRTS_ACTION_PATROL = 4,
    MRTS_ACTION_UPGRADE = 5,
    MRTS_ACTION_CANCEL_QUEUE = 6,
    MRTS_ACTION_EJECT = 7,
    MRTS_ACTION_PRODUCE = 8,
    MRTS_ACTION_BUILD = 9,
    MRTS_ACTION_UNIT_UPGRADE = 10,
    MRTS_ACTION_DIPLOMACY_RELATION = 11,
    MRTS_ACTION_DIPLOMACY_TRADE = 12,
    MRTS_ACTION_DIPLOMACY_PROPOSAL = 13,
    MRTS_ACTION_CONTINUOUS_PRODUCTION = 14,
    MRTS_ACTION_TECHNOLOGY = 15,
    MRTS_ACTION_NEW_GAME = 1001,
    MRTS_ACTION_HOST_GAME = 1002,
    MRTS_ACTION_JOIN_GAME = 1003,
    MRTS_ACTION_QUIT_GAME = 1004,
    MRTS_ACTION_RETURN_TO_MENU = 1005,
    MRTS_ACTION_HOST_INTERNET = 1006,
    MRTS_ACTION_JOIN_INTERNET = 1007
} MRTSFrontendActionID;

typedef struct MRTSFrontendEvent {
    int32_t kind;
    int32_t actionID;
    int32_t argument;
    int32_t shiftDown;
    int32_t controlDown;
    int32_t altDown;
    float screenX0;
    float screenY0;
    float screenX1;
    float screenY1;
    float worldX;
    float worldZ;
    int32_t faction;
    int32_t relation;
    int32_t offerKind;
    int32_t offerAmount;
    int32_t requestKind;
    int32_t requestAmount;
    int32_t diplomacyFlags;
} MRTSFrontendEvent;

typedef struct MRTSMenuSettings {
    int32_t faction;
    int32_t difficulty;
    int32_t port;
    char hostUTF8[256];
    char roomUTF8[16];
} MRTSMenuSettings;

typedef struct MRTSHUDAction {
    int32_t actionID;
    int32_t argument;
    int32_t enabled;
    const char *labelUTF8;
} MRTSHUDAction;

typedef struct MRTSHUDState {
    int32_t resources[4];
    int32_t population;
    int32_t populationCap;
    int32_t elapsedSeconds;
    int32_t selectedCount;
    int32_t technologyProgressPercent;
    const char *statusUTF8;
    const char *networkUTF8;
    const char *selectionUTF8;
    const char *messageUTF8;
    const char *technologyNameUTF8;
    const MRTSHUDAction *actions;
    int32_t actionCount;
} MRTSHUDState;

typedef struct MRTSDiplomacyState {
    int32_t marketAvailable;
    int32_t receiveRatePercent;
    int32_t relations[4];
    int32_t partnerResources[16];
    int32_t mapKnowledge[4];
    int32_t incomingTributes[8];
    int32_t outgoingTributes[8];
    const char *messageUTF8;
} MRTSDiplomacyState;

typedef struct MRTSFrontendInput {
    int32_t quitRequested;
    int32_t leftPressed;
    int32_t rightPressed;
    int32_t escapePressed;
    int32_t stopPressed;
    int32_t holdPressed;
    int32_t productionKindPressed;
    int32_t buildKindPressed;
    int32_t upgradePressed;
    int32_t cancelQueuePressed;
    int32_t ejectPressed;
    int32_t shiftDown;
    float worldX;
    float worldZ;
} MRTSFrontendInput;

typedef struct MRTSUnitVisual {
    float x;
    float y;
    float z;
    float health;
    float facing;
    int32_t kind;
    int32_t faction;
    int32_t selected;
    int32_t enemy;
    int32_t animation;
    int32_t unitID;
} MRTSUnitVisual;

typedef enum MRTSUnitAnimation {
    MRTS_UNIT_ANIMATION_IDLE = 0,
    MRTS_UNIT_ANIMATION_MOVE = 1,
    MRTS_UNIT_ANIMATION_ATTACK = 2,
    MRTS_UNIT_ANIMATION_DEFEND = 3,
    MRTS_UNIT_ANIMATION_BUILD = 4,
    MRTS_UNIT_ANIMATION_BERRIES = 5,
    MRTS_UNIT_ANIMATION_MINE = 6,
    MRTS_UNIT_ANIMATION_FARM = 7,
    MRTS_UNIT_ANIMATION_LIVESTOCK = 8,
    MRTS_UNIT_ANIMATION_WOODCUT = 9
} MRTSUnitAnimation;

typedef struct MRTSBuildingVisual {
    float x;
    float y;
    float z;
    float health;
    float constructionProgress;
    float rotationY;
    int32_t kind;
    int32_t faction;
    int32_t level;
    int32_t selected;
    int32_t enemy;
    int32_t constructionGroup;
} MRTSBuildingVisual;

typedef struct MRTSResourceVisual {
    float x;
    float y;
    float z;
    int32_t amount;
    int32_t kind;
    int32_t style;
} MRTSResourceVisual;

MRTSFrontend *mrts_frontend_create(int32_t width, int32_t height, const char *titleUTF8);
void mrts_frontend_destroy(MRTSFrontend *frontend);

// Returns 1 while the window should continue running, or 0 after close.
int32_t mrts_frontend_poll(MRTSFrontend *frontend, MRTSFrontendInput *input);
void mrts_frontend_set_title(MRTSFrontend *frontend, const char *titleUTF8);

void mrts_frontend_set_screen(MRTSFrontend *frontend, int32_t screen);
int32_t mrts_frontend_drain_events(
    MRTSFrontend *frontend,
    MRTSFrontendEvent *events,
    int32_t capacity
);
int32_t mrts_frontend_get_menu_settings(MRTSFrontend *frontend, MRTSMenuSettings *settings);
void mrts_frontend_set_hud(MRTSFrontend *frontend, const MRTSHUDState *hud);
void mrts_frontend_set_diplomacy(
    MRTSFrontend *frontend,
    const MRTSDiplomacyState *diplomacy
);

// Copies the deterministic terrain map. Heights are signed terrain levels and
// water contains zero/non-zero values. Passing invalid data restores the
// procedural fallback terrain.
void mrts_frontend_set_map(
    MRTSFrontend *frontend,
    const int8_t *heights,
    const uint8_t *water,
    int32_t width,
    int32_t height
);

// Copies the authoritative visibility map (0 unseen, 1 explored, 2 visible).
// Passing invalid data disables fog rendering for compatibility with legacy
// snapshots.
void mrts_frontend_set_visibility(
    MRTSFrontend *frontend,
    const uint8_t *visibility,
    int32_t width,
    int32_t height
);

// Projects a world point to normalized client coordinates. Coordinates may be
// outside 0...1 when the point is beyond the viewport.
int32_t mrts_frontend_project_world(
    MRTSFrontend *frontend,
    float worldX,
    float worldY,
    float worldZ,
    float *screenX,
    float *screenY
);

void mrts_frontend_set_scene(
    MRTSFrontend *frontend,
    const MRTSUnitVisual *units,
    int32_t unitCount,
    const MRTSBuildingVisual *buildings,
    int32_t buildingCount,
    const MRTSResourceVisual *resources,
    int32_t resourceCount
);

// Returns the number of valid animated unit meshes loaded across all LODs.
int32_t mrts_frontend_animated_unit_mesh_count(MRTSFrontend *frontend);

void mrts_frontend_render(MRTSFrontend *frontend);

#ifdef __cplusplus
}
#endif

#endif
