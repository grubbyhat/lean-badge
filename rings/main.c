// Offline SDK interop with public test keys. No wallet, storage or RPC calls.
#include <lean/lean.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "badge.h"

typedef lean_object *obj;
extern obj initialize_RingsApp(uint8_t);
extern obj rings_sample(uint32_t);
extern obj rings_read(obj);
extern obj rings_encrypt(obj,obj,uint64_t);
extern obj rings_create(obj,uint64_t);
extern obj rings_step(obj);
extern uint32_t rings_stage(obj);
extern obj rings_frame(obj);
extern uint64_t rings_amount(obj);
extern size_t rt_live_objects(void);
#define ASK(f) (lean_inc(job), f(job))
#define BLUE 0x477FED
#define GREEN 0x14AF89
#define MUTED 0x96A9CB
#define PACKET 142
static obj job;
static unsigned mode, state, started, steps, quarters=1, extra, writing;
static ui_obj chart, title, caption, detail;
static uint8_t frame[PACKET+1], viewer[34];
static unsigned paired;
static int external(void) { return paired && mode==2+extra; }

static obj bytes(const void *p, unsigned n) {
    obj b = lean_alloc_sarray(1,n,n);
    memcpy(lean_sarray_cptr(b),p,n);
    return b;
}

static void value(char *out, uint64_t n) {
    char b[28];
    snprintf(b,sizeof b,"%u.%09u",(unsigned)(n/1000000000),(unsigned)(n%1000000000));
    int i=(int)strlen(b)-1;
    while(i>0 && b[i]=='0') b[i--]=0;
    if (b[i]=='.') b[i]=0;
    snprintf(out,40,"%s SOL",b);
}

static void graphic(unsigned progress, unsigned color) {
    // A bar per ciphertext byte. Highlight progress by completed Lean steps.
    for(unsigned i=0;i<50;i++) {
        unsigned h=6+frame[92+i]*42/255;
        ui_canvas_rect(chart,5*i,0,4,50,COL_BG);
        ui_canvas_rect(chart,5*i,(50-h)/2,4,h,i<progress?color:MUTED);
    }
}

static void show(const char *t,const char *a,const char *b,const char *hint,unsigned color) {
    ui_label_text(title,t);
    ui_label_text(caption,a);
    ui_label_text(detail,b);
    ui_label_color(caption,color);
    ui_hint(hint);
}

static void menu(void) {
    if(job) { lean_dec(job); job=NULL; }
    state=0;
    char a[40],b[64];
    if(mode==1 || external()) {
        memset(frame,0,sizeof frame);
        value(a,quarters*250000000ULL);
        if(external()) snprintf(b,sizeof b,"Receiver   %02X%02X%02X%02X   /   USB",viewer[1],viewer[2],viewer[3],viewer[4]);
        else snprintf(b,sizeof b,"UP / DOWN   Change demo amount");
        show(external()?"Encrypt for receiver":"Create output",a,b,"LEFT / RIGHT   Mode     SELECT   Encrypt",BLUE);
    } else {
        if(mode==0) {
            obj p=rings_sample(0);
            memcpy(frame,lean_sarray_cptr(p),PACKET);
            lean_dec(p);
        } else if(fs_read("inbox.bin",frame,sizeof frame)!=PACKET) {
            mode=0; menu(); return;
        }
        snprintf(b,sizeof b,"Ciphertext    %02X%02X%02X%02X ... %02X%02X",frame[92],frame[93],frame[94],frame[95],frame[140],frame[141]);
        show(mode?"USB output":"SDK example","Open output",b,"LEFT / RIGHT   Mode     SELECT   Decrypt",BLUE);
    }
    graphic(50,BLUE);
    printf("rings: menu %u, live %u\n",mode,(unsigned)rt_live_objects());
}

static void update(void) {
    unsigned prev=state;
    state=ASK(rings_stage);
    unsigned total=writing?118:63;
    unsigned progress=steps*50/total;
    if (state==5 || state==6) {
        char a[40], b[70];
        unsigned elapsed=(unsigned)sys_millis()-started;
        if(state==5) {
            obj data=ASK(rings_frame);
            memcpy(frame,lean_sarray_cptr(data),PACKET);
            lean_dec(data);
            snprintf(b,sizeof b,"50 bytes   /   Lean 4   /   %u ms",elapsed);
            if(external()) show("Encrypted output","Check USB receiver",b,"CANCEL   Back",GREEN);
            else show("Encrypted output","Open it in Lean",b,"CANCEL   Back     SELECT   Decrypt",BLUE);
            // The receiver gets only the tagged public metadata and ciphertext.
            char hex[2*PACKET+1];
            for(unsigned i=0;i<PACKET;i++) snprintf(hex+2*i,3,"%02x",frame[i]);
            printf("rings-head %.142s\n",hex);
            printf("rings-tail %s\n",hex+142);
            printf("rings: sealed %u ms\n",elapsed);
        } else {
            uint64_t n=ASK(rings_amount);
            if (n>4294967295999999999ULL) { state=7; }
            else {
                value(a,n);
                snprintf(b,sizeof b,"Lean 4   /   %u ms   /   No funds moved",elapsed);
                show("Decrypted output",a,b,"CANCEL   Back     SELECT   Replay",GREEN);
                printf("rings: opened %s in %u ms\n",a,elapsed);
            }
        }
        graphic(50,GREEN);
    } else if(state<5) {
        static const char *stages[]={"","Transaction key","Shared key","Deriving key","Cipher"};
        static const char *math[]={"","X25519","X25519","HKDF-SHA256","AES-256-CTR"};
        if(prev!=state) show(writing?"Encrypting in Lean":"Decrypting in Lean",stages[state],math[state],"CANCEL   Stop",BLUE);
        if(!steps || progress!=(steps-1)*50/total) graphic(progress,BLUE);
    }
    if(state==7) {
        printf("rings: invalid\n");
        show("Invalid example",writing?"Check receiver":"Check SDK packet","No funds moved","CANCEL   Back",0xBC3550);
    }
}

void on_start(void) {
    obj res=initialize_RingsApp(1);
    if(!lean_io_result_is_ok(res)) { badge_fail("Lean did not start"); return; }
    lean_dec_ref(res);
    ui_clear();
    ui_label_opts big={.size=20,.color=COL_TEXT,.w=UI_W,.align=UI_CENTER};
    ui_label_opts small={.size=14,.color=COL_TEXT,.w=UI_W,.align=UI_CENTER};
    ui_obj name=ui_label(0,5,"Helius Privacy Rings   /   Offline demo",&small);
    badge_obj_free(&name);
    title=ui_label(0,32,"",&big);
    chart=ui_canvas(35,73,250,50,1,0);
    caption=ui_label(0,139,"",&big);
    detail=ui_label(0,174,"",&small);
    paired=fs_size("viewer.bin")==33 && fs_read("viewer.bin",viewer,sizeof viewer)==33 && viewer[0]==4;
    extra=fs_size("inbox.bin")==PACKET;
    menu();
}

int32_t on_key(int32_t key,int32_t repeat) {
    if(repeat) return 1;
    if(key==KEY_BACK) {
        if(!state) return 0;
        menu();
    } else if(!state && (key==KEY_LEFT || key==KEY_RIGHT)) {
        unsigned n=2+extra+paired;
        mode=(mode+(key==KEY_RIGHT?1:n-1))%n;
        menu();
    } else if(!state && (mode==1 || external()) && (key==KEY_UP || key==KEY_DOWN)) {
        if(key==KEY_UP && quarters<400) quarters++;
        if(key==KEY_DOWN && quarters>1) quarters--;
        menu();
    } else if(key==KEY_SELECT && (!state || (state==5 && !external()) || state==6)) {
        writing=(!state && (mode==1 || external()));
        if(job) { lean_dec(job); job=NULL; }
        started=sys_millis();
        steps=0;
        if(writing) {
            uint8_t rnd[80];
            if(getentropy(rnd,sizeof rnd)) { badge_fail("No randomness"); return 0; }
            job=external()?rings_encrypt(bytes(rnd,sizeof rnd),bytes(viewer,33),quarters*250000000ULL)
                          :rings_create(bytes(rnd,sizeof rnd),quarters*250000000ULL);
        } else job=rings_read(bytes(frame,sizeof frame));
        update();
    }
    return 1;
}

void on_tick(int32_t ms) {
    (void)ms;
    if(!job || !state || state>=5) return;
    job=rings_step(job);
    steps++;
    update();
}
