// Source-owned transition rules; fixture tested independently of the game.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>
typedef enum { X2D_WAIT_SHELL, X2D_CLICKED, X2D_LIST_READY, X2D_SELECTED, X2D_DISPATCHED, X2D_RETURNED, X2D_QUIT, X2D_REFUSED } X2DPhase;
typedef struct {X2DPhase phase; bool finished,hud;} X2DState;
static inline bool x2d_move(X2DState *s,X2DPhase before,X2DPhase next){if(s->phase!=before)return false;s->phase=next;return true;}
static inline bool x2d_can_quit(const X2DState*s){return s->phase==X2D_RETURNED&&s->finished&&s->hud;}

// Native online save table permits multiple entries, but the exact
// selected filename must appear once. IDs are opaque engine values.
static inline bool x2d_unique_name(uint32_t count,uint32_t capacity,uint32_t matches){
    return count>0&&capacity>=count&&capacity<=4096&&matches==1;
}
static inline bool x2d_equal_bytes(const void*a,const void*b,size_t n){
    return a&&b&&n&&memcmp(a,b,n)==0;
}
static inline bool x2d_native_dispatch_matches(int32_t expected,int32_t got,bool receiver,bool delegate,bool inverse,bool once){
    return expected>=0&&expected==got&&receiver&&delegate&&inverse&&once;
}
static inline bool x2d_native_read_matches(int32_t expected,int32_t got,bool receiver,bool success,bool filename,bool savefilename,bool once){
    return expected>=0&&expected==got&&receiver&&success&&filename&&savefilename&&once;
}
static inline bool x2d_native_version_ok(int32_t value){return value!=0;}
static inline bool x2d_native_dlc_ok(int32_t value,bool noMissing){return value!=0&&noMissing;}

// Testable structural guard. Only known class objects in a bounded superclass
// chain may be matched; the engine adapter checks the actual class/owner FNames.
typedef void *(*X2DReadClass)(void *context,void *classObject);
typedef bool (*X2DMatchClass)(void *context,void *classObject);
static inline void *x2d_class_chain(void *context,void *start,void *meta,X2DReadClass type,X2DReadClass parent,X2DMatchClass match){
    if(!meta||!type||!parent||!match)return NULL;
    void*c=start;for(unsigned i=0;c&&i<32;i++){if(type(context,c)!=meta)return NULL;if(match(context,c))return c;void*next=parent(context,c);if(next==c)return NULL;c=next;}return NULL;
}
static inline bool x2d_first_diagnostic(uint64_t*bits,unsigned bit){if(!bits||bit>=64||(*bits&(UINT64_C(1)<<bit)))return false;*bits|=UINT64_C(1)<<bit;return true;}
