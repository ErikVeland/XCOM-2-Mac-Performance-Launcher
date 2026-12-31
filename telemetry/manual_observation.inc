// Passive-only diagnostic for one explicitly selected ordinary Stock load.
// Native originals are called ONLY when the real game invokes their verified slots.
// No calls to SaveNameToID/SaveIDToFileName/LoadGame are manufactured, no UI input,
// no save mutation, no automatic quit. All emitted labels are fixed categories.
static bool manual_mode=false;
typedef int32_t (*ManualNameToID)(void*,const FString*);
typedef void (*ManualIDToName)(void*,int32_t,FString*);
static ManualNameToID manual_name_original;
static ManualIDToName manual_inverse_original;
static ProcessEvent manual_manager_event_original;
static uintptr_t manual_mgr_identity,manual_callback_receiver,manual_callback_function;
static int32_t manual_slot=-1;
static bool manual_read_identity=false,manual_callback_success=false;
static unsigned manual_probe_count=0,manual_load_probes=0;
static uint64_t manual_seen=0;
static void manual_once(unsigned bit,const char*label) {
    if(x2d_first_diagnostic(&manual_seen,bit))event(label);
}
static void manual_common_state(void) {
    void *common=*AT(void**,X2D_COMMON_ONLINE_CLASS_GLOBAL);
    if(!common)event("manual_common_missing");
    else if(!own_region(common,0x58)||read_ptr(common,0x50)!=*AT(void**,0x364f5e0))
        event("manual_common_invalid_meta");
    else event("manual_common_registered");
}
static void *manual_engine_manager(void) {
    void*engine=*AT(void**,X2D_ENGINE_GLOBAL);
    if(!engine){event("manual_engine_missing");return NULL;}
    if(!own_region(engine,0x58)){event("manual_engine_unreadable");return NULL;}
    event("manual_engine_present");
    void*be=cached_class(&engine_class,"Engine.Engine");
    if(!be){event("manual_base_engine_class_missing");return NULL;}
    void*op=cached_class(&object_prop_class,"Core.ObjectProperty");
    if(!op){event("manual_object_property_class_missing");return NULL;}
    if(!derives(engine,be)){event("manual_engine_class_mismatch");return NULL;}
    void*p=exact_owned_object("Engine.Engine.OnlineEventManager",op,be);
    if(!p||read_ptr(p,0x40)!=be){event("manual_manager_property_missing");return NULL;}
    if(read_u32(p,0x68)!=1||read_u32(p,0x6c)!=8){event("manual_manager_property_shape_invalid");return NULL;}
    uint32_t off=read_u32(p,0x98),limit=read_u32(read_ptr(engine,0x50),0x88);
    if(off<0x58||off>limit||8>limit-off||limit>0x100000||!own_region(engine,(size_t)off+8)){
        event("manual_manager_property_bounds_invalid");return NULL;
    }
    void*mgr=read_ptr(engine,off);
    event(mgr?"manual_engine_manager_present":"manual_engine_manager_null");
    return mgr;
}
static bool manual_table_probe(void*mgr,int32_t wanted) {
    if(!mgr){event("manual_manager_unavailable");return false;}
    if(!actual_class(mgr,&manager_class,"XComOnlineEventMgr")){
        event("manual_manager_class_mismatch");return false;
    }
    event("manual_manager_class_match");
    if(read_ptr(mgr,0)!=AT(void*,X2D_MANAGER_VTABLE)){
        event("manual_manager_vtable_mismatch");return false;
    }
    event("manual_manager_vtable_match");
    if(!own_region(mgr,0x74)){event("manual_manager_members_unreadable");return false;}
    void*online=read_ptr(mgr,0x68);
    uint32_t user=read_u32(mgr,0x70);
    if(!online){event("manual_online_subsystem_null");return false;}
    event("manual_online_subsystem_present");
    if(user>3){event("manual_local_user_out_of_bounds");return false;}
    event("manual_local_user_valid");
    void*common=*AT(void**,X2D_COMMON_ONLINE_CLASS_GLOBAL);
    // Record b18's exact common-global gate separately. For diagnostics only,
    // an independently named UClass superclass (native registration literal
    // IpDrv and constructor identity statically proven) can permit a bounded
    // table READ even when the lazy native singleton is still null.
    bool originalCommonValid=common&&own_region(common,0x58)&&
        read_ptr(common,0x50)==*AT(void**,0x364f5e0)&&derives(online,common);
    event(originalCommonValid?"manual_b18_common_gate_pass":"manual_b18_common_gate_fail");
    if(!originalCommonValid&&!named_base(online,"IpDrv","OnlineSubsystemCommonImpl")){
        event("manual_online_subsystem_class_unproven");return false;
    }
    event("manual_online_subsystem_class_proven");
    size_t a=0x190+0x138*(size_t)user;
    if(!own_region(online,a+16)){event("manual_save_array_header_unreadable");return false;}
    uint32_t count=read_u32(online,a+8),cap=read_u32(online,a+12);
    if(cap<count||cap>4096){event("manual_save_array_bounds_invalid");return false;}
    if(!count){event("manual_save_array_empty");return false;}
    void*data=read_ptr(online,a);
    if(!own_region(data,(size_t)count*0xb0)){event("manual_save_array_storage_unreadable");return false;}
    event("manual_save_array_populated");
    unsigned matches=0;int32_t match=-1;
    for(uint32_t i=0;i<count;i++){
        const FString*entry=(const FString*)((char*)data+(size_t)i*0xb0+0x20);
        if(!own_region(entry,sizeof *entry)||entry->count<0||entry->capacity<entry->count||
           entry->capacity>65536||(entry->count&&(!own_region(entry->data,(size_t)entry->count*2)||
           entry->data[entry->count-1]))){event("manual_save_name_invalid");return false;}
        if(exact_string(entry,expected_filename)){matches++;match=(int32_t)i;}
    }
    event(matches==0?"manual_expected_save_absent":matches==1?"manual_expected_save_unique":"manual_expected_save_duplicate");
    if(wanted>=0)event(matches==1&&match==wanted?"manual_native_slot_name_match":"manual_native_slot_name_mismatch");
    return matches==1&&match==wanted;
}
static bool manual_probe(const char*boundary,void*actual,int32_t wanted) {
    bool loadBoundary=!strcmp(boundary,"manual_original_load_before")||!strcmp(boundary,"manual_original_load_after");
    if(!manual_mode)return false;
    if(!driver_safe_thread()){event("manual_probe_off_game_thread");return false;}
    if(loadBoundary?manual_load_probes>=4:manual_probe_count>=20)return false;
    if(loadBoundary)manual_load_probes++;else manual_probe_count++;
    event(boundary);
    manual_common_state(); // Observe before any reflection helper.
    void*mgr=manual_engine_manager();
    if(actual)event(mgr==actual?"manual_engine_receiver_match":mgr?"manual_engine_receiver_mismatch":"manual_engine_receiver_unavailable");
    bool sameAfter=!actual&&wanted>=0&&manual_mgr_identity!=0;
    if(sameAfter)event((uintptr_t)mgr==manual_mgr_identity?"manual_postload_engine_receiver_match":"manual_postload_engine_receiver_mismatch");
    bool exact=manual_table_probe(actual?actual:mgr,wanted);
    if(sameAfter&&(uintptr_t)mgr!=manual_mgr_identity)exact=false;
    event("manual_probe_end");
    return exact;
}
static int32_t manual_name_to_id(void*mgr,const FString*name) {
    bool observe=manual_mode&&driver_safe_thread()&&exact_string(name,expected_filename)&&!(manual_seen&(UINT64_C(1)<<6));
    if(observe)manual_seen|=UINT64_C(1)<<6;
    if(observe)manual_probe("manual_nametoid_before",mgr,-1);
    int32_t id=manual_name_original(mgr,name);
    if(observe){event(id>=0?"manual_original_nametoid_found":"manual_original_nametoid_absent");
       manual_probe("manual_nametoid_after",mgr,id);}
    return id;
}
static void manual_id_to_name(void*mgr,int32_t id,FString*out) {
    // Bound the first pre-call observation; record exact natural results only.
    bool first=manual_mode&&driver_safe_thread()&&!(manual_seen&(UINT64_C(1)<<1));
    if(first){manual_seen|=UINT64_C(1)<<1;manual_probe("manual_idtoname_before",mgr,id);}
    manual_inverse_original(mgr,id,out);
    if(first)manual_probe("manual_idtoname_after",mgr,id);
    if(manual_mode&&driver_safe_thread()&&exact_string(out,expected_filename))
        manual_once(2,"manual_original_idtoname_exact");
}
static void manual_capture_delegate(const X2DDelegate*d) {
    manual_callback_receiver=manual_callback_function=0;
    if(!d||!own_region(d,sizeof *d)||!actual_class(d->object,&load_screen_class,"UILoadGame")||
       read_ptr(d->object,0x50)!=load_screen_class||
       !exact_string(&d->classPath,"XComGame.UILoadGame")){event("manual_delegate_unproven");return;}
    void*fn=function("XComGame.UILoadGame.ReadSaveGameComplete",load_screen_class,4,UINT16_MAX);
    uint64_t expected=0;
    if(!fn||!own_region(fn,0x50)){event("manual_delegate_unproven");return;}
    memcpy(&expected,(char*)fn+0x48,8);
    if(!expected||expected!=d->functionName){event("manual_delegate_unproven");return;}
    manual_callback_receiver=(uintptr_t)d->object;manual_callback_function=(uintptr_t)fn;
    event("manual_original_delegate_exact");
}
static void manual_manager_load(void*mgr,int32_t id,const X2DDelegate*delegate) {
    bool safe=manual_mode&&driver_safe_thread();
    if(safe){
        manual_mgr_identity=(uintptr_t)mgr;manual_slot=id;manual_read_identity=false;manual_callback_success=false;
        if(manual_probe("manual_original_load_before",mgr,id))event("manual_slot_proven_at_load");
        manual_capture_delegate(delegate);
    }else event("manual_load_off_game_thread");
    // Measurement boundary: immediately before the actual native LoadGame;
    // neither shell navigation nor the user's reaction time is included.
    event("manual_native_load_call");
    manager_load_original(mgr,id,delegate);
    event("manual_native_load_return");
    // The original callback may have destroyed the screen: do not retain it.
    if(safe&&manual_probe("manual_original_load_after",NULL,manual_slot))event("manual_slot_proven_after_load");
}
static void manual_manager_read(void*mgr,int32_t success,uint8_t user,int32_t device,const FString*friendly,const FString*filename,const FString*savefilename) {
    bool safe=manual_mode&&driver_safe_thread();
    if(safe){
        bool receiver=manual_mgr_identity==(uintptr_t)mgr;
        bool slot=receiver&&manual_slot>=0&&own_region(mgr,0x890)&&read_u32(mgr,0x88c)==(uint32_t)manual_slot;
        bool local=own_region(mgr,0x74)&&read_u32(mgr,0x70)==user;
        bool primary=exact_selected_file(filename),secondary=exact_selected_file(savefilename);
        event(receiver?"manual_read_receiver_match":"manual_read_receiver_mismatch");
        event(slot?"manual_read_slot_match":"manual_read_slot_mismatch");
        event(local?"manual_read_user_match":"manual_read_user_mismatch");
        event(primary?"manual_read_filename_exact":"manual_read_filename_mismatch");
        event(secondary?"manual_read_savefilename_exact":"manual_read_savefilename_mismatch");
        manual_read_identity=receiver&&slot&&local&&primary&&secondary&&success!=0;
        event(manual_read_identity?"manual_read_identity_exact":"manual_read_identity_unproven");
    }else event("manual_read_off_game_thread");
    event("manual_native_read_call");
    manager_read_original(mgr,success,user,device,friendly,filename,savefilename);
    event("manual_native_read_return");
}
static unsigned manual_screen_kind(void*s,void*f) {
    if(!manual_mode||!driver_safe_thread()||!s||!f)return 0;
    if(actual_class(s,&load_screen_class,"UILoadGame")){
        if(owner_event(f,load_screen_class,"OnInit"))return 1;
        if(owner_event(f,load_screen_class,"OnReadSaveGameListStarted"))return 2;
        if(owner_event(f,load_screen_class,"OnReadSaveGameListComplete"))return 3;
        if(owner_event(f,load_screen_class,"OnReceiveFocus"))return 4;
        if(owner_event(f,load_screen_class,"LoadSelectedSlot"))return 5;
    }
    if(actual_class(s,&shell_class,"UIShell")&&owner_event(f,shell_class,"DelayedLogin"))return 6;
    if(actual_class(s,&hud_class,"UITacticalHUD")&&owner_event(f,hud_class,"OnInit"))return 7;
    return 0;
}
static void manual_screen_event(void*s,void*f,void*p,void*r) {
    unsigned kind=manual_screen_kind(s,f);
    bool safe=driver_safe_thread();
    bool callback=safe&&manual_callback_receiver==(uintptr_t)s&&manual_callback_function==(uintptr_t)f&&f;
    bool ok=callback&&manual_read_identity&&own_region(p,4)&&read_u32(p,0)!=0;
    if(kind==1)event("manual_ui_load_init_enter");
    if(kind==2)event("manual_ui_list_started_enter");
    if(kind==3)event("manual_ui_list_complete_enter");
    if(kind==5)event("manual_original_load_selected_slot");
    if(kind==6)event("manual_shell_delayed_login_enter");
    original_screen_event(s,f,p,r);
    if(callback){manual_callback_success=ok;event(ok?"manual_original_ui_callback_success":"manual_original_ui_callback_unproven");return;}
    // Use only the classification captured before the original could destroy s.
    switch(kind){
       case 1:manual_probe("manual_ui_load_init_return",NULL,-1);break;
       case 2:manual_probe("manual_ui_list_started_return",NULL,-1);break;
       case 3:manual_probe("manual_ui_list_complete_return",NULL,-1);break;
       case 4:manual_probe("manual_ui_load_focus_return",NULL,-1);break;
       case 6:manual_probe("manual_shell_delayed_login_return",NULL,-1);break;
       case 7:manual_once(5,"manual_tactical_hud_init");break;
       default:break;
    }
}
static unsigned manual_signal_kind(void*s) {
    if(!manual_mode||!driver_safe_thread())return 0;
    if(actual_class(s,&load_screen_class,"UILoadGame"))return 1;
    if(actual_class(s,&shell_class,"UIShell"))return 2;
    if(actual_class(s,&hud_class,"UITacticalHUD"))return 3;
    return 0;
}
static void manual_signal_return(unsigned kind,bool init) {
    if(kind==1)manual_probe(init?"manual_native_load_init_return":"manual_native_load_focus_return",NULL,-1);
    else if(kind==2&&init)manual_probe("manual_native_shell_init_return",NULL,-1);
    else if(kind==3&&init)manual_once(5,"manual_tactical_hud_init");
}

static void manual_manager_event(void*mgr,void*f,void*p,void*r) {
    unsigned kind=0;
    if(manual_mode&&driver_safe_thread()&&actual_class(mgr,&manager_class,"XComOnlineEventMgr")){
        if(owner_event(f,manager_class,"Init"))kind=1;
        else if(owner_event(f,manager_class,"BeginShellLogin"))kind=2;
        else if(owner_event(f,manager_class,"EndShellLogin"))kind=3;
        else if(owner_event(f,manager_class,"OnUpdateSaveListComplete"))kind=4;
        else if(owner_event(f,manager_class,"CallUpdateSaveListStartedDelegates"))kind=5;
        else if(owner_event(f,manager_class,"CallUpdateSaveListCompleteDelegates"))kind=6;
    }
    static const char *const enter[]={NULL,"manual_mgr_init_enter","manual_mgr_login_begin_enter","manual_mgr_login_end_enter","manual_mgr_list_complete_enter","manual_mgr_list_start_delegates_enter","manual_mgr_list_complete_delegates_enter"};
    static const char *const after[]={NULL,"manual_mgr_init_return","manual_mgr_login_begin_return","manual_mgr_login_end_return","manual_mgr_list_complete_return","manual_mgr_list_start_delegates_return","manual_mgr_list_complete_delegates_return"};
    if(kind)event(enter[kind]);
    manual_manager_event_original(mgr,f,p,r);
    // Do not dereference mgr after running script; query the current engine.
    if(kind)manual_probe(after[kind],NULL,-1);
}
