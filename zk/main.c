// No network, signing, or cryptographic host APIs. Lean accepts the public
// signal and proof bytes and returns the verification result.
#include <lean/lean.h>
#include <stdio.h>
#include <string.h>
#include "badge.h"
typedef lean_object *obj;
extern obj initialize_Verify(uint8_t);
extern obj zk_begin(obj);
extern obj zk_step(obj);
extern uint32_t zk_stage(obj);
extern size_t rt_live_objects(void);

#define BLUE 0x559AFF
#define MINT 0x2CDBA6
#define RED 0xFF6579
#define MUTED 0x9CB3CE
#define N 288
static uint8_t packet[N+1];
static obj job;
static ui_obj heading,sub,stage,measure,bar;
static unsigned kind,start,work,slowest,phase,steps,last,mark;
static const char *names[]={"","Subgroup check","Public input","Miller loop","Frobenius table","Final exponent","Proof valid","Proof rejected"};
static ui_obj label(int y,int size,unsigned color,const char *s){
    ui_label_opts opts={.size=size,.color=color,.w=UI_W,.align=UI_CENTER};
    return ui_label(0,y,s,&opts);
}
static void progress(unsigned v,unsigned color){
    ui_canvas_rect(bar,0,0,274,8,0x21334C);
    if(v)ui_canvas_rect(bar,0,0,v,8,color);
}
static void idle(void){
    if(job){lean_dec(job);job=NULL;}
    phase=0;
    char buf[64];
    ui_label_color(heading,COL_TEXT);
    ui_label_text(heading,"Verify a ZK proof");
    ui_label_text(sub,"Groth16   /   BN254   /   1 in, 2 out");
    ui_label_color(stage,kind?RED:BLUE);
    ui_label_text(stage,kind==1?"Changed input":kind==2?"Changed proof":"Original proof");
    snprintf(buf,sizeof buf,"Public input   %02x%02x%02x%02x...%02x%02x",packet[0],packet[1],packet[2],packet[3],packet[30],packet[31]^(kind==1));
    ui_label_text(measure,buf);
    progress(0,BLUE);
    ui_hint("LEFT / RIGHT   Test     SELECT   Verify");
    printf("zk: ready %u, live %u\n",kind,(unsigned)rt_live_objects());
}
static uint32_t status(void){lean_inc(job);return zk_stage(job);}
static void report(void){
    unsigned now=sys_millis();
    unsigned next=status();
    char text[66];
    if(next!=phase){
        printf("zk: stage %u at %u ms, step %u, peak %u ms\n",next,now-start,steps,slowest);
        ui_label_text(stage,names[next]);
        phase=next;
        last=0;
    }
    if(next>=6){
        unsigned color=next==6?MINT:RED;
        ui_label_color(heading,color);
        ui_label_text(heading,names[next]);
        ui_label_color(stage,COL_TEXT);
        snprintf(text,sizeof text,"%u.%03u seconds",(now-start)/1000,(now-start)%1000);
        ui_label_text(stage,text);
        snprintf(text,sizeof text,"%s   /   %u steps",kind==1?"Changed input":kind==2?"Changed proof":"Original",steps);
        ui_label_text(measure,text);
        progress(274,color);
        ui_hint("CANCEL   Back     SELECT   Repeat");
        lean_dec(job);job=NULL;
        printf("zk: %s kind=%u elapsed=%u work=%u peak=%u steps=%u live=%u\n",next==6?"PASS":"REJECT",kind,now-start,work,slowest,steps,(unsigned)rt_live_objects());
    }else if(!last || now-last>=230){
        last=now;
        snprintf(text,sizeof text,"%u of 1202    /    %u.%u s",steps,(now-start)/1000,((now-start)%1000)/100);
        ui_label_text(measure,text);
        progress(steps*274/1202,BLUE);
    }
}
static void run(void){
    ui_label_color(heading,COL_TEXT);
    ui_label_text(heading,"Verifying in Lean 4");
    ui_label_color(stage,BLUE);
    ui_label_text(sub,kind==1?"Changed input":kind==2?"Changed proof":"Helius   /   Groth16 on BN254");
    ui_hint("CANCEL   Stop");
    obj b=lean_alloc_sarray(1,N,N);
    uint8_t *buf=lean_sarray_cptr(b);
    memcpy(buf,packet,N);
    if(kind==1)buf[31]^=1;
    // Swap two valid points. This passes parsing and forces a full verification.
    if(kind==2){memcpy(buf+32,packet+224,64);memcpy(buf+224,packet+32,64);}
    phase=steps=slowest=last=0;
    start=sys_millis();
    job=zk_begin(b);
    work=sys_millis()-start;
    report();
}
void on_start(void){
    obj res=initialize_Verify(1);
    if(!lean_io_result_is_ok(res)){badge_fail("Lean init failed");return;}
    lean_dec_ref(res);
    if(fs_size("proof.bin")!=N || fs_read("proof.bin",packet,sizeof packet)!=N){badge_fail("Load 288-byte proof.bin");return;}
    ui_clear();
    ui_obj tag=label(7,14,MUTED,"HELIUS PRIVACY RINGS   /   LEAN 4");
    badge_obj_free(&tag);
    heading=label(39,20,COL_TEXT,"");
    sub=label(72,14,MUTED,"");
    bar=ui_canvas(23,111,274,8,1,0);
    stage=label(141,20,BLUE,"");
    measure=label(179,14,MUTED,"");
    idle();
}
int32_t on_key(int32_t k,int32_t repeat){
    if(repeat)return 1;
    if(k==KEY_BACK){if(!phase)return 0;idle();}
    else if(!job && k==KEY_SELECT)run();
    else if(!job && (k==KEY_LEFT||k==KEY_RIGHT)){kind=(kind+(k==KEY_LEFT?2:1))%3;idle();}
    return 1;
}
void on_tick(int32_t ms){
    (void)ms;
    if(!job)return;
    mark=sys_millis();
    do{
        unsigned at=sys_millis();
        job=zk_step(job);
        unsigned delta=sys_millis()-at;
        work+=delta;
        if(delta>slowest)slowest=delta;
        steps++;
        if(status()!=phase)break;
    }while(sys_millis()-mark<65);
    report();
}
