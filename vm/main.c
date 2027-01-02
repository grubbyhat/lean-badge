// The only inputs to Lean are the chosen transfer and fresh random bytes.
// No network, signer, filesystem, or verification service.
#include <lean/lean.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "badge.h"
typedef lean_object *obj;
extern obj initialize_Prove(uint8_t);
extern obj vm_begin(uint32_t,obj);
extern obj vm_step(obj,obj);
extern uint32_t vm_phase(obj);
extern obj vm_proof(obj);
extern size_t rt_live_objects(void);

#define ROUNDS 219
#define N (185+168*ROUNDS)
#define BLUE 0x559AFF
#define MINT 0x2CDBA6
#define MUTED 0x9CB3CE
#define RED 0xFF6579
static obj job,proof;
static unsigned phase,choice,rounds,started,exec_ms,proof_ms,peak,mark,part,exporting,opens;
static const unsigned amounts[]={37,500,1000000};
static ui_obj heading,caption,detail,stat,bar;
static ui_obj label(int y,int size,unsigned color,const char *s){
    ui_label_opts opts={.size=size,.color=color,.w=UI_W,.align=UI_CENTER};
    return ui_label(0,y,s,&opts);
}
static void fill(unsigned width,unsigned color){
    ui_canvas_rect(bar,0,0,274,8,0x1B3455);
    if(width)ui_canvas_rect(bar,0,0,width,8,color);
}
static void idle(void){
    if(job){lean_dec(job);job=NULL;}
    if(proof){lean_dec(proof);proof=NULL;}
    phase=exporting=0;
    char buf[64];snprintf(buf,sizeof buf,"Transfer %u lamports",amounts[choice]);
    ui_label_text(heading,"Vault");
    ui_label_color(heading,COL_TEXT);
    ui_label_text(caption,"lean-svm   /   sBPF v3");
    ui_label_text(detail,buf);
    ui_label_text(stat,"Simulated accounts   /   Hidden balances");
    fill(0,BLUE);
    ui_hint("LEFT / RIGHT   Amount    SELECT   Run");
    printf("vm: ready %u\n",amounts[choice]);
}
static obj random_bytes(unsigned n){
    obj b=lean_alloc_sarray(1,n,n);
    if(n && getentropy(lean_sarray_cptr(b),n)){lean_dec(b);badge_fail("No randomness");return NULL;}
    return b;
}
static void run(void){
    started=sys_millis();
    job=vm_begin(amounts[choice],random_bytes(24));
    phase=1;rounds=peak=opens=0;mark=started;
    ui_label_text(heading,"Running Vault");
    ui_label_text(detail,"Execute in Lean 4");
    ui_hint("CANCEL   Stop");
}
static void result(void){
    char s[72];
    ui_label_color(heading,MINT);
    ui_label_text(heading,"Proof generated");
    snprintf(s,sizeof s,"Vault   /   %u lamports   /   95 instructions",amounts[choice]);
    ui_label_text(caption,s);
    fill(274,MINT);
    snprintf(s,sizeof s,"Prove   %u.%03u s",proof_ms/1000,proof_ms%1000);
    ui_label_text(detail,s);
    snprintf(s,sizeof s,"Run   %u ms    /    %u bytes",exec_ms,N);
    ui_label_text(stat,s);
    ui_hint("CANCEL   Back     SELECT   Export USB");
}
static void send_part(void){
    char buf[193];
    const char *alpha="0123456789abcdef";
    uint8_t *p=lean_sarray_cptr(proof);
    unsigned off=part*96,n=N-off;if(n>96)n=96;
    for(unsigned j=0;j<n;j++){buf[2*j]=alpha[p[off+j]>>4];buf[2*j+1]=alpha[p[off+j]&15];}
    buf[2*n]=0;
    printf("vmp %03u %s\n",part,buf);
    fflush(stdout);
    part++;
    if(off+n==N){printf("vm: exported %u\n",N);fflush(stdout);exporting=0;result();}
    else if(part%10==0)fill(274*(off+n)/N,BLUE);
}
void on_start(void){
    obj res=initialize_Prove(1);
    if(!lean_io_result_is_ok(res)){badge_fail("Lean init failed");return;}
    lean_dec_ref(res);
    ui_clear();
    ui_obj l=label(7,14,MUTED,"LEAN VM   /   OFFLINE");
    badge_obj_free(&l);
    heading=label(38,20,COL_TEXT,"");caption=label(73,14,MUTED,"");
    bar=ui_canvas(23,110,274,8,1,0);
    detail=label(137,20,BLUE,"");stat=label(177,14,COL_TEXT,"");
    idle();
}
int32_t on_key(int32_t key,int32_t repeat){
    if(repeat)return 1;
    if(key==KEY_BACK){
        if(!phase)return 0;
        if(exporting){exporting=0;result();}else idle();
    }else if(!phase){
        if(key==KEY_SELECT)run();
        else if(key==KEY_LEFT||key==KEY_RIGHT){choice=(choice+(key==KEY_LEFT?2:1))%3;idle();}
    }else if(phase==6&&key==KEY_SELECT&&!exporting){
        exporting=1;part=0;
        ui_label_text(heading,"Exporting proof");
        ui_hint("CANCEL   Stop");
    }
    return 1;
}
void on_tick(int32_t ms){
    (void)ms;
    if(exporting){send_part();return;}
    if(!job)return;
    unsigned first=sys_millis();
    do{
        unsigned t=sys_millis(),prev=phase;
        job=vm_step(job,random_bytes(prev==2?104:0));
        lean_inc(job);phase=vm_phase(job);
        unsigned now=sys_millis(),dt=now-t;
        if(dt>peak)peak=dt;
        if(prev==1 && phase==2){
            exec_ms=now-started;
            printf("vm: executed 95 instructions in %u ms\n",exec_ms);
            ui_label_text(heading,"Proving in Lean 4");
            ui_label_text(caption,"Vault   /   Private balance checks");
            ui_label_text(detail,"Commit views");
            mark=0;
        }
        if(prev==2)rounds++;
        if(prev==5)opens++;
        if(phase==7){badge_fail("Trace or proof error");return;}
        if(phase==6){
            proof_ms=now-started-exec_ms;
            proof=vm_proof(job);job=NULL;
            if(lean_sarray_size(proof)!=N){badge_fail("Proof size error");return;}
            result();
            printf("vm: generated run=%u prove=%u bytes=%u peak=%u live=%u\n",exec_ms,proof_ms,N,peak,(unsigned)rt_live_objects());
            return;
        }
        if(phase>=2 && (!mark || now-mark>=350)){
            mark=now;
            char s[64];
            if(phase>=4)ui_label_text(detail,"Open selected views");
            unsigned n=phase>=4?opens:rounds;
            snprintf(s,sizeof s,"%u / %u rounds    %u.%u s",n,ROUNDS,(now-started-exec_ms)/1000,((now-started-exec_ms)%1000)/100);
            ui_label_text(stat,s);
            fill(phase>=4?250+n*24/ROUNDS:n*250/ROUNDS,BLUE);
        }
        if(prev==3&&phase==2 && rounds%32==0)printf("vm: round %u at %u ms\n",rounds,now-started);
        if(phase!=prev && (phase==2||phase==4||phase==5))break;
    }while(sys_millis()-first<55);
}
