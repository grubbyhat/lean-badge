// Standalone display for Recover.lean. No storage, key generation, RPC or wallet.
#include <lean/lean.h>
#include <stdio.h>
#include "badge.h"

typedef lean_object *obj;
extern obj initialize_Offline(uint8_t builtin);
extern obj shreds_start(uint32_t missing);
extern obj shreds_key(obj job, uint32_t key);
extern obj shreds_work(obj job);
extern uint32_t shreds_view(obj job);

static obj job;
static ui_obj grid, status, detail;
static unsigned last, started;
#define BLUE 0x386EE0u
#define GREEN 0x11AF80u
#define ACTIVE (1u << 24)
#define FAILED (2u << 24)

static void draw(void) {
    lean_inc(job);
    unsigned v = shreds_view(job);
    unsigned n = v & 255, done = (v >> 8) & 255, used = (v >> 16) & 255;
    if ((last & 65535) != (v & 65535)) {
        for (unsigned i = 0; i < 32; ++i) {
            unsigned color = i < 32-n ? BLUE : i < 32-n+done ? GREEN : 0xDAE0EC;
            ui_canvas_rect(grid, i%8*32, i/8*22, 28, 17, color);
        }
    }
    char a[64], b[64];
    const char *hint = "LEFT/RIGHT adjust   UP 25   SELECT run";
    if (v & FAILED) {
        snprintf(a, sizeof a, "Byte mismatch");
        snprintf(b, sizeof b, "Stopped at shred %u", 416+32-n+done);
        printf("shreds: mismatch\n");
    } else if (v & ACTIVE) {
        snprintf(a, sizeof a, "Lean is rebuilding %u of %u", done+1, n);
        snprintf(b, sizeof b, "%u / 32 inputs combined", used);
        hint = "CANCEL stop";
    } else if (n > 25) {
        snprintf(a, sizeof a, "26 missing");
        snprintf(b, sizeof b, "6 data + 25 recovery = 31. Need 32.");
        hint = "LEFT restore one   CANCEL exit";
    } else if (done == n) {
        snprintf(a, sizeof a, "%u %s restored", n, n==1 ? "shred" : "shreds");
        snprintf(b, sizeof b, "%u bytes match the recording", n*987);
        hint = "LEFT/RIGHT change   SELECT replay";
        if (last & ACTIVE)
            printf("shreds: verified %u pieces, %u bytes in %u ms\n", n, n*987, (unsigned)sys_millis()-started);
    } else {
        snprintf(a, sizeof a, "%u of 32 missing", n);
        snprintf(b, sizeof b, "%u data + %u recovery", 32-n, n);
    }
    ui_label_text(status, a);
    ui_label_color(status, done==n ? GREEN : BLUE);
    ui_label_text(detail, b);
    if ((v ^ last) & 0xFF00FFFFu) ui_hint(hint);
    last = v;
}

void on_start(void) {
    obj res = initialize_Offline(1);
    if (!lean_io_result_is_ok(res)) { badge_fail("Lean did not start"); return; }
    lean_dec_ref(res);
    ui_clear();
    ui_label_opts big = {.size=20, .color=BLUE, .w=UI_W, .align=UI_CENTER};
    ui_label_opts small = {.size=14, .color=COL_TEXT, .w=UI_W, .align=UI_CENTER};
    ui_obj title = ui_label(0,6,"Solana shred recovery",&big);
    ui_obj slot = ui_label(0,34,"Mainnet   /   Slot 474338900   /   Set 416",&small);
    badge_obj_free(&title);
    badge_obj_free(&slot);
    grid = ui_canvas(34,60,252,84,1,0);
    status = ui_label(0,151,"",&big);
    detail = ui_label(0,180,"",&small);
    job = shreds_start(5);
    draw();
}

int32_t on_key(int32_t key, int32_t repeat) {
    if (!job) return 0;
    if (repeat) return 1;
    if (key == KEY_BACK) {
        if (!(last & ACTIVE)) return 0;
        lean_dec(job);
        job = shreds_start(last & 255);
    } else {
        if (last & ACTIVE) return 1;
        started = sys_millis();
        job = shreds_key(job, (uint32_t)key);
    }
    draw();
    return 1;
}

void on_tick(int32_t ms) {
    (void)ms;
    if (!job || !(last & ACTIVE)) return;
    job = shreds_work(job);
    draw();
}
