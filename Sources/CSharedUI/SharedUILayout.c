#include "SharedUILayout.h"

static MRTSUIRect rect(float x, float y, float width, float height) {
    MRTSUIRect value = {x, y, width, height};
    return value;
}

static float minimum(float a, float b) {
    return a < b ? a : b;
}

static float maximum(float a, float b) {
    return a > b ? a : b;
}

static float game_width(int32_t width) {
    return maximum(640, (float)width);
}

static float game_height(int32_t height) {
    return maximum(480, (float)height);
}

MRTSUIRect mrts_ui_game_resource_bar(int32_t width, int32_t height) {
    (void)height;
    return rect(14, 14, maximum(220, game_width(width) - 226), 54);
}

MRTSUIRect mrts_ui_game_minimap(int32_t width, int32_t height) {
    (void)height;
    return rect(game_width(width) - 198, 14, 184, 184);
}

MRTSUIRect mrts_ui_game_bottom_panel(int32_t width, int32_t height) {
    return rect(14, game_height(height) - 234, game_width(width) - 28, 220);
}

MRTSUIRect mrts_ui_game_status_line(int32_t width, int32_t height) {
    MRTSUIRect panel = mrts_ui_game_bottom_panel(width, height);
    float innerWidth = panel.width - 24;
    float commandWidth = minimum(188, innerWidth * 0.30f);
    return rect(panel.x + 12, panel.y + 32, innerWidth - commandWidth - 10, 30);
}

MRTSUIRect mrts_ui_game_diplomacy_button(int32_t width, int32_t height) {
    (void)height;
    return rect(game_width(width) - 198, 204, 184, 30);
}

MRTSUIRect mrts_ui_game_technology_progress(int32_t width, int32_t height) {
    MRTSUIRect status = mrts_ui_game_status_line(width, height);
    return rect(status.x, status.y + 36, minimum(520, status.width), 26);
}

MRTSUIRect mrts_ui_game_selection_line(int32_t width, int32_t height) {
    return mrts_ui_game_status_line(width, height);
}

MRTSUIRect mrts_ui_game_action_button(int32_t width, int32_t height, int32_t index) {
    MRTSUIRect panel = mrts_ui_game_bottom_panel(width, height);
    float innerWidth = panel.width - 24;
    float commandWidth = minimum(188, innerWidth * 0.30f);
    float commandX = panel.x + panel.width - 12 - commandWidth;
    float commandY = panel.y + 32;
    float gap = 6;
    float buttonWidth = (commandWidth - gap * 3) / 4;
    float buttonHeight = (176 - gap * 3) / 4;
    int32_t safeIndex = index < 0 ? 0 : (index >= MRTS_UI_HUD_ACTION_COUNT ? MRTS_UI_HUD_ACTION_COUNT - 1 : index);
    int32_t column = safeIndex % 4;
    int32_t row = safeIndex / 4;
    return rect(
        commandX + column * (buttonWidth + gap),
        commandY + row * (buttonHeight + gap),
        buttonWidth,
        buttonHeight
    );
}

MRTSUIRect mrts_ui_game_diplomacy_panel(int32_t width, int32_t height) {
    (void)height;
    return rect(game_width(width) - MRTS_UI_DIPLOMACY_WIDTH - 14, 208, MRTS_UI_DIPLOMACY_WIDTH, MRTS_UI_DIPLOMACY_HEIGHT);
}

MRTSUIRect mrts_ui_diplomacy_faction_card(int32_t row) {
    return rect(16, 116 + row * 91, 188, 82);
}

MRTSUIRect mrts_ui_diplomacy_relation_button(int32_t relation) {
    return rect(368 + relation * 112, 142, 104, 30);
}

MRTSUIRect mrts_ui_diplomacy_offer_resource(int32_t kind) {
    return rect(232 + kind * 58, 252, 52, 58);
}

MRTSUIRect mrts_ui_diplomacy_request_resource(int32_t kind) {
    return rect(502 + kind * 58, 252, 52, 58);
}

MRTSUIRect mrts_ui_diplomacy_offer_minus(void) {
    return rect(232, 330, 38, 34);
}

MRTSUIRect mrts_ui_diplomacy_offer_plus(void) {
    return rect(426, 330, 38, 34);
}

MRTSUIRect mrts_ui_diplomacy_request_minus(void) {
    return rect(502, 330, 38, 34);
}

MRTSUIRect mrts_ui_diplomacy_request_plus(void) {
    return rect(696, 330, 38, 34);
}

MRTSUIRect mrts_ui_diplomacy_offer_map(void) {
    return rect(232, 374, 112, 28);
}

MRTSUIRect mrts_ui_diplomacy_offer_tribute(void) {
    return rect(352, 374, 112, 28);
}

MRTSUIRect mrts_ui_diplomacy_request_map(void) {
    return rect(502, 374, 112, 28);
}

MRTSUIRect mrts_ui_diplomacy_request_tribute(void) {
    return rect(622, 374, 112, 28);
}

MRTSUIRect mrts_ui_diplomacy_execute_trade(void) {
    return rect(232, 414, 238, 36);
}

MRTSUIRect mrts_ui_diplomacy_execute_treaty(void) {
    return rect(496, 414, 238, 36);
}
