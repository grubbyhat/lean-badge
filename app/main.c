// Joins the Lean program (badge_lean.c, made from Badge.lean) to the badge:
// draws the text Lean returns and hands it the buttons. No decisions here.
#include <lean/lean.h>
#include <stdio.h>
#include <string.h>

#include "badge.h"

extern lean_object *initialize_Badge(uint8_t builtin);
extern lean_object *lean_badge_start(lean_object *unit);
extern lean_object *lean_badge_step(lean_object *state, uint32_t key);
extern lean_object *lean_badge_title(lean_object *state);
extern lean_object *lean_badge_body(lean_object *state);
extern lean_object *lean_badge_selftest(lean_object *unit);
extern size_t rt_live_objects(void);

#define LINES 6
static lean_object *state;
static ui_obj title_label, line_label[LINES], time_label;

static void draw(void)
{
    lean_inc(state);
    lean_object *title = lean_badge_title(state);
    ui_label_text(title_label, lean_string_cstr(title));
    lean_dec(title);

    lean_inc(state);
    lean_object *body = lean_badge_body(state);
    const char *p = lean_string_cstr(body);
    for (int i = 0; i < LINES; i++) {
        char line[64];
        size_t n = strcspn(p, "\n");
        size_t k = n < sizeof line - 1 ? n : sizeof line - 1;
        memcpy(line, p, k);
        line[k] = 0;
        ui_label_text(line_label[i], line);
        p += n;
        if (*p) {
            p++;
        }
    }
    lean_dec(body);
}

void on_start(void)
{
    ui_label_opts big = {.size = 32, .color = COL_GREEN, .w = UI_W, .align = UI_CENTER};
    ui_label_opts text = {.size = 14, .color = COL_TEXT, .w = UI_W, .align = UI_CENTER};
    ui_label_opts dim = {.size = 14, .color = COL_DIM, .w = UI_W, .align = UI_CENTER};
    title_label = ui_label(0, 20, "", &big);
    for (int i = 0; i < LINES; i++) {
        line_label[i] = ui_label(0, 72 + 18 * i, "", &text);
    }
    time_label = ui_label(0, 180, "", &dim);
    ui_hint("LEFT/RIGHT page   SELECT hash   CANCEL exit");

    lean_object *res = initialize_Badge(1);
    if (!lean_io_result_is_ok(res)) {
        ui_label_text(title_label, "Lean did not start");
        return;
    }
    lean_dec_ref(res);
    lean_object *check = lean_badge_selftest(lean_box(0));
    printf("lean selftest %s\n", strcmp(lean_string_cstr(check),
        "ba7816bf8f01cfea414140de5dae2223\nb00361a396177a9cb410ff61f20015ad") ? "WRONG" : "ok");
    lean_dec(check);
    state = lean_badge_start(lean_box(0));
    draw();
    printf("lean started, %u objects\n", (unsigned)rt_live_objects());
}

int32_t on_key(int32_t key, int32_t repeat)
{
    if (key == KEY_BACK || !state) {
        return 0; // CANCEL exits
    }
    if (repeat) {
        return 1;
    }
    uint32_t t0 = sys_millis();
    state = lean_badge_step(state, (uint32_t)key);
    uint32_t took = sys_millis() - t0;
    draw();
    char text[40] = "";
    if (key == KEY_SELECT) {
        snprintf(text, sizeof text, "Lean took %u ms", (unsigned)took);
    }
    ui_label_text(time_label, text);
    printf("key %d: %u ms, %u objects\n", (int)key, (unsigned)took, (unsigned)rt_live_objects());
    return 1;
}
