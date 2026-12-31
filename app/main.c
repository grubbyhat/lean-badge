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
extern obj lean_badge_start(obj seed);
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

#define LINES 6
static obj state;
static ui_obj title_label, line_label[LINES];
static char shown_qr[128] = "?", kind[16];
static uint32_t asked, drawn;

#define ASK(f) (lean_inc(state), f(state))

static obj bytes(const void *p, size_t n)
{
    obj b = lean_alloc_sarray(1, n, n);
    memcpy(lean_sarray_cptr(b), p, n);
    return b;
}

static void draw(void)
{
    obj qr = ASK(lean_badge_qr), title = ASK(lean_badge_title), body = ASK(lean_badge_body), hint = ASK(lean_badge_hint);
    const char *q = lean_string_cstr(qr);
    int with_qr = *q != 0;
    if (strcmp(q, shown_qr)) {
        snprintf(shown_qr, sizeof shown_qr, "%s", q);
        ui_clear();
        if (title_label.ref) { // the old screen's handles
            badge_obj_free(&title_label);
            for (int i = 0; i < LINES; i++) {
                badge_obj_free(&line_label[i]);
            }
        }
        ui_label_opts big = {.size = with_qr ? 20 : 32, .color = COL_GREEN, .w = UI_W, .align = UI_CENTER};
        ui_label_opts text = {.size = 14, .color = COL_TEXT, .w = UI_W, .align = UI_CENTER};
        title_label = ui_label(0, with_qr ? 4 : 20, "", &big);
        for (int i = 0; i < LINES; i++) {
            line_label[i] = ui_label(0, (with_qr ? 164 : 72) + 18 * i, "", &text);
        }
        if (with_qr) {
            ui_obj code = ui_qr((UI_W - 130) / 2, 30, 130, q);
            badge_obj_free(&code);
        }
    }
    ui_label_text(title_label, lean_string_cstr(title));
    const char *p = lean_string_cstr(body);
    for (int i = 0; i < (with_qr ? 2 : LINES); i++) {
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
    ui_hint(lean_string_cstr(hint));
    lean_dec(qr);
    lean_dec(title);
    lean_dec(body);
    lean_dec(hint);
    drawn = sys_millis();
}

static void next(void);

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
        if (!strcmp(kind, "input")) {
            ui_input(".sns name or address", 48, on_input, NULL);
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
            if (n == 215 && crypto_verify(t + 69, t + 65, (uint32_t)(n - 65), t + 1) == 1) {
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
    state = lean_badge_start(bytes(seed, 32));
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

// Lean works in short steps; this gives it up to 120 ms of them, then lets the
// badge breathe (one call may run 2,000,000 instructions, about 0.45 s).
void on_tick(int32_t ms)
{
    (void)ms;
    if (!state || !ASK(lean_badge_busy)) {
        return;
    }
    uint32_t t0 = sys_millis(), t;
    do {
        state = lean_badge_work(state);
        t = sys_millis();
    } while (t - t0 < 120 && ASK(lean_badge_busy));
    if (!ASK(lean_badge_busy) || ASK(lean_badge_seq) != asked) {
        printf("at %u ms, %u objects\n", (unsigned)t, (unsigned)rt_live_objects());
        next();
    } else if (t - drawn >= 250) {
        draw();
    }
}
