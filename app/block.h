// Files contain only surviving rows, coding rows and comparison hashes.
extern obj lean_slot_start(obj);
extern obj lean_slot_step(obj);
extern uint32_t lean_slot_count(obj);
extern obj lean_slot_repaired(obj);
extern obj lean_slot_append(obj,obj,uint32_t);
#define GROUP_BYTES (987*32 + 32)
static struct {
    obj rows, job, out;
    uint32_t seq, start, group, done, read_ms, math_ms, join_ms, hash_ms, wall_ms;
    int32_t payload_ref;
    uint8_t expected[32];
} bench;

static void block_stop(void) {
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

static void block_start(uint32_t seq) {
    block_stop();
    bench.seq=seq;
    bench.start=sys_millis();
    printf("block start: recorded slot 488744004\n");
    bench.out=lean_alloc_sarray(1,0,770386);
}

static void block_tick(void) {
    static const uint8_t digest[32]={0x12,0x1e,0xf2,0x48,0x20,0x13,0xa2,0x22,0x1d,0x3c,0x80,0x33,0xee,0x78,0x66,0xba,0x03,0xea,0x85,0x95,0x30,0x2d,0x79,0xcd,0x8a,0x9b,0x69,0x68,0x47,0x49,0xa6,0x27};
    char msg[196];
    uint32_t t=sys_millis();
    // Logging and display also consume host steps. Render on a fresh tick.
    if (bench.group==30) {
        uint32_t wall=bench.wall_ms;
        printf("slot OK 488744004 bytes=770386 sets=29 repaired=116 wall_ms=%u recover_ms=%u join_ms=%u verify_ms=%u read_ms=%u\n",
            wall,bench.math_ms,bench.join_ms,bench.hash_ms,bench.read_ms);
        snprintf(msg,sizeof msg,"Slot 488744004   /   29 sets\n116 of 928 shreds rebuilt\n770386 bytes   SHA-256 matched\n\nLean work   %u ms\nTotal   %u ms",bench.math_ms+bench.join_ms,wall);
        block_end(msg); return;
    }
    if (bench.group==29) {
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
    bench.out=lean_slot_append(bench.job,bench.out,bench.group);
    bench.job=NULL;
    bench.join_ms+=sys_millis()-join;
    if(!lean_sarray_size(bench.out)){block_end("Bad shred or slot order");return;}
    bench.group++;
    bench.done=0;
    snprintf(msg,sizeof msg,"Slot 488744004   /   recorded\n\n%u of 29 sets verified\n%u shreds rebuilt\n%u bytes assembled\n%u ms elapsed",bench.group,bench.group*4,(unsigned)lean_sarray_size(bench.out),sys_millis()-bench.start);
    set_lines(0,6,msg);
    if(bench.group%5==0)printf("block progress: %u sets, %u bytes\n",bench.group,(unsigned)lean_sarray_size(bench.out));
}
