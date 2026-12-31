// Direct original online save manager dispatch. All native methods below are
// verified against the installed retail executable's constructor vtable,
// native exec wrappers, and original package function/parameter metadata.
#define X2D_MANAGER_VTABLE 0x3078c98
#define X2D_ENGINE_GLOBAL 0x35cd268
#define X2D_COMMON_ONLINE_CLASS_GLOBAL 0x35f3af8
typedef struct { void *object; uint64_t functionName; FString classPath; } X2DDelegate;
_Static_assert(sizeof(X2DDelegate)==32 && offsetof(X2DDelegate,classPath)==16,"retail delegate ABI");
typedef void (*X2DLoadGame)(void*,int32_t,const X2DDelegate*);
typedef void (*X2DReadComplete)(void*,int32_t,uint8_t,int32_t,const FString*,const FString*,const FString*);
static X2DLoadGame manager_load_original;
static X2DReadComplete manager_read_original;
static void *engine_class,*manager_class,*callback_function,*callback_screen,*driver_manager;
static uintptr_t callback_receiver_id,callback_function_id;
static void *deferred_load_screen;
static bool original_load_initialised=false;
static int32_t driver_save_id=-1;
static char expected_save_path[1024];
static bool manager_dispatched=false,manager_read_started=false,manager_read_completed=false,manager_callback_completed=false;
static const char save_suffix[]="/Home/Library/Application Support/Feral Interactive/XCOM 2 WotC/VFS/Local/my games/XCOM2 War of the Chosen/XComGame/SaveData/";

static bool exact_string(const FString *s,const char *name) {
    if(!s||!own_region(s,sizeof *s)||s->count<1||s->count>1024||s->capacity<s->count||s->capacity>65536||
       !own_region(s->data,(size_t)s->count*2))return false;
    return x2b_exact_input(s->data,s->count,s->capacity,name);
}
static bool exact_selected_file(const FString *s) {
    // Only the exact name or its exact isolated physical path. Never accept
    // the basename of an arbitrary other directory.
    return exact_string(s,expected_filename)||exact_string(s,expected_save_path);
}
static bool prepare_save_path(void) {
    char cwd[1024],real[1024];
    if(!getcwd(cwd,sizeof cwd))return false;
    int n=snprintf(expected_save_path,sizeof expected_save_path,"%s%s%s",cwd,save_suffix,expected_filename);
    if(n<0||n>=(int)sizeof expected_save_path||!realpath(expected_save_path,real)||strcmp(real,expected_save_path))return false;
    struct stat st;
    return !lstat(expected_save_path,&st)&&S_ISREG(st.st_mode)&&st.st_uid==getuid();
}
static bool exact_private_files(void) {
    // Launcher already SHA256-verifies the immutable input and trial save.
    // Re-verify bytes against its sealed reference immediately before dispatch.
    // No save data is logged; only private trial paths are opened read-only.
    if(!prepare_save_path())return false;
    int a=open(input,O_RDONLY|O_NOFOLLOW|O_CLOEXEC),b=open(expected_save_path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);
    if(a<0||b<0){if(a>=0)close(a);if(b>=0)close(b);return false;}
    struct stat x,y;bool ok=!fstat(a,&x)&&!fstat(b,&y)&&S_ISREG(x.st_mode)&&S_ISREG(y.st_mode)&&
        x.st_uid==getuid()&&y.st_uid==getuid()&&x.st_size>0&&x.st_size==y.st_size&&x.st_size<=1024*1024*1024;
    char p[65536],q[65536];off_t left=ok?x.st_size:0;
    while(ok&&left){
        size_t n=left<(off_t)sizeof p?(size_t)left:sizeof p;
        ssize_t na=read(a,p,n),nb=read(b,q,n);
        if(na!=(ssize_t)n||nb!=(ssize_t)n||!x2d_equal_bytes(p,q,n)){ok=false;break;}
        left-=(off_t)n;
    }
    if(ok){char end;ok=read(a,&end,1)==0&&read(b,&end,1)==0;}
    close(a);close(b);return ok;
}
static void *live_manager(void) {
    void*engine=*AT(void**,X2D_ENGINE_GLOBAL);
    void*baseEngine=cached_class(&engine_class,"Engine.Engine");
    void*op=cached_class(&object_prop_class,"Core.ObjectProperty");
    if(!engine||!baseEngine||!op)return NULL;
    // Engine.Engine.OnlineEventManager is original declared object property.
    void*field=property_value(engine,"Engine.Engine.OnlineEventManager",baseEngine,op,8);
    void*mgr=read_ptr(field,0);
    if(!actual_class(mgr,&manager_class,"XComOnlineEventMgr")||
       read_ptr(mgr,0)!=AT(void*,X2D_MANAGER_VTABLE))return NULL;
    // Native lookup reads OnlineSub at +0x68 and LocalUserIndex +0x70.
    // Validate the actual native class pointer and array storage before
    // allowing the engine to enumerate its original save table.
    void*online=read_ptr(mgr,0x68),*common=*AT(void**,X2D_COMMON_ONLINE_CLASS_GLOBAL);
    uint32_t user=read_u32(mgr,0x70);
    if(!online||!common||read_ptr(common,0x50)!=*AT(void**,0x364f5e0)||
       !derives(online,common)||user>3)return NULL;
    size_t array=0x190+0x138*(size_t)user;
    uint32_t count=read_u32(online,array+8),cap=read_u32(online,array+12);
    void*data=read_ptr(online,array);
    if(!count||cap<count||cap>4096||!own_region(data,(size_t)count*0xb0))return NULL;
    // Prove exactly one native enumerated name; array row count itself is not
    // the selection criterion and no UI row or index is read.
    unsigned matches=0;
    for(uint32_t i=0;i<count;i++){
        const FString*entry=(const FString*)((char*)data+(size_t)i*0xb0+0x20);
        if(!own_region(entry,sizeof *entry)||entry->count<0||entry->capacity<entry->count||
           entry->capacity>65536||(entry->count&&(!own_region(entry->data,(size_t)entry->count*2)||
             entry->data[entry->count-1])))return NULL;
        if(exact_string(entry,expected_filename))matches++;
    }
    if(matches>1){driver_refuse("driver_refused_save_identity");return NULL;}
    if(!x2d_unique_name(count,cap,matches)){diagnostic(42,"driver_manager_wait_exact_save");return NULL;}
    return mgr;
}
static bool param_shape(void*f,const char*path,const char*type,uint32_t bytes) {
    void*cache=NULL;void*cls=cached_class(&cache,type);
    void*p=exact_owned_object(path,cls,f);
    if(!p||read_u32(p,0x68)!=1||read_u32(p,0x6c)!=bytes)return false;
    uint32_t offset=read_u32(p,0x98),size=read_u16(f,0xea);
    return offset<=size&&bytes<=size-offset&&size<=512;
}
static bool manager_functions(void*mgr) {
    void*type=manager_class;
    // Runtime UFunction owner/parameter shape verified separately from native slots.
    // Return value and input/out property types are independently witnessed in
    // inspect_save_dispatch.py; native concrete addresses in verify_direct_save.py.
    void*name=event_function("XComGame.XComOnlineEventMgr.SaveNameToID",type);
    void*inverse=event_function("XComGame.XComOnlineEventMgr.SaveIDToFileName",type);
    void*version=event_function("XComGame.XComOnlineEventMgr.CheckSaveVersionRequirements",type);
    void*dlc=event_function("XComGame.XComOnlineEventMgr.CheckSaveDLCRequirements",type);
    void*load=event_function("XComGame.XComOnlineEventMgr.LoadGame",type);
    void*read=event_function("XComGame.XComOnlineEventMgr.OnReadSaveGameDataComplete",type);
    if(!type||!name||!inverse||!version||!dlc||!load||!read)return false;
    return param_shape(name,"XComGame.XComOnlineEventMgr.SaveNameToID.SaveFileName","Core.StrProperty",16)&&
        param_shape(name,"XComGame.XComOnlineEventMgr.SaveNameToID.ReturnValue","Core.IntProperty",4)&&
        param_shape(inverse,"XComGame.XComOnlineEventMgr.SaveIDToFileName.SaveID","Core.IntProperty",4)&&
        param_shape(inverse,"XComGame.XComOnlineEventMgr.SaveIDToFileName.SaveFileName","Core.StrProperty",16)&&
        param_shape(version,"XComGame.XComOnlineEventMgr.CheckSaveVersionRequirements.SaveID","Core.IntProperty",4)&&
        param_shape(version,"XComGame.XComOnlineEventMgr.CheckSaveVersionRequirements.ReturnValue","Core.BoolProperty",4)&&
        param_shape(dlc,"XComGame.XComOnlineEventMgr.CheckSaveDLCRequirements.SaveID","Core.IntProperty",4)&&
        param_shape(dlc,"XComGame.XComOnlineEventMgr.CheckSaveDLCRequirements.MissingDLC","Core.StrProperty",16)&&
        param_shape(dlc,"XComGame.XComOnlineEventMgr.CheckSaveDLCRequirements.ReturnValue","Core.BoolProperty",4)&&
        param_shape(load,"XComGame.XComOnlineEventMgr.LoadGame.SlotIndex","Core.IntProperty",4)&&
        param_shape(load,"XComGame.XComOnlineEventMgr.LoadGame.ReadSaveGameCompleteCallback","Core.DelegateProperty",32)&&
        param_shape(read,"XComGame.XComOnlineEventMgr.OnReadSaveGameDataComplete.bWasSuccessful","Core.BoolProperty",4)&&
        param_shape(read,"XComGame.XComOnlineEventMgr.OnReadSaveGameDataComplete.Filename","Core.StrProperty",16)&&
        param_shape(read,"XComGame.XComOnlineEventMgr.OnReadSaveGameDataComplete.SaveFileName","Core.StrProperty",16)&&
        read_ptr(read_ptr(mgr,0),0x3f0)==AT(void*,0x2a9260)&&
        read_ptr(read_ptr(mgr,0),0x3f8)==AT(void*,0x2a9400)&&
        read_ptr(read_ptr(mgr,0),0x400)==AT(void*,0x2a9590)&&
        read_ptr(read_ptr(mgr,0),0x408)==AT(void*,0x2a9c70);
}
static bool reverse_identity(void*mgr,int32_t id) {
    FString inverse={0};
    ((void(*)(void*,int32_t,FString*))AT(void*,0x2a9400))(mgr,id,&inverse);
    bool exact=exact_string(&inverse,expected_filename);
    release_string(&inverse);return exact;
}
static bool construct_original_delegate(void*screen,X2DDelegate*d) {
    void*fn=function("XComGame.UILoadGame.ReadSaveGameComplete",load_screen_class,4,UINT16_MAX);
    // EX_DelegateProperty (0x43) in original LoadSelectedSlot writes the
    // screen itself, its exact ReadSaveGameComplete FName and class pathname
    // produced by the original GetPathName helper. It deep-copies the path.
    // Reproduce only this verified ABI, no manufactured name or callback.
    if(!fn||!owner_event(fn,load_screen_class,"ReadSaveGameComplete"))return false;
    d->object=screen;memcpy(&d->functionName,(char*)fn+0x48,8);
    if(!d->functionName)return false;
    void*cls=read_ptr(screen,0x50);
    ((void(*)(FString*,void*,void*))AT(void*,0x12a2d0))(&d->classPath,cls,NULL);
    // Reject subclass name/receiver mismatch: original load screen only.
    bool exact=exact_string(&d->classPath,"XComGame.UILoadGame");
    if(!exact){release_string(&d->classPath);return false;}
    callback_function=fn;callback_screen=screen;callback_receiver_id=(uintptr_t)screen;callback_function_id=(uintptr_t)fn;return true;
}
static void direct_choose_save(void*screen) {
    if(driver.phase!=X2D_CLICKED||!original_load_initialised||!driver_safe_thread()||read_ptr(screen,0x50)!=load_screen_class||!own_region(screen,0x58))return;
    void*mgr=live_manager();
    if(!mgr){diagnostic(41,"driver_manager_wait_ready");return;}
    if(!manager_functions(mgr)){driver_refuse("driver_refused_functions");return;}
    uint16_t text[512];size_t len=strlen(expected_filename);
    for(size_t i=0;i<=len;i++)text[i]=(uint8_t)expected_filename[i];
    FString name={text,(int32_t)len+1,(int32_t)len+1};
    int32_t id=((int32_t(*)(void*,const FString*))AT(void*,0x2a9260))(mgr,&name);
    if(id<0){diagnostic(42,"driver_manager_wait_exact_save");return;}
    if(!reverse_identity(mgr,id)){driver_refuse("driver_refused_save_identity");return;}
    event("driver_manager_exact_roundtrip");
    if(!x2d_native_version_ok(((int32_t(*)(void*,int32_t))AT(void*,0x2a9c70))(mgr,id))){driver_refuse("driver_refused_version");return;}
    event("driver_manager_version_verified");
    FString missing={0};
    int32_t dlc=((int32_t(*)(void*,int32_t,FString*))AT(void*,0x2a9590))(mgr,id,&missing);
    // A true validation with a nonempty missing-DLC string is inconsistent.
    bool no_missing=missing.count==0||exact_string(&missing,"");
    release_string(&missing);
    if(!x2d_native_dlc_ok(dlc,no_missing)){driver_refuse("driver_refused_dlc");return;}
    event("driver_manager_dlc_verified");
    if(!exact_private_files()||!reverse_identity(mgr,id)){driver_refuse("driver_refused_save_identity");return;}
    event("driver_private_input_bytes_verified");
    X2DDelegate delegate={0};
    if(!construct_original_delegate(screen,&delegate)){driver_refuse("driver_refused_callback_abi");return;}
    event("driver_original_delegate_verified");
    driver_manager=mgr;driver_save_id=id;
    driver.phase=X2D_SELECTED;
    // Invoke verified original online manager's virtual method once. No UI list,
    // row index or input injection. Native observer checks exact ID and delegate.
    ((X2DLoadGame)read_ptr(read_ptr(mgr,0),0x398))(mgr,id,&delegate);
    release_string(&delegate.classPath);
    if(driver.phase==X2D_SELECTED)driver_refuse("driver_refused_load_dispatch");
}
static void manager_load(void*mgr,int32_t id,const X2DDelegate*delegate) {
    bool validDelegate=own_region(delegate,sizeof *delegate)&&delegate->object==callback_screen&&
        callback_function&&own_region(callback_function,0x50)&&
        !memcmp(&delegate->functionName,(char*)callback_function+0x48,8)&&
        exact_string(&delegate->classPath,"XComGame.UILoadGame");
    bool exact=driver.phase==X2D_SELECTED&&driver_safe_thread()&&mgr==driver_manager&&
        x2d_native_dispatch_matches(driver_save_id,id,true,validDelegate,
                                    id>=0&&reverse_identity(mgr,id),!manager_dispatched);
    if(!exact){driver_refuse("driver_refused_other_load");manager_load_original(mgr,id,delegate);return;}
    manager_dispatched=true;driver.phase=X2D_DISPATCHED;event("driver_load_slot_dispatched");
    // Only numerical callback identities survive native dispatch. Never
    // dereference the screen or UFunction retained before map travel.
    callback_function=NULL;callback_screen=NULL;
    manager_load_original(mgr,id,delegate);
    if(x2d_move(&driver,X2D_DISPATCHED,X2D_RETURNED))event("driver_load_slot_return");
}
static void manager_read(void*mgr,int32_t success,uint8_t user,int32_t device,const FString*friendly,const FString*filename,const FString*savefilename) {
    // Original native callback accepts the platform's actual read result.
    // Require selected native slot, both original filename arguments and same
    // manager. No manual callback, fake success, or unrelated basename.
    bool exact=manager_dispatched&&mgr==driver_manager&&driver_safe_thread()&&
        x2d_native_read_matches(driver_save_id,(int32_t)read_u32(mgr,0x88c),true,success!=0,
            exact_selected_file(filename),exact_selected_file(savefilename),!manager_read_started);
    if(!exact){driver_refuse("driver_refused_read_completion");manager_read_original(mgr,success,user,device,friendly,filename,savefilename);return;}
    manager_read_started=true;event("driver_manager_exact_read_complete");
    manager_read_original(mgr,success,user,device,friendly,filename,savefilename);
    manager_read_completed=true;event("driver_manager_read_return");
}
