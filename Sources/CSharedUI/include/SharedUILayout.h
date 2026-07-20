#ifndef MINI_RTS_SHARED_UI_LAYOUT_H
#define MINI_RTS_SHARED_UI_LAYOUT_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MRTSUIRect {
    float x;
    float y;
    float width;
    float height;
} MRTSUIRect;

enum {
    MRTS_UI_DIPLOMACY_WIDTH = 760,
    MRTS_UI_DIPLOMACY_HEIGHT = 540,
    MRTS_UI_HUD_ACTION_COUNT = 16
};

MRTSUIRect mrts_ui_game_resource_bar(int32_t width, int32_t height);
MRTSUIRect mrts_ui_game_minimap(int32_t width, int32_t height);
MRTSUIRect mrts_ui_game_bottom_panel(int32_t width, int32_t height);
MRTSUIRect mrts_ui_game_status_line(int32_t width, int32_t height);
MRTSUIRect mrts_ui_game_diplomacy_button(int32_t width, int32_t height);
MRTSUIRect mrts_ui_game_technology_progress(int32_t width, int32_t height);
MRTSUIRect mrts_ui_game_selection_line(int32_t width, int32_t height);
MRTSUIRect mrts_ui_game_action_button(int32_t width, int32_t height, int32_t index);
MRTSUIRect mrts_ui_game_diplomacy_panel(int32_t width, int32_t height);

MRTSUIRect mrts_ui_diplomacy_faction_card(int32_t row);
MRTSUIRect mrts_ui_diplomacy_relation_button(int32_t relation);
MRTSUIRect mrts_ui_diplomacy_offer_resource(int32_t kind);
MRTSUIRect mrts_ui_diplomacy_request_resource(int32_t kind);
MRTSUIRect mrts_ui_diplomacy_offer_minus(void);
MRTSUIRect mrts_ui_diplomacy_offer_plus(void);
MRTSUIRect mrts_ui_diplomacy_request_minus(void);
MRTSUIRect mrts_ui_diplomacy_request_plus(void);
MRTSUIRect mrts_ui_diplomacy_offer_map(void);
MRTSUIRect mrts_ui_diplomacy_offer_tribute(void);
MRTSUIRect mrts_ui_diplomacy_request_map(void);
MRTSUIRect mrts_ui_diplomacy_request_tribute(void);
MRTSUIRect mrts_ui_diplomacy_execute_trade(void);
MRTSUIRect mrts_ui_diplomacy_execute_treaty(void);

#ifdef __cplusplus
}
#endif

#endif
