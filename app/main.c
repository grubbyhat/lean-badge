// Joins the Lean program (lean/*.lean, turned into C) to the badge: draws the
// text Lean returns, hands it the buttons, and gives it time to sign. No
// decisions here.
#include <lean/lean.h>
#include <stdio.h>
#include <string.h>

#include "badge.h"

extern lean_object *initialize_Badge(uint8_t builtin);
extern lean_object *lean_badge_start(lean_object *unit);
extern lean_object *lean_badge_press(lean_object *state, uint32_t key);
extern lean_object *lean_badge_work(lean_object *state);
extern uint8_t lean_badge_busy(lean_object *state);
extern lean_object *lean_badge_report(lean_object *state);
extern lean_object *lean_badge_title(lean_object *state);
extern lean_object *lean_badge_body(lean_object *state);
extern lean_object *lean_badge_selftest(lean_object *unit);
extern size_t rt_live_objects(void);

#define LINES 6
static lean_object *state;
static ui_obj title_label, line_label[LINES], time_label;
static uint32_t sign_start, sign_work, slowest, slowest_at, steps, drawn; // ms: when signing began, time Lean
                                                      // spent, its longest step, last redraw
static int signing;

static int busy(void)
{
    lean_inc(state);
    return lean_badge_busy(state);
}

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
    ui_hint("LEFT/RIGHT page   SELECT go   CANCEL exit");

    uint32_t t0 = sys_millis();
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
    printf("lean started in %u ms, %u objects\n", (unsigned)(sys_millis() - t0), (unsigned)rt_live_objects());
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
    state = lean_badge_press(state, (uint32_t)key);
    uint32_t took = sys_millis() - t0;
    draw();
    char text[40] = "";
    if (busy() && !signing) {
        signing = 1;
        sign_start = t0;
        sign_work = took;
        slowest = steps = 0;
    } else if (key == KEY_SELECT && !signing) {
        snprintf(text, sizeof text, "Lean took %u ms", (unsigned)took);
    }
    ui_label_text(time_label, text);
    printf("key %d: %u ms, %u objects\n", (int)key, (unsigned)took, (unsigned)rt_live_objects());
    return 1;
}

// Lean signs in short steps; this gives it up to 120 ms of them, then lets the
// badge breathe (one call may run 2,000,000 instructions, about 0.45 s).
void on_tick(int32_t ms)
{
    (void)ms;
    if (!signing) {
        return;
    }
    uint32_t t0 = sys_millis(), t = t0;
    do {
        uint32_t before = t;
        state = lean_badge_work(state);
        t = sys_millis();
        steps++;
        if (t - before > slowest) {
            slowest = t - before;
            slowest_at = steps;
        }
    } while (t - t0 < 120 && busy());
    sign_work += t - t0;
    if (!busy()) {
        signing = 0;
        char text[64];
        uint32_t wall = t - sign_start;
        snprintf(text, sizeof text, "Lean took %u.%u s", (unsigned)(wall / 1000), (unsigned)(wall % 1000 / 100));
        ui_label_text(time_label, text);
        lean_inc(state);
        lean_object *report = lean_badge_report(state);
        printf("signed %s\nsigned: %u ms, slowest step %u ms (%u of %u), %u ms of it Lean, %u objects\n", lean_string_cstr(report),
               (unsigned)wall, (unsigned)slowest, (unsigned)slowest_at, (unsigned)steps, (unsigned)sign_work, (unsigned)rt_live_objects());
        lean_dec(report);
    } else if (t - drawn < 250) {
        return;
    }
    drawn = t;
    draw();
}
