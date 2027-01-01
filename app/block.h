// Files contain only surviving rows, coding rows and comparison hashes.
extern obj lean_slot_start(obj);
extern obj lean_slot_step(obj);
extern uint32_t lean_slot_count(obj);
extern obj lean_slot_repaired(obj);
extern obj lean_slot_append(obj,obj,uint32_t,uint32_t,uint32_t,uint32_t);
#define GROUP_BYTES (987*32 + 32)
static struct {
    obj rows, job, out;
    uint32_t seq, start, group, done, read_ms, math_ms, join_ms, hash_ms, wall_ms;
    uint32_t slot, groups, total, wifi, receiving, frames, receive_ms;
    uint8_t *input, root[32], hashes[40*32];
    ws_socket socket;
    int32_t payload_ref;
    uint8_t expected[32];
} bench;

static void block_stop(void) {
    if(bench.socket.ref){
        if(bench.receiving)ws_close(bench.socket);
        badge_obj_free(&bench.socket);
    }
    free(bench.input);
    if (bench.payload_ref) sos_unref(bench.payload_ref);
    if (bench.job) lean_dec(bench.job);
    if (bench.rows) lean_dec(bench.rows);
    if (bench.out) lean_dec(bench.out);
    memset(&bench,0,sizeof bench);
}

static void block_end(const char *msg) {
    uint32_t seq=bench.seq;
    printf("block result: %s\n",msg);
    block_stop();
    state=lean_badge_reply(state,seq,1,bytes(msg,strlen(msg)));
    next();
}

// One tile per actual erasure set. Blue means received, green means
// the four reconstructed rows matched their reference and were appended.
static void block_meter(uint32_t received)
{
    if(shown_layout!=BLOCK_RUN || !bench.groups)return;
    for(unsigned i=0;i<bench.groups;i++){
        uint32_t color=i<bench.group ? 0x11AF80 : i<received ? BLUE : 0x364259;
        ui_canvas_rect(canvas,(i%10)*28,(i/10)*12,25,9,color);
    }
    char msg[186];
    uint32_t sec=(sys_millis()-bench.start)/1000;
    if(bench.receiving){
        snprintf(msg,sizeof msg,"Slot %u   /   Wi-Fi\nReceiving shreds\n%u of %u sets received\n%u:%02u elapsed",
            bench.slot,received,bench.groups,sec/60,sec%60);
    }else{
        snprintf(msg,sizeof msg,"Slot %u   /   %s\n%u of %u shreds rebuilt\n%u bytes assembled\nLean 4   /   %u:%02u elapsed",
            bench.slot,bench.wifi?"Wi-Fi":"Recorded",bench.group*4,bench.groups*4,
            (unsigned)lean_sarray_size(bench.out),sec/60,sec%60);
    }
    set_lines(0,4,msg);
}

// One signed WebSocket request, then a 48-byte descriptor and 8 frames
// per set. A frame holds a sequence number and four protected rows.
// Frame zero also includes the withheld-row hash. No originals or fallback.
static void wifi_event(void *user,const ws_event *ev) {
    uint32_t seq=(uint32_t)(uintptr_t)user;
    if(!seq || seq!=bench.seq || seq!=ASK(lean_badge_seq) || !bench.receiving)return;
    if(ev->type==WS_EV_CLOSE){
        const char *why=ev->reason?ev->reason:"";
        bench.receiving=0;
        block_end(!strcmp(why,"denied")||!strcmp(why,"host not allowed")?
          "Renew the Wi-Fi test run":"Block connection closed");return;
    }
    if(ev->type!=WS_EV_MESSAGE)return;
    const uint8_t *p=(const uint8_t*)ev->data;
    uint32_t n=ev->len;
    if(!bench.input) {
        if(n==4 && !memcmp(p,"BUSY",4)){block_end("Relay busy   Try again");return;}
        if(n==4 && !memcmp(p,"WAIT",4)){block_end("No complete fresh block\nTry again");return;}
        if(n!=48 || memcmp(p,"LB01",4)){block_end("Invalid block header");return;}
        bench.slot=u32le(p+4);bench.groups=u32le(p+8);bench.total=u32le(p+12);
        if(!bench.slot || bench.slot>2147483647 || !bench.groups || bench.groups>40 ||
           !bench.total || bench.total>bench.groups*32*963){block_end("Block outside limits");return;}
        memcpy(bench.root,p+16,32);
        bench.input=malloc(bench.groups*GROUP_BYTES);
        if(!bench.input){block_end("Not enough memory");return;}
        block_meter(0);
        printf("wifi header: slot %u sets %u bytes %u\n",bench.slot,bench.groups,bench.total);
        return;
    }
    uint32_t i=bench.frames, g=i/8,part=i%8;
    if(g>=bench.groups || n!=(part?3952u:3984u) || u32le(p)!=i){
        block_end("Missing or invalid frame");return;
    }
    uint8_t *dst=bench.input+g*GROUP_BYTES;
    if(!part)memcpy(dst+32*987,p+3952,32);
    memcpy(dst+part*3948,p+4,3948);
    bench.frames++;
    if(part!=7)return;
    if(g+1==bench.groups){
        bench.receive_ms=sys_millis()-bench.start;
        bench.receiving=0;
        ws_close(bench.socket);
        badge_obj_free(&bench.socket);
        bench.socket.ref=0;
        bench.out=lean_alloc_sarray(1,0,bench.total);
        printf("wifi ready: %u sets in %u ms\n",bench.groups,bench.receive_ms);
    }
    block_meter(g+1);
}

static void block_start(uint32_t seq,int wifi) {
    block_stop();
    bench.seq=seq;bench.start=sys_millis();bench.wifi=wifi;
    if(!wifi){
        bench.slot=488744004;bench.groups=29;bench.total=770386;
        printf("block start: recorded slot 488744004\n");
        bench.out=lean_alloc_sarray(1,0,bench.total);
        return;
    }
    char host[100],url[128];
    int n=fs_read("relay.txt",host,sizeof host);
    if(n<=0 || n>=(int)sizeof host || !strcmp(host,"replay") ||
        strspn(host,"abcdefghijklmnopqrstuvwxyz0123456789-.")!=(size_t)n){
        block_end("Live requires the badge relay");return;
    }
    snprintf(url,sizeof url,"wss://%s/sample",host);
    const char *protocols[]={"lean-slot-v1"};
    bench.receiving=1;
    printf("block start: live Wi-Fi\n");
    bench.socket=ws_open(url,protocols,1,wifi_event,(void *)(uintptr_t)seq);
    if(!bench.socket.ref)block_end("Could not open relay");
}

static void block_tick(void) {
    static const uint8_t digest[32]={0x12,0x1e,0xf2,0x48,0x20,0x13,0xa2,0x22,0x1d,0x3c,0x80,0x33,0xee,0x78,0x66,0xba,0x03,0xea,0x85,0x95,0x30,0x2d,0x79,0xcd,0x8a,0x9b,0x69,0x68,0x47,0x49,0xa6,0x27};
    char msg[196];
    uint32_t t=sys_millis();
    if(bench.receiving){
        if(t-bench.start>65000)block_end("Wi-Fi download timed out");
        return;
    }
    // Logging and display also consume host steps. Render on a fresh tick.
    if (bench.group==bench.groups+1) {
        uint32_t wall=bench.wall_ms;
        if(bench.wifi){
            printf("live OK slot=%u bytes=%u sets=%u repaired=%u wall_ms=%u wifi_ms=%u recover_ms=%u join_ms=%u verify_ms=%u read_ms=%u\n",
                bench.slot,bench.total,bench.groups,bench.groups*4,wall,bench.receive_ms,bench.math_ms,bench.join_ms,bench.hash_ms,bench.read_ms);
            snprintf(msg,sizeof msg,"Slot %u   /   SHA-256 matched\n%u of %u shreds rebuilt\n%u bytes assembled\nWi-Fi   %u.%03u s\nLean 4   %u.%03u s\nTotal   %u:%02u.%03u",
                bench.slot,bench.groups*4,bench.groups*32,bench.total,bench.receive_ms/1000,bench.receive_ms%1000,
                (bench.math_ms+bench.join_ms)/1000,(bench.math_ms+bench.join_ms)%1000,wall/60000,(wall/1000)%60,wall%1000);
            block_end(msg); return;
        }
        printf("slot OK 488744004 bytes=770386 sets=29 repaired=116 wall_ms=%u recover_ms=%u join_ms=%u verify_ms=%u read_ms=%u\n",
            wall,bench.math_ms,bench.join_ms,bench.hash_ms,bench.read_ms);
        snprintf(msg,sizeof msg,"Slot 488744004   /   29 sets\n116 of 928 shreds rebuilt\n770386 bytes   SHA-256 matched\n\nLean work   %u ms\nTotal   %u ms",bench.math_ms+bench.join_ms,wall);
        block_end(msg); return;
    }
    if(bench.group==bench.groups && bench.wifi){
        // Hash the ordered list of per-set payload digests. Covers every byte
        // without passing a megabyte through one OS callback.
        uint8_t got[32];
        if(lean_sarray_size(bench.out)!=bench.total ||
            crypto_sha256(bench.hashes,32*bench.groups,got)<0 || memcmp(got,bench.root,32)){
            block_end("Block digest mismatch");return;
        }
        uint32_t end=sys_millis();
        bench.wall_ms=end-bench.start;bench.hash_ms+=end-t;
        bench.group++;return;
    }
    if (bench.group==bench.groups) {
        // Both copy and hash cost one host step per four bytes. Do each
        // in a separate tick to stay inside the 200,000 host step limit.
        if (!bench.payload_ref) {
            if (lean_sarray_size(bench.out)!=770386) {
                block_end("Payload length mismatch"); return;
            }
            sos_push_str((const char *)lean_sarray_cptr(bench.out),770386);
            bench.payload_ref=sos_ref();
            if (!bench.payload_ref) {block_end("Payload copy failed");return;}
            bench.hash_ms+=sys_millis()-t;
            return;
        }
        uint8_t got[32];
        badge__fn("crypto.sha256");
        sos_push_ref(bench.payload_ref);
        if (badge__call_bytes(1,got,32)<0 || memcmp(got,digest,32)) {
            block_end("Payload hash mismatch"); return;
        }
        uint32_t end=sys_millis();
        bench.wall_ms=end-bench.start;
        bench.hash_ms+=end-t;
        bench.group++;
        return;
    }
    if(!bench.job && bench.wifi){
        const uint8_t *p=bench.input+bench.group*GROUP_BYTES;
        if(!bench.rows)bench.rows=lean_alloc_array(0,32);
        for(unsigned j=0;j<8;j++){
            unsigned i=lean_array_size(bench.rows);
            bench.rows=lean_array_push(bench.rows,bytes(p+i*987,987));
        }
        if(lean_array_size(bench.rows)==32){
            memcpy(bench.expected,p+32*987,32);
            bench.job=lean_slot_start(bench.rows);bench.rows=NULL;
        }
        bench.read_ms+=sys_millis()-t;
        return;
    }
    if (!bench.job) {
        uint8_t buf[987*4+1];
        char path[]="slot0.bin";
        path[4]+=(char)(bench.group/8);
        const uint32_t base=(bench.group%8)*GROUP_BYTES;
        if(!bench.rows) {
            if(fs_size(path)!=(bench.group<24 ? 8:5)*GROUP_BYTES) {
                block_end("Recording missing or incomplete");return;
            }
            bench.rows=lean_alloc_array(0,32);
        }
        for(unsigned j=0;j<2;j++) {
            uint32_t off=base+lean_array_size(bench.rows)*987;
            if(fs_read_at(path,off,987*4,buf,sizeof buf)!=987*4){
                block_end("Recording read failed");return;
            }
            for(unsigned k=0;k<4;k++)bench.rows=lean_array_push(bench.rows,bytes(buf+987*k,987));
        }
        if(lean_array_size(bench.rows)==32) {
            if(fs_read_at(path,base+32*987,32,buf,sizeof buf)!=32){block_end("Reference missing");return;}
            memcpy(bench.expected,buf,32);
            bench.job=lean_slot_start(bench.rows);
            bench.rows=NULL;
        }
        bench.read_ms+=sys_millis()-t;
        return;
    }
    if (bench.done<4) {
        bench.job=lean_slot_step(bench.job);
        lean_inc(bench.job);
        bench.done=lean_slot_count(bench.job);
        bench.math_ms+=sys_millis()-t;
        return;
    }
    lean_inc(bench.job);
    obj missing=lean_slot_repaired(bench.job);
    uint8_t got[32];
    int ok=lean_sarray_size(missing)==3948 && crypto_sha256(lean_sarray_cptr(missing),3948,got)>=0 && !memcmp(got,bench.expected,32);
    lean_dec(missing);
    if(!ok){block_end("Recovered rows differ");return;}
    uint32_t join=sys_millis();
    bench.hash_ms+=join-t;
    uint32_t begin=lean_sarray_size(bench.out);
    bench.out=lean_slot_append(bench.job,bench.out,bench.group,bench.slot,bench.groups,bench.total);
    bench.job=NULL;
    bench.join_ms+=sys_millis()-join;
    if(!lean_sarray_size(bench.out)){block_end("Bad shred or slot order");return;}
    if(bench.wifi){
        uint32_t now=sys_millis(),end=lean_sarray_size(bench.out);
        if(end<=begin || end>bench.total || crypto_sha256(lean_sarray_cptr(bench.out)+begin,end-begin,bench.hashes+32*bench.group)<0){
            block_end("Block section failed");return;
        }
        bench.hash_ms+=sys_millis()-now;
    }
    bench.group++;
    bench.done=0;
    block_meter(bench.groups);
    if(bench.group%5==0)printf("block progress: %u sets, %u bytes\n",bench.group,(unsigned)lean_sarray_size(bench.out));
}
