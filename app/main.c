// Joins the Lean program (lean/*.lean, turned into C) to the badge: draws the
// text Lean returns, hands it the buttons, typing and Solana's answers, and
// gives it time to work. No decisions here.
#include <lean/lean.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "badge.h"

typedef lean_object *obj;
extern obj initialize_Badge(uint8_t builtin);
extern obj lean_badge_start(obj seed, obj saved, uint32_t mode);
extern uint8_t lean_badge_slow(obj state);
extern obj lean_badge_press(obj state, uint32_t key);
extern obj lean_badge_typed(obj state, obj text);
extern obj lean_badge_cancelled(obj state);
extern obj lean_badge_reply(obj state, uint32_t seq, uint32_t ok, obj text);
extern obj lean_badge_work(obj state);
extern uint8_t lean_badge_busy(obj state);
extern uint8_t lean_badge_is_home(obj state);
extern uint32_t lean_badge_seq(obj state);
extern obj lean_badge_kind(obj state);
extern obj lean_badge_params(obj state);
extern obj lean_badge_tx(obj state);
extern obj lean_badge_title(obj state);
extern obj lean_badge_body(obj state);
extern obj lean_badge_hint(obj state);
extern obj lean_badge_qr(obj state);
extern size_t rt_live_objects(void);

extern uint32_t lean_badge_layout(obj state);
extern uint32_t lean_badge_lights(obj state);
extern uint32_t lean_badge_steps(obj state);
extern obj lean_badge_trace(obj state);
extern uint32_t lean_badge_trace_at(obj state);

#define LINES 9
#define BLUE 0x386EE0u // Lean's own, from the logo on lean-lang.org
enum { PLAIN, OPENING, HOME, TRACE, QR, LIST, CODE, RECOVER, PROGRAMS, BLOCK_RUN, BLOCK_RESULT };
static obj state;
static ui_obj title_label, line_label[LINES], canvas;
static char shown_qr[128], kind[16];
static uint32_t asked, drawn, shown_layout = 99, canvas_done;
static int nlines;
static uint32_t source_mode;

#define ASK(f) (lean_inc(state), f(state))

static obj bytes(const void *p, size_t n)
{
    obj b = lean_alloc_sarray(1, n, n);
    memcpy(lean_sarray_cptr(b), p, n);
    return b;
}

// Solana's logo in Lean's blue, filled in row by row: three slanted bars, the
// middle one slanted the other way. h is a bar's height.
static void draw_logo(uint32_t rows, int h)
{
    for (; canvas_done < rows && canvas_done < (uint32_t)(3 * h); canvas_done++) {
        int bar = (int)canvas_done / h, r = (int)canvas_done % h;
        ui_canvas_rect(canvas, bar == 1 ? r : h - 1 - r, bar * (h + h / 2) + r, 5 * h, 1, BLUE);
    }
}

// The 64 steps, 8 to a column: a column is one light.
static void draw_steps(uint32_t upto)
{
    for (; canvas_done < upto; canvas_done++) {
        ui_canvas_rect(canvas, (int)(canvas_done / 8) * 11, 77 - (int)(canvas_done % 8) * 11, 9, 9, BLUE);
    }
}

// The menu canvas sits behind the native labels. A 2x grid keeps glyphs crisp.
static void menu_row(unsigned page, unsigned i, int active)
{
    static const uint8_t icons[10][8] = {
        {0x66,0x66,0,0x66,0x66,0,0x66,0x66}, // sets
        {0x3f,0x03,0x07,0x0d,0x18,0x30,0x60,0xc0},
        {0x3c,0x42,0x91,0x91,0x8d,0x81,0x42,0x3c},
        {0,0x40,0x20,0x10,0x20,0x40,0x1f,0},
        {0xe7,0xa5,0xe7,0,0xea,0xa5,0xec,0x03},
        {0x24,0x24,0xff,0x24,0x24,0xff,0x24,0x24},
        {0x3c,0x42,0x42,0xff,0xe7,0xe7,0xff,0xff},
        {0x70,0x88,0x88,0x78,0x0c,0x06,0x07,0x01},
        {0x77,0x77,0,0x57,0x57,0,0x77,0x77},
        {0x3c,0x42,0xa1,0xb1,0xb1,0xa1,0x42,0x3c}
    };
    int y=19+16*i;
    uint32_t bg=active ? 0x2257C9 : COL_BG, fg=active ? 0xFFFFFF : 0x7B98D8;
    ui_canvas_rect(canvas,0,y,150,15,bg);
    const uint8_t *glyph=icons[(page==PROGRAMS?5:0)+i];
    for(int r=0;r<8;r++){
        for(int x=0;x<8;){
            if(!(glyph[r] & (128>>x))){x++;continue;}
            int first=x++;
            while(x<8 && (glyph[r] & (128>>x)))x++;
            ui_canvas_rect(canvas,7+first,y+3+r,x-first,1,fg);
        }
    }
    if(active)for(int j=0;j<7;j++)ui_canvas_rect(canvas,139+3-abs(j-3),y+4+j,2,1,fg);
    ui_label_color(line_label[i],active ? 0xFFFFFF : COL_TEXT);
}

static void menu_build(uint32_t layout)
{
    canvas=ui_canvas(10,0,150,100,2,COL_BG);
    for(int bar=0;bar<3;bar++)for(int y=0;y<2;y++)
        ui_canvas_rect(canvas,6+(bar==1 ? y : 1-y),5+bar*3+y,11,1,BLUE);
    ui_label_opts head={.size=20,.color=COL_TEXT};
    ui_obj name=ui_label(54,6,layout==HOME?"Lean 4":"Programs",&head);
    badge_obj_free(&name);
    ui_label_opts sub={.size=14,.color=COL_DIM,.w=176,.align=UI_RIGHT};
    title_label=ui_label(124,10,"",&sub);
    ui_label_opts item={.size=20,.color=COL_TEXT,.w=230,.align=UI_LEFT};
    nlines=layout==PROGRAMS && source_mode!=2 ? 4 : 5;
    for(int i=0;i<nlines;i++)line_label[i]=ui_label(54,41+32*i,"",&item);
    canvas_done=99;
}

static void block_build(int result)
{
    ui_label_opts head={.size=20,.color=BLUE,.w=UI_W,.align=UI_CENTER};
    title_label=ui_label(0,4,"",&head);
    static const int progress_y[]={32,111,144,170};
    static const int result_y[]={34,60,98,122,146,170};
    nlines=result ? 6 : 4;
    for(int i=0;i<nlines;i++){
        ui_label_opts label={.size=i==1 ? 20 : 14,.color=COL_TEXT,.w=UI_W,.align=UI_CENTER};
        line_label[i]=ui_label(0,result ? result_y[i] : progress_y[i],"",&label);
    }
    if(!result)canvas=ui_canvas(21,56,278,48,1,0);
    canvas_done=0;
}

static void build(uint32_t layout, const char *q)
{
    ui_clear();
    if (title_label.ref) { // the old screen's handles
        badge_obj_free(&title_label);
        badge_obj_free(&canvas);
        for (int i = 0; i < nlines; i++) {
            badge_obj_free(&line_label[i]);
        }
    }
    if(layout==HOME || layout==PROGRAMS){menu_build(layout);return;}
    if(layout==BLOCK_RUN || layout==BLOCK_RESULT){block_build(layout==BLOCK_RESULT);return;}
    static const short title_y[] = {20, 150, 18, 26, 4, 10, 6, 6}, text_y[] = {72, 158, 68, 6, 164, 44, 34, 34};
    ui_label_opts big = {.size = layout >= TRACE ? 20 : 32, .color = BLUE, .w = UI_W, .align = UI_CENTER};
    ui_label_opts text = {.size = 14, .color = COL_TEXT, .w = UI_W, .align = UI_CENTER};
    title_label = ui_label(0, title_y[layout], "", &big);
    nlines = layout == RECOVER ? 3 : layout == TRACE ? 1 + 8 : layout == QR || layout == OPENING ? 2 : layout == LIST || layout == CODE ? 8 : 6;
    for (int i = 0; i < nlines; i++) {
        ui_label_opts mono = {.size = 12, .color = COL_DIM, .mono = 1};
        line_label[i] = layout == RECOVER ? ui_label(0, i == 0 ? 34 : i == 1 ? 151 : 180, "", i == 1 ? &big : &text)
             : layout == TRACE && i ? ui_label(16, 58 + 17 * (i - 1), "", &mono)
             : layout == CODE && i == 7  ? ui_label(0, 176, "", &big)
             : layout == CODE && i       ? ui_label(16, 62 + 17 * (i - 1), "", &mono)
                                         : ui_label(0, text_y[layout] + (layout == LIST ? 19 : 18) * i, "", &text);
    }
    canvas_done = 0;
    if (layout == OPENING) {
        canvas = ui_canvas((UI_W - 144) / 2, 36, 144, 96, 1, 0);
    } else if (layout == TRACE) {
        canvas = ui_canvas(216, 74, 88, 88, 1, 0);
        for (int i = 0; i < 64; i++) {
            ui_canvas_rect(canvas, i / 8 * 11, i % 8 * 11, 9, 9, 0xC9D6F5);
        }
    } else if (layout == RECOVER) {
        canvas = ui_canvas(34, 60, 252, 84, 1, 0);
        canvas_done = 0;
    } else if (layout == QR) {
        ui_obj code = ui_qr((UI_W - 130) / 2, 30, 130, q);
        badge_obj_free(&code);
    }
}

static void set_lines(int from, int to, const char *p)
{
    for (int i = from; i < to; i++) {
        char line[64];
        size_t n = strcspn(p, "\n"), k = n < sizeof line - 1 ? n : sizeof line - 1;
        memcpy(line, p, k);
        line[k] = 0;
        ui_label_text(line_label[i], line);
        p += n;
        if (*p) {
            p++;
        }
    }
}

static void draw(void)
{
    obj qr = ASK(lean_badge_qr), title = ASK(lean_badge_title), body = ASK(lean_badge_body), hint = ASK(lean_badge_hint);
    const char *q = lean_string_cstr(qr);
    uint32_t layout = *q ? QR : ASK(lean_badge_layout), steps = ASK(lean_badge_steps);
    if (layout != shown_layout || strcmp(q, shown_qr)) {
        snprintf(shown_qr, sizeof shown_qr, "%s", q);
        shown_layout = layout;
        build(layout, q);
    }
    ui_label_text(title_label, layout == OPENING ? "" : lean_string_cstr(title));
    set_lines(0, layout == TRACE || layout == CODE ? 1 : nlines, lean_string_cstr(body));
    if (layout == OPENING) {
        draw_logo(steps * 72 / 64, 24);
    } else if (layout == RECOVER && steps != canvas_done) {
        unsigned kept = 32 - steps / 256, rebuilt = steps % 256;
        for (unsigned i = 0; i < 32; ++i) {
            uint32_t color = i < kept ? BLUE : i < kept + rebuilt ? 0x11AF80 : 0xDAE0EC;
            ui_canvas_rect(canvas, i % 8 * 32, i / 8 * 22, 28, 17, color);
        }
        canvas_done = steps;
    } else if (layout == TRACE || layout == CODE) {
        obj trace = ASK(lean_badge_trace);
        uint32_t at = ASK(lean_badge_trace_at);
        // The last line has no room of its own: it takes the badge check's.
        const char *t = lean_string_cstr(trace);
        set_lines(1, nlines, t);
        for (int i = 1; i < (layout == CODE ? 7 : nlines); i++) {
            ui_label_color(line_label[i], (uint32_t)i - 1 < at ? COL_TEXT : (uint32_t)i - 1 == at ? BLUE : COL_DIM);
        }
        if (layout == TRACE) {
            draw_steps(steps);
        }
        lean_dec(trace);
    }
    if(layout==HOME || layout==PROGRAMS){
        uint32_t at=ASK(lean_badge_trace_at);
        if(canvas_done==99){
            for(int i=0;i<nlines;i++)menu_row(layout,i,i==at);
        } else if(at!=canvas_done && at<(unsigned)nlines){
            menu_row(layout,canvas_done,0);
            menu_row(layout,at,1);
        }
        canvas_done=at;
    }
    if (layout == LIST) { // the chosen line
        uint32_t at = ASK(lean_badge_trace_at);
        for (int i = 0; i < nlines; i++) {
            ui_label_color(line_label[i], (uint32_t)i == at ? BLUE : COL_DIM);
        }
    }
    ui_hint(lean_string_cstr(hint));
    lean_dec(qr);
    lean_dec(title);
    lean_dec(body);
    lean_dec(hint);
    drawn = sys_millis();
}

// The 8 lights, as Lean says, dim enough to film; only the ones that change are set.
static void lights(void)
{
    static uint32_t was[LED_COUNT];
    uint32_t v = ASK(lean_badge_lights), now = sys_millis() / 300;
    for (uint32_t i = 0; i < LED_COUNT; i++) {
        uint32_t c = 0;
        if (v == 100) {
            uint32_t behind = (now - i) % LED_COUNT;
            c = behind == 0 ? 0x020614 : behind == 1 ? 0x010208 : 0;
        } else if (v == 101) {
            c = 0x001A09;
        } else if (v == 102) {
            c = 0x1A0000;
        }
        if (c != was[i]) {
            was[i] = c;
            led_hex((int)i, c);
        }
    }
}

static void next(void);
#include "live.h"
#include "block.h"

static void on_input(void *user, const char *text)
{
    (void)user;
    state = text ? lean_badge_typed(state, bytes(text, strlen(text))) : lean_badge_cancelled(state);
    next();
}

// Picks the one thing Lean asked for out of Solana's answer, as plain text.
static void on_answer(void *user, badge_val r, const char *err)
{
    uint32_t seq = (uint32_t)(uintptr_t)user;
    static char out[1024];
    int ok = !err;
    if (seq != ASK(lean_badge_seq)) {
        return; // the answer to an old question
    }
    out[0] = 0;
    if (err) {
        // The node simulated it and said no: certain. Anything else is not, and
        // "already processed" means it did go through.
        snprintf(out, sizeof out, "%s%s", !strcmp(kind, "send") && strstr(err, "-32002") && !strstr(err, "AlreadyProcessed") ? "refused " : "", err);
        printf("%s: %s\n", kind, err);
    } else if (!strcmp(kind, "send")) {
        badge_str(r, out, sizeof out);
    } else {
        badge_val v = badge_push_field(r, "value");
        if (!strcmp(kind, "balance")) {
            if (badge_type(v) == SOS_STR) {
                badge_str(v, out, sizeof out);
            } else if (badge_type(v) == SOS_INT) {
                snprintf(out, sizeof out, "%ld", (long)badge_int(v));
            }
        } else if (!strcmp(kind, "blockhash")) {
            badge_field_str(v, "blockhash", out, sizeof out);
        } else if (!strcmp(kind, "accounts")) {
            size_t at = 0;
            for (int i = 0; i < 4; i++) {
                badge_val a = badge_push_index(v, i);
                char data[140] = "-";
                if (badge_type(a) == SOS_TABLE) {
                    badge_val d = badge_push_field(a, "data"), d0 = badge_push_index(d, 0);
                    badge_str(d0, data, sizeof data);
                    badge_pop(2);
                }
                badge_pop(1);
                at += (size_t)snprintf(out + at, sizeof out - at, "%s%s", i ? "\n" : "", data);
            }
        } else if (!strcmp(kind, "status")) {
            badge_val a = badge_push_index(v, 0);
            snprintf(out, sizeof out, "-");
            if (badge_type(a) == SOS_TABLE) {
                char level[16];
                badge_field_str(a, "confirmationStatus", level, sizeof level);
                if (badge_field_type(a, "err") > SOS_NIL) {
                    snprintf(out, sizeof out, "failed");
                } else if (!strcmp(level, "confirmed") || !strcmp(level, "finalized")) {
                    snprintf(out, sizeof out, "ok");
                }
            }
            badge_pop(1);
        }
        badge_pop(1);
    }
    state = lean_badge_reply(state, seq, (uint32_t)ok, bytes(out, strlen(out)));
    next();
}

static void call(const char *method)
{
    uint32_t seq = ASK(lean_badge_seq);
    obj params = ASK(lean_badge_params);
    if (rpc_call(method, lean_string_cstr(params), NULL, on_answer, (void *)(uintptr_t)seq) < 0) {
        char why[96];
        snprintf(why, sizeof why, "%s", badge_error());
        printf("%s: %s\n", method, why);
        // Not even asked: for a payment that means it was certainly not sent.
        char text[110];
        snprintf(text, sizeof text, "%s%s", !strcmp(kind, "send") ? "refused " : "", why);
        state = lean_badge_reply(state, seq, 0, bytes(text, strlen(text)));
    }
    lean_dec(params);
}

static void ask_status(void *user)
{
    if ((uint32_t)(uintptr_t)user == ASK(lean_badge_seq)) {
        call("getSignatureStatuses");
        next();
    }
}

// Does what Lean asks for next, each thing once, and draws.
static void next(void)
{
    uint32_t seq;
    while ((seq = ASK(lean_badge_seq)) != asked) {
        asked = seq;
        obj k = ASK(lean_badge_kind);
        snprintf(kind, sizeof kind, "%s", lean_string_cstr(k));
        lean_dec(k);
        if (stream.seq && stream.seq != seq) live_stop(1);
        if (bench.seq && bench.seq != seq) block_stop();
        if (!strcmp(kind, "block")) {
            block_start(seq,0);
        } else if (!strcmp(kind,"wifiBlock")) {
            block_start(seq,1);
        } else if (!strcmp(kind, "live")) {
            live_start(seq);
        } else if (!strcmp(kind, "save")) {
            obj all = ASK(lean_badge_params);
            if (storage_set_str("sent", lean_string_cstr(all)) < 0) {
                printf("couldn't keep the list: %s\n", badge_error());
            }
            lean_dec(all);
        } else if (!strcmp(kind, "input")) {
            ui_input(".sns name or address", 48, on_input, NULL);
        } else if (!strcmp(kind, "amount")) {
            ui_input("Amount in SOL", 19, on_input, NULL);
        } else if (!strcmp(kind, "balance")) {
            call("getBalance");
        } else if (!strcmp(kind, "accounts")) {
            call("getMultipleAccounts");
        } else if (!strcmp(kind, "blockhash")) {
            call("getLatestBlockhash");
        } else if (!strcmp(kind, "status")) {
            timer_after(2000, ask_status, (void *)(uintptr_t)seq);
        } else if (!strcmp(kind, "send")) {
            // The badge's own check of Lean's signature, before anything leaves.
            obj tx = ASK(lean_badge_tx);
            const uint8_t *t = lean_sarray_cptr(tx);
            size_t n = lean_sarray_size(tx);
            if (n > 65 && crypto_verify(t + 69, t + 65, (uint32_t)(n - 65), t + 1) == 1) {
                call("sendTransaction");
            } else {
                static const char bad[] = "refused The signature was wrong";
                state = lean_badge_reply(state, seq, 0, bytes(bad, sizeof bad - 1));
            }
            lean_dec(tx);
        }
    }
    draw();
}

static int hex_seed(const char *h, uint8_t out[32])
{
    for (int i = 0; i < 32; i++) {
        unsigned v;
        if (sscanf(h + 2 * i, "%2x", &v) != 1) {
            return 0;
        }
        out[i] = (uint8_t)v;
    }
    return strlen(h) == 64;
}

void on_start(void)
{
    obj res = initialize_Badge(1);
    if (!lean_io_result_is_ok(res)) {
        badge_fail("Lean did not start");
        return;
    }
    lean_dec_ref(res);

    // The wallet's secret: made here once from the badge's random numbers and
    // kept in the app's storage. It is never printed. Pocket money only.
    uint8_t seed[32], again[32];
    char hex[80];
    int32_t n = storage_get_str("wallet", hex, sizeof hex);
    if (n < 0) {
        if (badge_type(storage_push("wallet")) > SOS_NIL || getentropy(seed, 32)) {
            badge_fail("Couldn't make a wallet");
            return;
        }
        badge_pop(1);
        for (int i = 0; i < 32; i++) {
            snprintf(hex + 2 * i, 3, "%02x", seed[i]);
        }
        storage_set_str("wallet", hex);
        if (storage_get_str("wallet", hex, sizeof hex) < 0 || !hex_seed(hex, again) || memcmp(seed, again, 32)) {
            badge_fail("Couldn't save the wallet");
            return;
        }
    } else if (!hex_seed(hex, seed)) {
        badge_fail("The saved wallet is damaged"); // never replaced: it may hold SOL
        return;
    }
    static char saved[4096]; // the payments sent before
    int32_t have = storage_get_str("sent", saved, sizeof saved);
    char marker[100];
    int is_demo=fs_read("relay.txt",marker,sizeof marker)==6 && !memcmp(marker,"replay",6);
    source_mode=is_demo ? 1 :
        (fs_size("slot0.bin")==8*GROUP_BYTES && fs_size("slot1.bin")==8*GROUP_BYTES &&
         fs_size("slot2.bin")==8*GROUP_BYTES && fs_size("slot3.bin")==5*GROUP_BYTES ? 2 : 0);
    state = lean_badge_start(bytes(seed, 32), bytes(saved, have > 0 ? strlen(saved) : 0),source_mode);
    memset(seed, 0, sizeof seed);
    memset(again, 0, sizeof again);
    memset(hex, 0, sizeof hex);
    draw();
    printf("lean started, %u objects\n", (unsigned)rt_live_objects());
}

int32_t on_key(int32_t key, int32_t repeat)
{
    if (!state || (key == KEY_BACK && ASK(lean_badge_is_home))) {
        return 0; // CANCEL exits
    }
    if (repeat && key != KEY_UP && key != KEY_DOWN) {
        return 1;
    }
    state = lean_badge_press(state, (uint32_t)key);
    next();
    return 1;
}

// One unit of Lean work per callback on both hardware and the emulator.
// A time-only loop exceeds the instruction budget on fast hosts.
void on_tick(int32_t ms)
{
    static int32_t waited;
    if (!state) {
        return;
    }
    if (bench.seq) { block_tick(); return; }
    lights();
    if (stream.seq && stream.replay) {
        replay_tick();
        return;
    }
    if (stream.seq && (uint32_t)(sys_millis()-stream.start) > 25000) {
        live_error("Relay timeout",1);
        next();
        return;
    }
    if (!ASK(lean_badge_busy)) {
        return;
    }
    if (ASK(lean_badge_slow)) { // to be watched: one step at a time
        waited += ms;
        if (waited >= 120) {
            waited = 0;
            state = lean_badge_work(state);
            draw();
        }
        return;
    }
    state = lean_badge_work(state);
    uint32_t t = sys_millis();
    if (!ASK(lean_badge_busy) || ASK(lean_badge_seq) != asked) {
        printf("at %u ms, %u objects\n", (unsigned)t, (unsigned)rt_live_objects());
        next();
    } else if (t - drawn >= 150) {
        draw();
    }
}
