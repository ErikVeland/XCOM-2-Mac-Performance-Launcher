#include "events.h"
#include "driver_state.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
typedef struct ClassFixture {void*type;struct ClassFixture*parent;const char*package,*name;} ClassFixture;
static void *fixture_type(void*context,void*c){(void)context;return ((ClassFixture*)c)->type;}
static void *fixture_parent(void*context,void*c){(void)context;return ((ClassFixture*)c)->parent;}
static bool fixture_match(void*context,void*c){ClassFixture*f=c;return !strcmp(f->package,"XComGame")&&!strcmp(f->name,context?(const char*)context:"UIShell");}
int main(void){
    const uint16_t path[]={'/','t','e','s','t',0};
    assert(x2b_exact_input(path,6,6,"/test"));
    assert(!x2b_exact_input(path,6,6,"/other"));
    assert(!x2b_exact_input(path,5,6,"/test"));
    assert(!x2b_exact_input(path,6,5,"/test"));
    assert(!x2b_exact_input(path,6,6,"/t\xc3\xa9st"));
    assert(x2b_slot_matches(7,0,7,true));
    assert(!x2b_slot_matches(7,1,7,true));
    assert(!x2b_slot_matches(8,0,7,true));
    assert(x2b_slot_matches(7,2,7,false));
    X2DState d={0};assert(!x2d_can_quit(&d));assert(!x2d_move(&d,X2D_LIST_READY,X2D_SELECTED));
    assert(x2d_move(&d,X2D_WAIT_SHELL,X2D_CLICKED));assert(x2d_move(&d,X2D_CLICKED,X2D_LIST_READY));assert(x2d_move(&d,X2D_LIST_READY,X2D_SELECTED));assert(x2d_move(&d,X2D_SELECTED,X2D_DISPATCHED));assert(x2d_move(&d,X2D_DISPATCHED,X2D_RETURNED));
    d.finished=true;assert(!x2d_can_quit(&d));d.hud=true;assert(x2d_can_quit(&d));d.phase=X2D_REFUSED;assert(!x2d_can_quit(&d));
    assert(x2d_unique_name(3,8,1));assert(x2d_unique_name(1,1,1));
    assert(!x2d_unique_name(0,0,0));assert(!x2d_unique_name(3,8,0));assert(!x2d_unique_name(3,8,2));assert(!x2d_unique_name(3,2,1));assert(!x2d_unique_name(3,4097,1));
    assert(x2d_equal_bytes("test","test",4));assert(!x2d_equal_bytes("test","tESt",4));assert(!x2d_equal_bytes("test","test",0));
    assert(x2d_native_version_ok(1));assert(!x2d_native_version_ok(0));
    assert(x2d_native_dlc_ok(1,true));assert(!x2d_native_dlc_ok(0,true));assert(!x2d_native_dlc_ok(1,false));
    assert(x2d_native_dispatch_matches(19,19,true,true,true,true));
    assert(!x2d_native_dispatch_matches(-1,-1,true,true,true,true));
    assert(!x2d_native_dispatch_matches(19,20,true,true,true,true));
    assert(!x2d_native_dispatch_matches(19,19,false,true,true,true));
    assert(!x2d_native_dispatch_matches(19,19,true,false,true,true));
    assert(!x2d_native_dispatch_matches(19,19,true,true,false,true));
    assert(!x2d_native_dispatch_matches(19,19,true,true,true,false));
    assert(x2d_native_read_matches(19,19,true,true,true,true,true));
    assert(!x2d_native_read_matches(19,20,true,true,true,true,true));
    assert(!x2d_native_read_matches(19,19,true,false,true,true,true));
    assert(!x2d_native_read_matches(19,19,true,true,false,true,true));
    assert(!x2d_native_read_matches(19,19,true,true,true,false,true));
    assert(!x2d_native_read_matches(19,19,true,true,true,true,false));
    int meta=1,other=2;
    ClassFixture shell={&meta,NULL,"XComGame","UIShell"},extension={&meta,&shell,"Mod","MyShell"},wrong={&meta,NULL,"Mod","UIShell"},invalid={&other,&shell,"Mod","MyShell"},cycle={&meta,NULL,"Mod","Other"};
    cycle.parent=&cycle;
    assert(x2d_class_chain(NULL,&extension,&meta,fixture_type,fixture_parent,fixture_match)==&shell);
    assert(!x2d_class_chain(NULL,&wrong,&meta,fixture_type,fixture_parent,fixture_match));
    assert(!x2d_class_chain(NULL,&invalid,&meta,fixture_type,fixture_parent,fixture_match));
    assert(!x2d_class_chain(NULL,&cycle,&meta,fixture_type,fixture_parent,fixture_match));
    ClassFixture panel={&meta,NULL,"XComGame","UIPanel"},button={&meta,&panel,"XComGame","UIButton"},menuButton={&meta,&button,"XComGame","UIX2MenuButton"},wrongButton={&meta,&panel,"Mod","UIX2MenuButton"};
    assert(x2d_class_chain("UIButton",&menuButton,&meta,fixture_type,fixture_parent,fixture_match)==&button);
    assert(x2d_class_chain("UIX2MenuButton",&menuButton,&meta,fixture_type,fixture_parent,fixture_match)==&menuButton);
    assert(!x2d_class_chain("UIButton",&wrongButton,&meta,fixture_type,fixture_parent,fixture_match));
    assert(!x2d_class_chain("UIX2MenuButton",&wrongButton,&meta,fixture_type,fixture_parent,fixture_match));
    uint64_t diagnostics=0;assert(x2d_first_diagnostic(&diagnostics,5));assert(!x2d_first_diagnostic(&diagnostics,5));assert(x2d_first_diagnostic(&diagnostics,40));assert(!x2d_first_diagnostic(&diagnostics,40));assert(!x2d_first_diagnostic(&diagnostics,64));
    puts("PASS: input identity, native table validation and driver transition gate");
}
