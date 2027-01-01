// An opt-in WebSocket. The only outgoing data is the stock Solana OS handshake.
// Never pass a socket message to a wallet callback. Bound the group before creating
// Lean objects. Four withheld rows (28..31) are used solely for byte comparisons.
extern obj lean_badge_sample(obj state, obj rows, obj points, uint32_t slot, uint32_t group, uint32_t width, uint32_t recorded);
static struct {
    ws_socket socket;
    uint32_t seq, start, slot, group, width, count, replay;
    uint8_t identity[64], version[2], points[36];
    obj rows;
} stream;

static uint32_t u32le(const uint8_t *p) {
    return p[0] | p[1]<<8 | p[2]<<16 | (uint32_t)p[3]<<24;
}
static void live_stop(int close_socket) {
    stream.seq = stream.replay = 0;
    if (stream.rows) lean_dec(stream.rows);
    stream.rows = NULL;
    if (stream.socket.ref) {
        if (close_socket) ws_close(stream.socket);
        badge_obj_free(&stream.socket);
        stream.socket.ref = 0;
    }
}
static void live_error(const char *msg, int close_socket) {
    uint32_t seq = stream.seq;
    live_stop(close_socket);
    if (seq && seq == ASK(lean_badge_seq)) {
        state = lean_badge_reply(state, seq, 0, bytes(msg, strlen(msg)));
    }
}
static int live_accept(const uint8_t *p, uint32_t n) {
    unsigned i = stream.count;
    if (i >= 36 || n != (i < 32 ? 1203u : 1228u)) return 0;
    int tail = p[64] == 0xb6 || p[64] == 0x76;
    unsigned width = tail ? 923 : 987;
    if (p[64] != (i < 32 ? (tail ? 0xb6 : 0x96) : (tail ? 0x76 : 0x66))) return 0;
    unsigned slot = u32le(p+65), set = u32le(p+79), index = u32le(p+73);
    if (!slot || slot > 2147483647 || u32le(p+69) || set >= 32768 || set % 32) return 0;
    if (!i) {
        stream.slot = slot; stream.group = set; stream.width = width;
        memcpy(stream.identity,p,64); memcpy(stream.version,p+77,2);
    }
    if (stream.slot != slot || stream.group != set || stream.width != width ||
        memcmp(stream.identity,p,64) || memcmp(stream.version,p+77,2)) return 0;
    if (i < 32) {
        unsigned end = p[86] | p[87]<<8;
        if (index != set+i || end < 88 || end > 64+width) return 0;
        stream.points[i] = i;
    } else {
        if (u32le(p+83) != 0x00200020 || p[88] || p[87] >= 32 || index != set+p[87]) return 0;
        stream.points[i] = 32 + p[87];
        for (unsigned j=32;j<i;j++) if (stream.points[j] == stream.points[i]) return 0;
    }
    stream.rows = lean_array_push(stream.rows, bytes(p+(i<32 ? 64 : 89),width));
    ++stream.count;
    return 1;
}

static void live_event(void *user, const ws_event *ev) {
    uint32_t seq = (uint32_t)(uintptr_t)user;
    if (!seq || seq != stream.seq || seq != ASK(lean_badge_seq)) return;
    if (ev->type == WS_EV_OPEN) return;
    if (ev->type == WS_EV_CLOSE) {
        const char *why = ev->reason ? ev->reason : "";
        live_error(!strcmp(why,"denied") || !strcmp(why,"host not allowed")
            ? "Enable the Wi-Fi test run\nin the Solana badge editor"
            : !strcmp(why,"offline") ? "Wi-Fi is offline" : "Relay unavailable",0);
    } else if (ev->type == WS_EV_MESSAGE) {
        if (ev->len == 4 && !memcmp(ev->data,"WAIT",4)) {
            live_error("Waiting for the raw feed\nNo fresh group received",1);
        } else if (ev->len == 4 && !memcmp(ev->data,"BUSY",4)) {
            live_error("Relay busy\nTry again in a few seconds",1);
        } else if (!live_accept((const uint8_t *)ev->data,ev->len)) {
            live_error("Invalid shred group",1);
        } else if (stream.count == 36) {
            obj rows = stream.rows;
            stream.rows = NULL;
            live_stop(1);
            state = lean_badge_sample(state,rows,bytes(stream.points,36),
                                      stream.slot,stream.group,stream.width,0);
        } else return;
    } else return;
    next();
}

static void live_start(uint32_t seq) {
    char host[100], url[128];
    stream.seq = seq;
    int n = fs_read("relay.txt",host,sizeof host);
    // Only the browser mounts this exact marker and the public test fixture.
    // A configured live relay never substitutes a recording on failure.
    if (n == 6 && !memcmp(host,"replay",6)) {
        if (fs_size("mainnet.bin") != 32*1203+4*1228) {
            live_error("Recording missing",0);
            return;
        }
        stream.count = 0;
        stream.replay = 1;
        stream.rows = lean_alloc_array(0,36);
        return;
    }
    if (n <= 0 || n >= (int)sizeof host || strspn(host,"abcdefghijklmnopqrstuvwxyz0123456789-.") != (size_t)n) {
        live_error("No relay configured",0);
        return;
    }
    snprintf(url,sizeof url,"wss://%s/sample",host);
    stream.count = 0;
    stream.start = sys_millis();
    stream.rows = lean_alloc_array(0,36);
    stream.socket = ws_open(url,NULL,0,live_event,(void *)(uintptr_t)seq);
    if (!stream.socket.ref) live_error("Could not open relay",0);
}

static void replay_tick(void) {
    static uint8_t packet[1229];
    for (unsigned j=0; j<4; j++) {
        unsigned i=stream.count;
        int n=i<32 ? 1203 : 1228;
        int offset=i<32 ? i*1203 : 32*1203+(i-32)*1228;
        if (fs_read_at("mainnet.bin",offset,n,packet,sizeof packet)!=n || !live_accept(packet,n)) {
            live_error("Invalid recording",0);
            next();
            return;
        }
    }
    if (stream.count==36) {
        obj rows=stream.rows;
        stream.rows=NULL;
        live_stop(0);
        state=lean_badge_sample(state,rows,bytes(stream.points,36),stream.slot,stream.group,stream.width,1);
        next();
    }
}
