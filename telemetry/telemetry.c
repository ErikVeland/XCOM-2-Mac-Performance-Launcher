// Benchmark-only observational instrumentation for the exact Feral WOTC 1.3.2
// executable. Installed only by the isolated benchmark runner, never Play.
// No executable code modification; validates all data-table slots before swapping.
#include "events.h"
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/vm_prot.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static uintptr_t base;
static int fd=-1;
static uint64_t start,sequence;
static pthread_mutex_t logging=PTHREAD_MUTEX_INITIALIZER;
static char input[1024];
static bool overflow=false;
static _Atomic bool engine_event_reported=false;
#define AT(t,off) ((t)(base+(off)))
typedef void (*Exec)(void*,void*,void*);
typedef void (*LoadFile)(void*,const void*,const void*);
typedef void *(*FindClass)(void*,void*,const uint16_t*,int);
typedef struct {const uint16_t *data;int32_t count,capacity;} FString;
static Exec focus_original,init_original,load_game_original,load_file_original,finish_original,tactical_original,turn_original,timer_start_original,timer_stop_original;
static LoadFile load_virtual_original;
static void *shell_class,*hud_class,*tactical_gri_class,*hq_class,*auto_class;
static uint64_t now(void){return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);}
static void event(const char *name) {
    if(fd<0)return;
    pthread_mutex_lock(&logging);
    if(sequence<X2B_MAX_EVENTS || !overflow) {
        if(sequence>=X2B_MAX_EVENTS){name="event_limit";overflow=true;}
        char row[128];int n=snprintf(row,sizeof row,"%llu\t%llu\t%s\n",(unsigned long long)sequence++,(unsigned long long)(now()-start),name);
        if(n>0 && n<(int)sizeof row)(void)write(fd,row,(size_t)n);
    }
    pthread_mutex_unlock(&logging);
}
static void mark_engine_ready(void){bool expected=false;if(atomic_compare_exchange_strong(&engine_event_reported,&expected,true))event("engine_running_flag");}
static void refuse(const char *why){event(why);_exit(78);}
static const struct mach_header_64 *game_image(void) {
    static const uint8_t uuid[16]={0xea,0xbd,0xc9,0x45,0x92,0x6f,0x3f,0xb5,0x9f,0x13,0x62,0x6d,0xb8,0xfb,0x4e,0xb1};
    const struct mach_header_64*h=(const struct mach_header_64*)_dyld_get_image_header(0);
    if(!h||h->magic!=MH_MAGIC_64||h->cputype!=CPU_TYPE_X86_64||h->filetype!=MH_EXECUTE)return NULL;
    const uint8_t *q=(const uint8_t*)(h+1),*end=q+h->sizeofcmds;
    for(uint32_t i=0;i<h->ncmds;i++){
        if(q+sizeof(struct load_command)>end)return NULL;
        const struct load_command *lc=(const struct load_command*)q;
        if(lc->cmdsize<sizeof(*lc)||q+lc->cmdsize>end)return NULL;
        if(lc->cmd==LC_UUID&&lc->cmdsize>=sizeof(struct uuid_command))return memcmp(((const struct uuid_command*)lc)->uuid,uuid,16)?NULL:h;
        q+=lc->cmdsize;
    }
    return NULL;
}
static bool mapped(const struct mach_header_64*h,uintptr_t off,size_t len,vm_prot_t prot) {
    const uint8_t*q=(const uint8_t*)(h+1),*end=q+h->sizeofcmds;
    for(uint32_t i=0;i<h->ncmds;i++){
        if(q+sizeof(struct load_command)>end)return false;
        const struct load_command*lc=(const struct load_command*)q;
        if(lc->cmdsize<sizeof(*lc)||q+lc->cmdsize>end)return false;
        if(lc->cmd==LC_SEGMENT_64&&lc->cmdsize>=sizeof(struct segment_command_64)){
            const struct segment_command_64*s=(const struct segment_command_64*)lc;
            if(s->vmaddr>=0x100000000ULL){
                uint64_t low=s->vmaddr-0x100000000ULL;
                if(off>=low && len<=s->vmsize && off-low<=s->vmsize-len && (s->initprot&prot)==prot)return true;
            }
        }
        q+=lc->cmdsize;
    }
    return false;
}
static bool supported_variant(const char *variant) {
    static const uint8_t stock[]={0x66,0x66,0x66,0x66,0x2e,0x0f,0x1f,0x84,0,0,0,0,0};
    static const uint8_t patched[]={0x0f,0x10,0x07,0x0f,0x10,0x0e,0x0f,0x11,0x0f,0x0f,0x11,0x06,0xc3};
    static const uintptr_t calls[]={0xd13173,0xd131ae,0xd1329a,0xd132d6,0xd1337e,0xd133b7};
    bool is_stock=!strcmp(variant,"stock"),is_patched=!strcmp(variant,"patched");
    if(!is_stock&&!is_patched)return false;
    if(memcmp(AT(const void*,0xd13113),is_stock?stock:patched,sizeof stock))return false;
    for(size_t i=0;i<sizeof calls/sizeof calls[0];i++){
        const uint8_t*c=AT(const uint8_t*,calls[i]);int32_t disp;memcpy(&disp,c+1,4);
        if(c[0]!=0xe8||(intptr_t)calls[i]+5+disp!=(is_stock?0xa4450:0xd13113))return false;
    }
    return true;
}
// Engine's actual UEngine::execFindClassType uses StaticFindObject with
// UClass singleton, ANY_PACKAGE, UTF-16 name, and exact-class false.
// Only called on the game's own native focus/load thread after class binding.
static void *find_class(const char *name){
    void*meta=*AT(void**,0x364f5e0);
    if(!meta)return NULL;
    uint16_t text[80];size_t len=strlen(name);if(len>=80)return NULL;
    for(size_t i=0;i<=len;i++)text[i]=(uint8_t)name[i];
    return ((FindClass)AT(void*,0x107de0))(meta,(void*)(intptr_t)-1,text,0);
}
static bool instance_exact(void *object,void **cache,const char *name){
    if(!object)return false;
    // UObject::Class is at +0x50 in this exact executable (verified native lookup).
    if(!*cache)*cache=find_class(name);
    return *cache&&*(void**)((uintptr_t)object+0x50)==*cache;
}
static void *frame_object(void *frame){return frame?*(void**)((uintptr_t)frame+0x20):NULL;}
#include "driver.inc"
#include "manual_observation.inc"
static void focus(void*self,void*f,void*r){
    if(manual_mode){unsigned kind=manual_signal_kind(self);focus_original(self,f,r);manual_signal_return(kind,false);return;}
    if(driver_mode){focus_original(self,f,r);driver_observe(self,NULL,NULL,2);return;}
    // Classify before the original callback, which may pop/destroy the screen.
    bool shell=instance_exact(self,&shell_class,"XComGame.UIShell"),hud=instance_exact(self,&hud_class,"XComGame.UITacticalHUD");
    focus_original(self,f,r);
    if(shell)event("shell_focus_signal");
    else if(hud)event("tactical_hud_focus_signal");
}
static void screen_init(void*self,void*f,void*r){
    if(manual_mode){unsigned kind=manual_signal_kind(self);init_original(self,f,r);manual_signal_return(kind,true);return;}
    if(driver_mode){init_original(self,f,r);driver_observe(self,NULL,NULL,1);return;}
    // Original UIMovie.FlashRaiseInit invokes this native signal. This is the
    // actual Scaleform UI initialization callback, not a frame or input test.
    bool shell=instance_exact(self,&shell_class,"XComGame.UIShell"),hud=instance_exact(self,&hud_class,"XComGame.UITacticalHUD");
    init_original(self,f,r);
    if(shell)event("shell_ui_initialised");
    else if(hud)event("tactical_hud_initialised");
}
static void load_game(void*s,void*f,void*r){
    if(driver_mode){driver_refuse("driver_refused_other_load");load_game_original(s,f,r);return;}
    event("load_game_native_call");load_game_original(s,f,r);
}
static void load_file(void*s,void*f,void*r){
    if(instance_exact(frame_object(f),&auto_class,"XComGame.X2BenchmarkAutoTestMgr_LevelLoadStats"))event("autotest_load_file_call");
    else event("load_file_native_call");
    load_file_original(s,f,r);
}
static void load_virtual(void*s,const void*str,const void*delegate){
    const FString*value=(const FString*)str;
    bool exact=value&&x2b_exact_input(value->data,value->count,value->capacity,input);
    event(exact?"exact_input_dispatched":"other_input_dispatched");
    load_virtual_original(s,str,delegate);
    event(exact?"exact_input_dispatch_return":"other_input_dispatch_return");
}
static void finish(void*s,void*f,void*r){
    void*caller=frame_object(f);
    bool tactical=(driver_mode||manual_mode)?(driver_safe_thread()&&actual_class(caller,&tactical_gri_class,"XComTacticalGRI")):instance_exact(caller,&tactical_gri_class,"XComGame.XComTacticalGRI");
    bool hq=(driver_mode||manual_mode)?(driver_safe_thread()&&actual_class(caller,&hq_class,"XComHeadquartersGame")):instance_exact(caller,&hq_class,"XComGame.XComHeadquartersGame");
    finish_original(s,f,r);
    if(driver_mode&&tactical&&(driver.phase==X2D_DISPATCHED||driver.phase==X2D_RETURNED))driver.finished=true;
    event(tactical?"tactical_finish_load_return":hq?"strategy_finish_load_return":"finish_load_native_return");
}
static void tactical(void*s,void*f,void*r){tactical_original(s,f,r);event("tactical_play_event");}
static void turn(void*s,void*f,void*r){turn_original(s,f,r);event("player_turn_event");}
static void timer_start(void*s,void*f,void*r){timer_start_original(s,f,r);event("map_timer_start");}
static void timer_stop(void*s,void*f,void*r){timer_stop_original(s,f,r);event("map_timer_stop");}
struct Hook{uintptr_t slot,expected;void*replacement;bool member;};
#define H(slot,off,fn) {slot,off,(void*)fn,true}
static const struct Hook hooks[]={
 H(0x331f680,0x7d7c60,focus),H(0x331fa70,0x7d7c60,focus),H(0x332e6d8,0x7d7c60,focus),H(0x332ed68,0x7d7c60,focus),
 H(0x331f690,0x7d7cd0,screen_init),H(0x331fa80,0x7d7cd0,screen_init),H(0x332e6f0,0x7d7cd0,screen_init),H(0x332ed80,0x7d7cd0,screen_init),
 H(0x33186b0,0x76ee10,load_game),H(0x3322170,0x76ee10,load_game),
 H(0x3318690,0x76eb30,load_file),H(0x3322140,0x76eb30,load_file),
 H(0x33186a0,0x76eda0,finish),H(0x3322158,0x76eda0,finish),
 H(0x3318090,0x76b360,tactical),H(0x33217e0,0x76b360,tactical),
 H(0x33180a0,0x76b530,turn),H(0x33217f8,0x76b530,turn),
 H(0x331ba60,0x7a2330,timer_start),H(0x3327f88,0x7a2330,timer_start),
 H(0x331ba50,0x7a22c0,timer_stop),H(0x3327f70,0x7a22c0,timer_stop),
 {0x3079040,0x2a5980,(void*)load_virtual,false}
};
static void *watch(void*unused){(void)unused;for(;;){usleep(20000);if(*AT(const volatile int*,0x35d5ad0)){mark_engine_ready();return NULL;}}}
static bool open_log(const char *dir,const char *save){
    if(!dir||!save||strlen(dir)>=900||strlen(save)>=sizeof input)return false;
    char cwd[1024],wanted[1024],real[1024];if(!getcwd(cwd,sizeof cwd)||!realpath(dir,real))return false;
    int n=snprintf(wanted,sizeof wanted,"%s/Telemetry",cwd);
    if(n<0||n>=(int)sizeof wanted||strcmp(real,wanted))return false;
    // The launcher validates owned UUID session and copied save hash.
    // Independently refuse a parent not named XCOM2Benchmark-<UUID>.
    char *last=strrchr(cwd,'/');if(!last)return false;*last=0;
    char *parent=strrchr(cwd,'/');if(!parent||strncmp(parent+1,"XCOM2Benchmark-",15)||strlen(parent+1)!=51)return false;
    n=snprintf(wanted,sizeof wanted,"%s/BenchmarkInput.save",cwd);
    if(n<0||n>=(int)sizeof wanted||strcmp(wanted,save))return false;
    for(size_t i=0;save[i];i++)if((unsigned char)save[i]>=128)return false;
    int parentfd=open(cwd,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);if(parentfd<0)return false;
    int owner=openat(parentfd,"owner",O_RDONLY|O_NOFOLLOW|O_CLOEXEC);close(parentfd);
    if(owner<0)return false;
    char seal[64]={0};ssize_t count=read(owner,seal,sizeof seal);close(owner);
    static const char expected[]="XCOM2Benchmark portable beta\n";
    if(count!=(ssize_t)sizeof(expected)-1||memcmp(seal,expected,sizeof(expected)-1))return false;
    struct stat st;if(lstat(save,&st)||!S_ISREG(st.st_mode)||st.st_uid!=getuid())return false;
    if(lstat(real,&st)||!S_ISDIR(st.st_mode)||st.st_uid!=getuid())return false;
    int dfd=open(real,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);if(dfd<0)return false;
    fd=openat(dfd,"events.tsv",O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);close(dfd);
    if(fd<0)return false;
    snprintf(input,sizeof input,"%s",save);return true;
}
__attribute__((constructor))static void start_telemetry(void){
    const char*mode=getenv("X2B_MODE");if(!mode)return;
    bool readonly=!strcmp(mode,"diagnostic-readonly-v1");
    driver_mode=!strcmp(mode,"direct-save-dispatch-v5");
    manual_mode=!strcmp(mode,"diagnostic-manual-save-v1");
    if((!readonly&&!driver_mode&&!manual_mode&&strcmp(mode,"qualification-v1"))||!open_log(getenv("X2B_DIR"),getenv("X2B_INPUT")))_exit(78);
    start=now();event("telemetry_start");
    if(driver_mode||manual_mode){const char*name=getenv("X2B_SELECTED_FILENAME");if(!name||!strlen(name)||strlen(name)>=sizeof expected_filename||strchr(name,'/')||strchr(name,'\\'))refuse("refused_driver_filename");for(const char*p=name;*p;p++)if((unsigned char)*p>=128||(unsigned char)*p<32)refuse("refused_driver_filename");memcpy(expected_filename,name,strlen(name)+1);}
    const struct mach_header_64*h=game_image();if(!h)refuse("refused_image");
    base=(uintptr_t)h;
    const char*variant=getenv("X2B_VARIANT");
    if(manual_mode&&(!variant||strcmp(variant,"stock")))refuse("refused_executable_variant");
    if(!variant||!mapped(h,0xd13113,0x300,VM_PROT_READ|VM_PROT_EXECUTE)||!supported_variant(variant))refuse("refused_executable_variant");
    if(!mapped(h,0x364f5e0,sizeof(void*),VM_PROT_READ)||!mapped(h,0x107de0,12,VM_PROT_READ|VM_PROT_EXECUTE)||!mapped(h,0x35d5ad0,4,VM_PROT_READ))refuse("refused_observer_range");
    static const struct {uintptr_t offset;uint8_t bytes[12];} signatures[]={
        {0x7d7c60,{0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x89,0xf3,0x49,0x89}},
        {0x7d7cd0,{0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x89,0xf3,0x49,0x89}},
        {0x76ee10,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x53,0x48,0x83,0xec}},
        {0x76eb30,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x53,0x48,0x83,0xec}},
        {0x76eda0,{0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x89,0xf3,0x49,0x89}},
        {0x76b360,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x54,0x53,0x48}},
        {0x76b530,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x54,0x53,0x48}},
        {0x7a2330,{0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x89,0xf3,0x49,0x89}},
        {0x7a22c0,{0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x89,0xf3,0x49,0x89}},
        {0x2a5980,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54}},
        {0x107de0,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54}},
    };
    for(size_t i=0;i<sizeof signatures/sizeof signatures[0];i++){
        if(!mapped(h,signatures[i].offset,sizeof signatures[i].bytes,VM_PROT_READ|VM_PROT_EXECUTE)||memcmp(AT(const void*,signatures[i].offset),signatures[i].bytes,sizeof signatures[i].bytes))refuse("refused_function_signature");
    }
    for(size_t i=0;i<sizeof hooks/sizeof hooks[0];i++){
        const struct Hook*x=&hooks[i];
        if(!mapped(h,x->slot,x->member?16:8,VM_PROT_READ|VM_PROT_WRITE)||!mapped(h,x->expected,12,VM_PROT_READ|VM_PROT_EXECUTE))refuse("refused_slot_range");
        uintptr_t *p=AT(uintptr_t*,x->slot);
        if(!x2b_slot_matches(p[0],x->member?p[1]:0,base+x->expected,x->member))refuse("refused_native_slot");
    }
    focus_original=(Exec)AT(void*,0x7d7c60);init_original=(Exec)AT(void*,0x7d7cd0);load_game_original=(Exec)AT(void*,0x76ee10);load_file_original=(Exec)AT(void*,0x76eb30);
    finish_original=(Exec)AT(void*,0x76eda0);tactical_original=(Exec)AT(void*,0x76b360);turn_original=(Exec)AT(void*,0x76b530);
    timer_start_original=(Exec)AT(void*,0x7a2330);timer_stop_original=(Exec)AT(void*,0x7a22c0);load_virtual_original=(LoadFile)AT(void*,0x2a5980);
    if(driver_mode||manual_mode){
        if(!prepare_save_path())refuse("refused_driver_filename");
        // Verify real constructor vtable and all exact relevant original
        // virtual targets, including signatures, before writing the two
        // original manager observer slots. No executable instruction changed.
        static const struct { uintptr_t slot, fn; uint8_t head[12]; } direct[]={
            {0x318,0x2a91d0,{0x55,0x48,0x89,0xe5,0xb8,0x01,0,0,0,0x5d,0xc3,0x0f}},
            {0x2e8,0x2a64d0,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54}},
            {0x398,0x2a60a0,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x54,0x53,0x48}},
            {0x3f0,0x2a9260,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54}},
            {0x3f8,0x2a9400,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54}},
            {0x400,0x2a9590,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54}},
            {0x408,0x2a9c70,{0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54}},
        };
        if(!mapped(h,X2D_ENGINE_GLOBAL,8,VM_PROT_READ)||!mapped(h,X2D_COMMON_ONLINE_CLASS_GLOBAL,8,VM_PROT_READ)||
           !mapped(h,0x12a2d0,12,VM_PROT_READ|VM_PROT_EXECUTE)||
           memcmp(AT(void*,0x12a2d0),(const uint8_t[]){0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x89,0xfb,0x48,0xc7},12))
            refuse("refused_driver_function");
        for(size_t i=0;i<sizeof direct/sizeof direct[0];i++){
            uintptr_t slot=X2D_MANAGER_VTABLE+direct[i].slot;
            if(!mapped(h,slot,8,VM_PROT_READ|VM_PROT_WRITE)||
               !mapped(h,direct[i].fn,12,VM_PROT_READ|VM_PROT_EXECUTE)||
               *AT(uintptr_t*,slot)!=base+direct[i].fn||memcmp(AT(void*,direct[i].fn),direct[i].head,12))
                refuse("refused_driver_table");
        }
        manager_load_original=(X2DLoadGame)AT(void*,0x2a60a0);
        manager_read_original=(X2DReadComplete)AT(void*,0x2a64d0);
        // Only one AUIScreen ProcessEvent slot plus original native init/focus
        // and LoadGame/FinishLoadGame registrations, all checked above.
        if(!mapped(h,0x3594b00,8,VM_PROT_READ)||!mapped(h,0x35f0458,4,VM_PROT_READ)||!mapped(h,0x35d5ad4,4,VM_PROT_READ)||!mapped(h,0x34d7aec,4,VM_PROT_READ)||!mapped(h,0x3115a80,8,VM_PROT_READ|VM_PROT_WRITE)||*AT(uintptr_t*,0x3115a80)!=base+0xed4520)refuse("refused_driver_table");
        static const uintptr_t functions[]={0xed4520,0x126ad0,0x11d3d60,0x8d0c30,0xffac40,0x7d76c0,0xd4cd40,0x4e1fa0};
        for(size_t i=0;i<sizeof functions/sizeof functions[0];i++)if(!mapped(h,functions[i],12,VM_PROT_READ|VM_PROT_EXECUTE))refuse("refused_driver_function");
        original_screen_event=(ProcessEvent)AT(void*,0xed4520);
        if(manual_mode){
            // The exact concrete manager ProcessEvent slot is independently
            // validated; original ProcessDelegate calls object's +0x248.
            if(!mapped(h,X2D_MANAGER_VTABLE+0x248,8,VM_PROT_READ|VM_PROT_WRITE)||
               !mapped(h,0xb7b180,12,VM_PROT_READ|VM_PROT_EXECUTE)||
               *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x248)!=base+0xb7b180||
               memcmp(AT(void*,0xb7b180),(const uint8_t[]){0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54},12))
                refuse("refused_driver_table");
            manual_manager_event_original=(ProcessEvent)AT(void*,0xb7b180);
            *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x248)=(uintptr_t)manual_manager_event;
            manual_name_original=(ManualNameToID)AT(void*,0x2a9260);
            manual_inverse_original=(ManualIDToName)AT(void*,0x2a9400);
            *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x3f0)=(uintptr_t)manual_name_to_id;
            *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x3f8)=(uintptr_t)manual_id_to_name;
            *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x398)=(uintptr_t)manual_manager_load;
            *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x2e8)=(uintptr_t)manual_manager_read;
            *AT(uintptr_t*,0x3115a80)=(uintptr_t)manual_screen_event;
        }else{
            // Exact original UXComEngine +0x298 Tick(float), original
            // IsLoadingMoviePlaying and non-forced exit request targets.
            if(!mapped(h,0x3177860,8,VM_PROT_READ|VM_PROT_WRITE)||
               *AT(uintptr_t*,0x3177860)!=base+0xd44f80||
               !mapped(h,0xd44f80,12,VM_PROT_READ|VM_PROT_EXECUTE)||
               memcmp(AT(void*,0xd44f80),(const uint8_t[]){0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54},12)||
               !mapped(h,0xd4ce80,12,VM_PROT_READ|VM_PROT_EXECUTE)||
               memcmp(AT(void*,0xd4ce80),(const uint8_t[]){0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x83,0xec,0x10,0x48},12)||
               !mapped(h,0x11afeb0,12,VM_PROT_READ|VM_PROT_EXECUTE)||
               memcmp(AT(void*,0x11afeb0),(const uint8_t[]){0x55,0x48,0x89,0xe5,0x53,0x50,0x85,0xff,0x75,0x31,0x48,0x8d},12)||
               !mapped(h,0x35d5b0c,4,VM_PROT_READ))refuse("refused_driver_table");
            engine_tick_original=(EngineTick)AT(void*,0xd44f80);
            *AT(uintptr_t*,0x3177860)=(uintptr_t)engine_tick;
            *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x398)=(uintptr_t)manager_load;
            *AT(uintptr_t*,X2D_MANAGER_VTABLE+0x2e8)=(uintptr_t)manager_read;
            *AT(uintptr_t*,0x3115a80)=(uintptr_t)driver_event;
        }
        for(size_t i=0;i<sizeof hooks/sizeof hooks[0];i++)if(hooks[i].replacement==(void*)load_game||hooks[i].replacement==(void*)finish||hooks[i].replacement==(void*)focus||hooks[i].replacement==(void*)screen_init)*AT(uintptr_t*,hooks[i].slot)=(uintptr_t)hooks[i].replacement;
    }else if(!readonly){for(size_t i=0;i<sizeof hooks/sizeof hooks[0];i++)*AT(uintptr_t*,hooks[i].slot)=(uintptr_t)hooks[i].replacement;}
    event(manual_mode?"manual_native_tables_verified_v1":driver_mode?"driver_native_tables_verified_v5":readonly?"native_tables_readonly":"native_tables_verified");
    pthread_t t;if(pthread_create(&t,NULL,watch,NULL)!=0)refuse("refused_engine_watch");pthread_detach(t);
}
__attribute__((destructor))static void stop_telemetry(void){if(fd>=0){event("telemetry_shutdown");close(fd);fd=-1;}}
