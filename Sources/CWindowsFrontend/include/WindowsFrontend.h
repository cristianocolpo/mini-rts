#ifndef MINI_RTS_WINDOWS_FRONTEND_H
#define MINI_RTS_WINDOWS_FRONTEND_H

#include <stdint.h>
#include "WindowsAudio.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MRTSFrontend MRTSFrontend;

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
    int32_t kind;
    int32_t faction;
    int32_t selected;
    int32_t enemy;
} MRTSUnitVisual;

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

// Returns 1 while the window should continue running, or 0 after close/ESC.
int32_t mrts_frontend_poll(MRTSFrontend *frontend, MRTSFrontendInput *input);
void mrts_frontend_set_title(MRTSFrontend *frontend, const char *titleUTF8);

void mrts_frontend_set_scene(
    MRTSFrontend *frontend,
    const MRTSUnitVisual *units,
    int32_t unitCount,
    const MRTSBuildingVisual *buildings,
    int32_t buildingCount,
    const MRTSResourceVisual *resources,
    int32_t resourceCount
);

void mrts_frontend_render(MRTSFrontend *frontend);

#ifdef __cplusplus
}
#endif

#endif
