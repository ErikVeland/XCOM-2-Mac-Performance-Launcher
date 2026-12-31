// Included in the version-pinned benchmark observer only. All engine calls occur
// on the original AUIScreen event thread after documented runtime gates.
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <ctype.h>
#include "driver_state.h"
typedef void (*ProcessEvent)(void*,void*,void*,void*);
static ProcessEvent original_screen_event;
static bool driver_mode=false;
static X2DState driver;
static bool driver_busy=false,driver_thread_known=false,driver_screen_seen=false,driver_shell_seen=false,driver_load_seen=false,driver_hud_seen=false;
static pthread_t driver_thread;
static char expected_filename[512];
static void *load_screen_class,*button_class,*menu_button_class,*panel_class,*function_class,*object_prop_class,*array_prop_class,*name_prop_class;
static void *shell_init_fn,*shell_focus_fn,*shell_login_fn,*shell_music_fn,*load_focus_fn,*hud_init_fn,*hud_update_fn,*hud_focus_fn;
static void driver_event(void*s,void*f,void*p,void*r);
static void driver_observe(void*s,void*f,void*p,unsigned source);
static bool own_region(const void*ptr,size_t length) {
    if(!ptr||!length||(uintptr_t)ptr>UINTPTR_MAX-length)return false;
    mach_vm_address_t where=(mach_vm_address_t)(uintptr_t)ptr,start=where;mach_vm_size_t len=0;
    vm_region_basic_info_data_64_t info;mach_msg_type_number_t count=VM_REGION_BASIC_INFO_COUNT_64;mach_port_t port=MACH_PORT_NULL;
    kern_return_t rc=mach_vm_region(mach_task_self(),&where,&len,VM_REGION_BASIC_INFO_64,(vm_region_info_t)&info,&count,&port);
    if(port!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),port);
    return rc==KERN_SUCCESS&&(info.protection&VM_PROT_READ)&&where<=start&&start-where<=len&&length<=len-(start-where);
}
static void *read_ptr(const void*p,size_t off){void*v=NULL;if(own_region(p,off+sizeof v))memcpy(&v,(const char*)p+off,sizeof v);return v;}
static uint32_t read_u32(const void*p,size_t off){uint32_t v=0;if(own_region(p,off+sizeof v))memcpy(&v,(const char*)p+off,sizeof v);return v;}
static uint16_t read_u16(const void*p,size_t off){uint16_t v=0;if(own_region(p,off+sizeof v))memcpy(&v,(const char*)p+off,sizeof v);return v;}
static bool engine_safe(void){return *AT(const volatile int*,0x35d5ad0)!=0 && *AT(const volatile int*,0x35d5ad4)==0 && *AT(const volatile int*,0x34d7aec)==0;}
static bool driver_safe_thread(void){return engine_safe()&&*AT(const volatile int*,0x35f0458)&&((int(*)(void))AT(void*,0x4e1fa0))()&&(!driver_thread_known||pthread_equal(driver_thread,pthread_self()));}
static void *exact_object(const char*name,void*type){
    if(!type||!engine_safe())return NULL;
    uint16_t text[160];size_t len=strlen(name);if(len>=160)return NULL;for(size_t i=0;i<=len;i++)text[i]=(uint8_t)name[i];
    void *object=((FindClass)AT(void*,0x107de0))(type,(void*)(intptr_t)-1,text,1);
    return object&&read_ptr(object,0x50)==type?object:NULL;
}
// Original StaticFindObject accepts an explicit Outer and leaf name. Scope
// property/function resolution to the already proven declaring class rather
// than relying on ANY_PACKAGE dotted-path resolution alone.
static void *exact_owned_object(const char*path,void*type,void*owner){
    if(!type||!owner||!engine_safe())return NULL;
    const char*dot=strrchr(path,'.');if(!dot||!dot[1])return NULL;
    const char*leaf=dot+1;uint16_t text[160];size_t len=strlen(leaf);if(len>=160)return NULL;
    for(size_t i=0;i<=len;i++)text[i]=(uint8_t)leaf[i];
    void*object=((FindClass)AT(void*,0x107de0))(type,owner,text,1);
    if(!object)object=exact_object(path,type);
    return object&&read_ptr(object,0x50)==type&&read_ptr(object,0x40)==owner?object:NULL;
}
static bool object_named(void*object,const char*name);
static void *cached_class(void **cache,const char*name){
    if(!*cache&&engine_safe()){
        const char*dot=strchr(name,'.');if(!dot||dot==name||dot-name>=80)return NULL;
        char package[80];memcpy(package,name,(size_t)(dot-name));package[dot-name]=0;const char*shortname=dot+1;
        void*meta=*AT(void**,0x364f5e0);if(!meta)return NULL;
        void*c=find_class(name);
        for(unsigned attempt=0;attempt<2;attempt++){
            if(c&&read_ptr(c,0x50)==meta&&object_named(c,shortname)&&object_named(read_ptr(c,0x40),package)){*cache=c;break;}
            if(!attempt)c=find_class(shortname);
        }
    }return *cache;
}
static bool derives(void*object,void*type){void*c=read_ptr(object,0x50);for(unsigned i=0;c&&i<32;i++){if(c==type)return true;void*next=read_ptr(c,0x78);if(next==c)return false;c=next;}return false;}
static void *function(const char*path,void*owner,uint16_t size,uint16_t ret){
    void*type=cached_class(&function_class,"Core.Function");void*f=exact_owned_object(path,type,owner);
    return f&&read_ptr(f,0x40)==owner&&read_u16(f,0xea)==size&&read_u16(f,0xec)==ret?f:NULL;
}
static void *event_function(const char*path,void*owner){void*type=cached_class(&function_class,"Core.Function");void*f=exact_owned_object(path,type,owner);return f&&read_ptr(f,0x40)==owner?f:NULL;}
static bool invoke(void*object,void*f,void*params){
    if(!engine_safe()||!f||!own_region(object,0x58))return false;
    void*vtable=read_ptr(object,0);void*proc=read_ptr(vtable,0x248);
    if(proc!=(void*)original_screen_event && proc!=(void*)driver_event)return false;
    original_screen_event(object,f,params,NULL);return true;
}
static void *property_value(void*object,const char*path,void*declaring,void*type,uint32_t size){
    if(!derives(object,declaring))return NULL;
    void*p=exact_owned_object(path,type,declaring);if(!p||read_ptr(p,0x40)!=declaring||read_u32(p,0x68)!=1||read_u32(p,0x6c)!=size)return NULL;
    uint32_t offset=read_u32(p,0x98),limit=read_u32(read_ptr(object,0x50),0x88);
    if(offset<0x58||offset>limit||size>limit-offset||limit>0x100000||!own_region(object,(size_t)offset+size))return NULL;
    return (char*)object+offset;
}
static bool to_ascii(const FString*s,char*out,size_t size){
    if(!s||s->count<=0||s->capacity<s->count||s->count>(int32_t)size||s->capacity>65536||!own_region(s->data,(size_t)s->count*2))return false;
    for(int32_t i=0;i<s->count;i++){uint16_t c=s->data[i];if(i==s->count-1){if(c)return false;out[i]=0;return true;}if(c==0||c>127)return false;out[i]=(char)c;}return false;
}
static void release_string(FString*s){if(s->data&&s->count>=0&&s->capacity>=s->count&&s->capacity<=65536&&own_region(s->data,(size_t)(s->capacity?s->capacity:1)*2))((void(*)(void*))AT(void*,0x11d3d60))((void*)s->data);}
static bool name_string(const void*name,char*out,size_t size){
    if(!own_region(name,8))return false;FString str={0};((void(*)(const void*,FString*))AT(void*,0x126ad0))(name,&str);bool ok=to_ascii(&str,out,size);release_string(&str);return ok;
}
// Use the actual UClass and owner names before class-search lookups. Never
// log raw runtime names (including mod/package names); emit fixed categories.
static bool object_named(void*object,const char*name){
    char actual[96];return object&&own_region(object,0x58)&&name_string((const char*)object+0x48,actual,sizeof actual)&&!strcmp(actual,name);
}
typedef struct { const char *package,*name; void *cached; } ClassMatch;
static void *class_type(void*context,void*c){(void)context;return read_ptr(c,0x50);}
static void *class_parent(void*context,void*c){(void)context;return read_ptr(c,0x78);}
static bool class_match(void*context,void*c){ClassMatch*m=context;return m->cached?c==m->cached:object_named(c,m->name)&&object_named(read_ptr(c,0x40),m->package);}
static void *named_base(void*object,const char*package,const char*name){
    ClassMatch m={package,name,NULL};
    return x2d_class_chain(&m,read_ptr(object,0x50),*AT(void**,0x364f5e0),class_type,class_parent,class_match);
}
static bool actual_class(void*object,void**cache,const char*name){
    if(*cache){ClassMatch m={NULL,NULL,*cache};return x2d_class_chain(&m,read_ptr(object,0x50),*AT(void**,0x364f5e0),class_type,class_parent,class_match)!=NULL;}
    void*type=named_base(object,"XComGame",name);if(!type)return false;
    *cache=type;return true;
}
static bool owner_event(void*f,void*owner,const char*name){
    return owner&&f&&read_ptr(f,0x40)==owner&&named_base(f,"Core","Function")&&object_named(f,name);
}
static uint64_t diagnostic_bits;
static void diagnostic(unsigned bit,const char*label){
    if(x2d_first_diagnostic(&diagnostic_bits,bit))event(label);
}
static bool accepts(void*screen){void*vt=read_ptr(screen,0),*f=read_ptr(vt,0x8b8);return f==AT(void*,0x8d0c30)&&((int(*)(void*))f)(screen)!=0;}
static void *load_button(void*shell){
    // Original UIFinalShell.UpdateMenu calls UIShell.CreateItem("Load").
    // CreateItem spawns UIX2MenuButton, which derives from UIButton; requiring
    // an exact UIButton class excludes the genuine main-menu buttons.
    void*shelltype=shell_class;
    void*op=cached_class(&object_prop_class,"Core.ObjectProperty"),*ap=cached_class(&array_prop_class,"Core.ArrayProperty"),*np=cached_class(&name_prop_class,"Core.NameProperty");
    if(!shelltype||!op||!ap||!np){diagnostic(31,"driver_load_button_property_types_missing");return NULL;}
    void*loc=property_value(shell,"XComGame.UIShell.MainMenuContainer",shelltype,op,8);
    if(!loc){diagnostic(32,"driver_load_button_container_property_missing");return NULL;}
    void*panel=read_ptr(loc,0);
    if(!panel||!actual_class(panel,&panel_class,"UIPanel")){diagnostic(33,"driver_load_button_container_missing");return NULL;}
    void*array=property_value(panel,"XComGame.UIPanel.ChildPanels",panel_class,ap,16);
    if(!array){diagnostic(34,"driver_load_button_children_property_missing");return NULL;}
    void**children=read_ptr(array,0);uint32_t count=read_u32(array,8),capacity=read_u32(array,12);
    if(!count){diagnostic(35,"driver_load_button_children_empty");return NULL;}
    if(count>64||capacity<count||capacity>1024||!own_region(children,(size_t)count*8)){diagnostic(36,"driver_load_button_children_invalid");return NULL;}
    void*found=NULL;bool menu_button=false,name_found=false;
    for(uint32_t i=0;i<count;i++){
        void*child=read_ptr(children,(size_t)i*8);
        if(!child||!actual_class(child,&menu_button_class,"UIX2MenuButton")||!actual_class(child,&button_class,"UIButton"))continue;
        menu_button=true;
        void*name=property_value(child,"XComGame.UIPanel.MCName",panel_class,np,8);
        char title[80];
        if(!name||!name_string(name,title,sizeof title))continue;
        name_found=true;
        if(!strcasecmp(title,"Load")){if(found){diagnostic(39,"driver_load_button_duplicate");return NULL;}found=child;}
    }
    if(!menu_button)diagnostic(37,"driver_load_button_no_menu_subclass");
    else if(!name_found)diagnostic(38,"driver_load_button_name_missing");
    else if(!found)diagnostic(40,"driver_load_button_name_not_found");
    return found;
}
static void driver_refuse(const char*reason){if(driver.phase==X2D_REFUSED)return;driver.phase=X2D_REFUSED;event(reason);}
#include "direct_save.inc"
// The original UXComEngine constructor installs vtable 0x31775c8.
// The engine loop invokes its +0x298 tick slot with a float delta.
// Run the original tick first, then wait for genuine completed tactical
// state and for the engine's loading movie predicate to report false.
typedef void (*EngineTick)(void*,float);
static EngineTick engine_tick_original;
static uint64_t movie_finished_at;
static void engine_tick(void*engine,float delta){
    engine_tick_original(engine,delta);
    if(!x2d_can_quit(&driver)||!manager_read_completed||!manager_callback_completed||!driver_safe_thread())return;
    if(engine!=*AT(void**,X2D_ENGINE_GLOBAL)||read_ptr(engine,0)!=AT(void*,0x31775c8)){driver_refuse("driver_refused_quit");return;}
    diagnostic(45,"driver_tick_after_boundary");
    void*movie=*AT(void**,0x3594b00);void*vt=read_ptr(movie,0);
    if(!movie||!read_ptr(vt,0x58)||!read_ptr(vt,0x60)){diagnostic(46,"driver_wait_movie_receiver");return;}
    if(((int(*)(void*))AT(void*,0xd4ce80))(engine)!=0){movie_finished_at=0;diagnostic(47,"driver_wait_loading_movie");return;}
    if(!movie_finished_at){movie_finished_at=now();diagnostic(48,"driver_movie_finished");}
  // Allow the real game loop to continue for ten seconds after the loading
  // movie is no longer playing. Do not hold a UI object or fake completion.
    if(now()-movie_finished_at<UINT64_C(10000000000))return;
    if(*AT(const volatile int*,0x35d5b0c)!=0){driver_refuse("driver_refused_quit");return;}
    event("driver_engine_quit_verified");
    driver.phase=X2D_QUIT;event("driver_quit_requested");
  // Original EXIT/QUIT parser calls this function with false; it requests
  // deferred normal engine exit rather than terminating the process.
    ((void(*)(int))AT(void*,0x11afeb0))(0);
    if(*AT(const volatile int*,0x35d5b0c)==0){driver_refuse("driver_refused_quit");return;}
    event("driver_engine_quit_return");
}
static void driver_event(void*s,void*f,void*p,void*r){
    bool callback=driver_mode&&f&&(uintptr_t)s==callback_receiver_id&&(uintptr_t)f==callback_function_id;
    bool exact=callback&&manager_read_started&&!manager_callback_completed&&driver_safe_thread()&&
        (driver.phase==X2D_DISPATCHED||driver.phase==X2D_RETURNED)&&own_region(p,4)&&read_u32(p,0)!=0;
    if(callback&&!exact)driver_refuse("driver_refused_read_completion");
    original_screen_event(s,f,p,r);
    if(exact){manager_callback_completed=true;event("driver_original_callback_success");}
    // Original completion may destroy its UI receiver. Do not inspect it
    // after that callback returns, even if the memory still appears mapped.
    if(callback)return;
    driver_observe(s,f,p,0);
}
// source=0 original ProcessEvent, 1 SignalOnInit, 2 SignalOnReceiveFocus.
static void driver_observe(void*s,void*f,void*p,unsigned source){
    if(!driver_mode||!driver_safe_thread()||driver.phase==X2D_REFUSED||driver.phase==X2D_QUIT)return;
    mark_engine_ready();
    if(source==1)diagnostic(0,"driver_native_init_observed");
    else if(source==2)diagnostic(1,"driver_native_focus_observed");
    else if(!driver_screen_seen){driver_screen_seen=true;event("driver_screen_event_observed");}
    bool shell=actual_class(s,&shell_class,"UIShell"),load=actual_class(s,&load_screen_class,"UILoadGame"),hud=actual_class(s,&hud_class,"UITacticalHUD");
    if(!shell&&!load&&!hud){
        if(!read_ptr(s,0x50))diagnostic(18,"driver_class_pointer_unavailable");
        else if(!named_base(s,"XComGame","UIScreen"))diagnostic(19,"driver_screen_base_unrecognised");
        if(named_base(s,"XComGame","UIMessageMgr"))diagnostic(26,"driver_other_message_manager");
        else if(named_base(s,"XComGame","UIRedScreen"))diagnostic(27,"driver_other_red_screen");
        else if(named_base(s,"XComGame","UIShellDifficulty"))diagnostic(28,"driver_other_difficulty");
        else if(named_base(s,"XComGame","UIOptionsPCScreen"))diagnostic(29,"driver_other_options");
        else if(named_base(s,"XComGame","UITacticalQuickLaunch"))diagnostic(30,"driver_other_quick_launch");
        if(source==1)diagnostic(2,"driver_native_init_other_screen");
        else if(source==2)diagnostic(3,"driver_native_focus_other_screen");
        else diagnostic(4,"driver_process_other_screen");
        return;
    }
    if(shell)diagnostic(source==1?5:source==2?6:7,source==1?"driver_native_init_shell":source==2?"driver_native_focus_shell":"driver_process_shell");
    if(load)diagnostic(source==1?8:source==2?9:10,source==1?"driver_native_init_load":source==2?"driver_native_focus_load":"driver_process_load");
    if(hud)diagnostic(source==1?11:source==2?12:13,source==1?"driver_native_init_hud":source==2?"driver_native_focus_hud":"driver_process_hud");
    if(shell&&!driver_shell_seen){driver_shell_seen=true;event("driver_shell_observed");}
    if(load&&!driver_load_seen){driver_load_seen=true;event("driver_load_screen_observed");}
    if(hud&&!driver_hud_seen){driver_hud_seen=true;event("driver_hud_observed");}
    if(!driver_thread_known){driver_thread=pthread_self();driver_thread_known=true;}else if(!pthread_equal(driver_thread,pthread_self()))return;
    if(load&&driver.phase==X2D_CLICKED&&(source==1||(!source&&owner_event(f,load_screen_class,"OnInit")))){
        original_load_initialised=true;
        diagnostic(43,"driver_original_load_screen_initialised");
    }
    // A genuine nested init can happen synchronously during UIButton.Click.
    // Keep its receiver only until that original call returns; no retained
    // object across event-loop turns. Check type/region again before use.
    if(load&&driver.phase==X2D_CLICKED&&driver_busy&&original_load_initialised)
        deferred_load_screen=s;
    if(hud&&(driver.phase==X2D_DISPATCHED||driver.phase==X2D_RETURNED)){if(!hud_init_fn)hud_init_fn=event_function("XComGame.UITacticalHUD.OnInit",hud_class);if((source==1||!source&&(f==hud_init_fn&&hud_init_fn||owner_event(f,hud_class,"OnInit")))&&!driver.hud){driver.hud=true;event("tactical_hud_initialised");}}
    if(driver_busy)return;
    if(shell){if(!shell_init_fn)shell_init_fn=event_function("XComGame.UIShell.OnInit",shell_class);if(!shell_focus_fn)shell_focus_fn=event_function("XComGame.UIShell.OnReceiveFocus",shell_class);if(!shell_login_fn)shell_login_fn=event_function("XComGame.UIShell.DelayedLogin",shell_class);if(!shell_music_fn)shell_music_fn=event_function("XComGame.UIShell.OnMusicLoaded",shell_class);}
    if(load&&!load_focus_fn)load_focus_fn=event_function("XComGame.UILoadGame.OnReceiveFocus",load_screen_class);
    if(hud){if(!hud_update_fn)hud_update_fn=event_function("XComGame.UITacticalHUD.Update",hud_class);if(!hud_focus_fn)hud_focus_fn=event_function("XComGame.UITacticalHUD.OnReceiveFocus",hud_class);}
    driver_busy=true;
    bool shell_event=source!=0||(f&&(f==shell_init_fn||f==shell_focus_fn||f==shell_login_fn||f==shell_music_fn||owner_event(f,shell_class,"OnInit")||owner_event(f,shell_class,"OnReceiveFocus")||owner_event(f,shell_class,"DelayedLogin")||owner_event(f,shell_class,"OnMusicLoaded")));
    if(!source&&shell&&f){
        if(owner_event(f,shell_class,"OnInit"))diagnostic(20,"driver_process_shell_init_handler");
        else if(owner_event(f,shell_class,"OnReceiveFocus"))diagnostic(21,"driver_process_shell_focus_handler");
        else if(owner_event(f,shell_class,"DelayedLogin"))diagnostic(22,"driver_process_shell_login_handler");
        else if(owner_event(f,shell_class,"OnMusicLoaded"))diagnostic(23,"driver_process_shell_music_handler");
    }
    if(!source&&load&&owner_event(f,load_screen_class,"OnReadSaveGameListComplete"))diagnostic(24,"driver_process_load_list_handler");
    if(!source&&hud&&owner_event(f,hud_class,"OnInit"))diagnostic(25,"driver_process_hud_init_handler");
    if(shell&&shell_event&&driver.phase==X2D_WAIT_SHELL){
        diagnostic(14,"driver_shell_handler_observed");
        if(!accepts(s)){diagnostic(15,"driver_shell_wait_focus");driver_busy=false;return;}
        // The real 31 Dec passive observer showed an empty native table at
        // shell init and a unique exact save after the original DelayedLogin
        // returns. Do not open Load early: the subsequent callbacks can occur
        // on the shell/login receiver, leaving a premature Load screen stuck.
        // Recheck only on genuine shell events; no timer or retained screen.
        if(!live_manager()){diagnostic(44,"driver_shell_wait_save_table");driver_busy=false;return;}
        if(driver.phase!=X2D_WAIT_SHELL){driver_busy=false;return;}
        void*b=load_button(s),*type=cached_class(&button_class,"XComGame.UIButton");void*click=function("XComGame.UIButton.Click",type,4,0);
        if(!b)diagnostic(16,"driver_shell_wait_load_button");if(!click)diagnostic(17,"driver_shell_wait_click_function");
        if(b&&click){
            event("driver_shell_save_table_ready");event("driver_shell_ready");driver.phase=X2D_CLICKED;event("driver_load_clicked");
            uint32_t result=0;if(!invoke(b,click,&result)||!result)driver_refuse("driver_refused_click");
            else {
                event("driver_load_click_return");
                void*target=deferred_load_screen;deferred_load_screen=NULL;
                if(target&&actual_class(target,&load_screen_class,"UILoadGame"))direct_choose_save(target);
            }
            deferred_load_screen=NULL;
        }
    }else if(load&&driver.phase==X2D_CLICKED&&original_load_initialised&&(source!=0||f))direct_choose_save(s);
    driver_busy=false;
}
