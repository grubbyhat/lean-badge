// Offline Helius memo inbox and public interop examples. No wallet or RPC.
#include <lean/lean.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "badge.h"

typedef lean_object *obj;
extern obj initialize_RingsApp(uint8_t);
extern obj rings_sample(uint32_t);
extern obj rings_read(obj);
extern obj rings_pair(obj);
extern obj rings_payment(obj,obj,obj);
extern obj rings_letter(obj,obj,obj);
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
static ui_obj brand, chart, title, caption, detail;
static uint8_t frame[PACKET+1], viewer[34];
static unsigned paired;
static int external(void) { return paired && mode==2+extra; }


#define INBOX 9
#define PAYMENT 8
#define RECORD 191
static uint8_t payment[RECORD+1];
static unsigned have_payment;
static char txid[13];
static uint32_t pay_slot;
static uint8_t letter[226], dropkey[32], contact[33], revealed[81];
static unsigned letter_size, pairing, reveal_at, show_digest;
static void layout(void);
static void menu(void);
static int from_hex(const char *src, uint8_t *dst, int n) {
    const char *alpha="0123456789abcdef";
    for(int i=0;i<n;i++) {
        const char *a=strchr(alpha,src[i*2]), *b=strchr(alpha,src[i*2+1]);
        if(!a || !b) return 0;
        dst[i]=(uint8_t)(((a-alpha)<<4)|(b-alpha));
    }
    return 1;
}
static void to_hex(const uint8_t *p, int n, char *out) {
    const char *alpha="0123456789abcdef";
    for(int i=0;i<n;i++){
        out[i*2]=alpha[p[i]>>4]; out[i*2+1]=alpha[p[i]&15];
    }
    out[2*n]=0;
}

// This app's own disposable viewing key is not a Solana wallet key.
// USB file delivery requires restarting the app. No private data in logs.
static int restore_contact(void) {
    char buf[132]={0};
    int n=storage_get_str("memo-box",buf,sizeof buf);
    if(n<0) {
        badge_val v=storage_push("memo-box");
        int missing=badge_type(v)<=SOS_NIL;
        badge_pop(1);
        return missing?0:-1;
    }
    int ok=n==130 && strlen(buf)==130 && from_hex(buf,dropkey,32) &&
        from_hex(buf+64,contact,33) && contact[0]==4;
    memset(buf,0,sizeof buf);
    return ok?1:-1;
}
static int save_contact(void) {
    char buf[131];
    to_hex(dropkey,32,buf);
    to_hex(contact,33,buf+64);
    int ok=storage_set_str("memo-box",buf)>=0;
    memset(buf,0,sizeof buf);
    return ok && restore_contact()==1;
}
static void ready(void) {
    char pub[67];
    to_hex(contact,33,pub);
    printf("rings-view %s\n",pub);
    if(fs_size("payment.bin")==RECORD && fs_read("payment.bin",payment,sizeof payment)==RECORD &&
       payment[142]==2 && !memcmp(contact,payment+59,33)){
        memcpy(txid,payment+143,12);
        txid[12]=0;
        have_payment=1;
        for(int i=0;i<12;i++) if(!txid[i] || !strchr("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz",txid[i])) have_payment=0;
        memcpy(&pay_slot,payment+155,4);
    }
    mode=have_payment?PAYMENT:INBOX;
    menu();
}
static void line(int y,unsigned size,uint32_t color,const char *msg) {
    ui_label_opts fmt={.size=size,.color=color,.w=UI_W,.align=UI_CENTER};
    ui_obj l=ui_label(0,y,msg,&fmt);
    badge_obj_free(&l);
}
static void reveal(void) {
    char hash[65],part[24];
    to_hex(revealed,32,hash);
    ui_clear();
    line(5,14,COL_TEXT,"Helius Privacy Rings   /   Offline memo");
    if(show_digest) {
        line(38,20,BLUE,"SHA-256");
        for(int i=0;i<4;i++){
            snprintf(part,sizeof part,"%.16s",hash+i*16);
            line(73+27*i,20,COL_TEXT,part);
        }
    } else {
        line(36,14,GREEN,"Opened in Lean 4");
        const char *msg=(char *)revealed+32;
        int len=(int)strlen(msg);
        int width=len<=16?16:13;
        int rows=(len+width-1)/width;
        for(int i=0;i<rows;i++){
            snprintf(part,sizeof part,"%.*s",width,msg+i*width);
            line(98-(rows-1)*13+i*26,20,COL_TEXT,part);
        }
        snprintf(part,sizeof part,"SHA-256   %.12s",hash);
        line(177,14,BLUE,part);
    }
    ui_hint(show_digest?"CANCEL   Hide     SELECT   Message":"CANCEL   Hide     SELECT   Full hash");
}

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
    if(state==9) { memset(revealed,0,sizeof revealed); layout(); }
    state=0;
    char a[40],b[64];
    ui_label_text(brand,mode==PAYMENT?"Helius Privacy Rings   /   Devnet":"Helius Privacy Rings   /   Offline demo");
    if(mode==PAYMENT) {
        memcpy(frame,payment,PACKET);
        snprintf(b,sizeof b,"Slot %u    /    Output %u",pay_slot,payment[52]);
        show("Private payment","Amount encrypted",b,"LEFT / RIGHT   Mode     SELECT   Reveal",BLUE);
    } else if(mode==INBOX) {
        memset(frame,0,sizeof frame);
        int n=fs_size("letter.bin");
        letter_size=0;
        if(n>=178 && n<=225 && fs_read("letter.bin",letter,sizeof letter)==n) {
            letter_size=(unsigned)n;
            memcpy(frame,letter,PACKET);
            snprintf(b,sizeof b,"Ciphertext    %02X%02X%02X%02X ... %02X%02X",letter[92],letter[93],letter[94],letter[95],letter[n-34],letter[n-33]);
            show("Private memo","Sealed for this badge",b,"LEFT / RIGHT   Mode     SELECT   Open",BLUE);
        } else {
            snprintf(b,sizeof b,"Receiver    %02X%02X%02X%02X",contact[1],contact[2],contact[3],contact[4]);
            show("Private memo",n>0?"Invalid packet":"Ready to receive",b,"LEFT / RIGHT   Mode     CANCEL   Exit",BLUE);
        }
    } else if(mode==1 || external()) {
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
    unsigned total=pairing?55:writing?118:mode==INBOX?64+(letter_size-125)/16:63;
    unsigned progress=steps*50/total;
    if (state==8) {
        obj p=ASK(rings_frame);
        memcpy(contact,lean_sarray_cptr(p),33);
        lean_dec(p);
        pairing=0;
        if(!save_contact()) { badge_fail("Could not save inbox"); return; }
        ready();
        return;
    }
    if (state==9) {
        obj p=ASK(rings_frame);
        size_t n=lean_sarray_size(p);
        if(n<33 || n>80) { lean_dec(p); badge_fail("Bad memo"); return; }
        memcpy(revealed,lean_sarray_cptr(p),n);
        revealed[n]=0;
        lean_dec(p);
        lean_dec(job); job=NULL;
        show_digest=0;
        reveal_at=sys_millis();
        reveal();
        printf("rings: memo opened in %u ms\n",reveal_at-started);
        return;
    }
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
            if (n>4294967295999999999ULL || (mode==PAYMENT && n==0)) { state=7; }
            else if(mode==PAYMENT) {
                value(a,n);
                reveal_at=sys_millis();
                snprintf(b,sizeof b,"Tx  %s...    /    %u ms",txid,elapsed);
                show("Decrypted in Lean 4",a,b,"CANCEL   Hide     SELECT   Replay",GREEN);
                printf("rings: payment opened in %u ms\n",elapsed);
            } else {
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
        if(pairing && prev!=state) show("Private memo","Creating inbox","X25519 in Lean 4","CANCEL   Exit",BLUE);
        else if(prev!=state) show(writing?"Encrypting in Lean":"Decrypting in Lean",stages[state],math[state],"CANCEL   Stop",BLUE);
        if(!steps || progress!=(steps-1)*50/total) graphic(progress,BLUE);
    }
    if(state==7) {
        printf("rings: invalid\n");
        if(mode==PAYMENT) show("Payment rejected","Cannot open output","Check the receipt","CANCEL   Back",0xCB3550);
        else if(mode==INBOX) show("Memo rejected","Could not verify","Check recipient or resend","CANCEL   Back",0xCB4655);
        else show("Invalid example",writing?"Check receiver":"Check SDK packet","No funds moved","CANCEL   Back",0xBC3550);
    }
}

static void layout(void) {
    ui_clear();
    if(title.ref) {
        badge_obj_free(&brand);
        badge_obj_free(&title);
        badge_obj_free(&chart);
        badge_obj_free(&caption);
        badge_obj_free(&detail);
    }
    ui_label_opts big={.size=20,.color=COL_TEXT,.w=UI_W,.align=UI_CENTER};
    ui_label_opts small={.size=14,.color=COL_TEXT,.w=UI_W,.align=UI_CENTER};
    brand=ui_label(0,5,"Helius Privacy Rings   /   Offline demo",&small);
    title=ui_label(0,32,"",&big);
    chart=ui_canvas(35,73,250,50,1,0);
    caption=ui_label(0,139,"",&big);
    detail=ui_label(0,174,"",&small);
}
void on_start(void) {
    obj res=initialize_RingsApp(1);
    if(!lean_io_result_is_ok(res)) { badge_fail("Lean did not start"); return; }
    lean_dec_ref(res);
    layout();
    paired=fs_size("viewer.bin")==33 && fs_read("viewer.bin",viewer,sizeof viewer)==33 && viewer[0]==4;
    extra=fs_size("inbox.bin")==PACKET;
    int saved=restore_contact();
    if(saved<0) { badge_fail("Inbox unavailable"); return; }
    if(saved) { ready(); return; }
    if(getentropy(dropkey,sizeof dropkey)) { badge_fail("No randomness"); return; }
    pairing=1;
    job=rings_pair(bytes(dropkey,32));
    update();
}

int32_t on_key(int32_t key,int32_t repeat) {
    if(repeat) return 1;
    if(pairing) return key!=KEY_BACK;
    if(state==9 && key==KEY_SELECT) {
        show_digest=!show_digest;
        reveal();
        return 1;
    }
    if(key==KEY_BACK) {
        if(!state) return 0;
        menu();
    } else if(!state && (key==KEY_LEFT || key==KEY_RIGHT)) {
        unsigned n=2+extra+paired;
        if(mode==PAYMENT) mode=key==KEY_RIGHT?INBOX:n-1;
        else if(mode==INBOX) mode=key==KEY_RIGHT?0:(have_payment?PAYMENT:n-1);
        else if(key==KEY_RIGHT) mode=mode==n-1?(have_payment?PAYMENT:INBOX):mode+1;
        else mode=mode==0?INBOX:mode-1;
        menu();
    } else if(!state && (mode==1 || external()) && (key==KEY_UP || key==KEY_DOWN)) {
        if(key==KEY_UP && quarters<400) quarters++;
        if(key==KEY_DOWN && quarters>1) quarters--;
        menu();
    } else if(key==KEY_SELECT && (!state || (state==5 && !external()) || state==6)) {
        if(mode==INBOX && !letter_size) return 1;
        writing=(!state && (mode==1 || external()));
        if(job) { lean_dec(job); job=NULL; }
        started=sys_millis();
        steps=0;
        if(writing) {
            uint8_t rnd[80];
            if(getentropy(rnd,sizeof rnd)) { badge_fail("No randomness"); return 0; }
            job=external()?rings_encrypt(bytes(rnd,sizeof rnd),bytes(viewer,33),quarters*250000000ULL)
                          :rings_create(bytes(rnd,sizeof rnd),quarters*250000000ULL);
        } else if(mode==PAYMENT) {
            job=rings_payment(bytes(dropkey,32),bytes(contact,33),bytes(payment,RECORD));
        } else if(mode==INBOX) {
            job=rings_letter(bytes(dropkey,32),bytes(contact,33),bytes(letter,letter_size));
        } else job=rings_read(bytes(frame,PACKET));
        update();
    }
    return 1;
}

void on_tick(int32_t ms) {
    (void)ms;
    if((state==9 || (state==6 && mode==PAYMENT)) && (unsigned)sys_millis()-reveal_at>=45000) { menu(); return; }
    if(!job || !state || state>=5) return;
    job=rings_step(job);
    steps++;
    update();
}
