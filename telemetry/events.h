#ifndef XCOM_BENCHMARK_EVENTS_H
#define XCOM_BENCHMARK_EVENTS_H
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#define X2B_MAX_EVENTS 1024
// A deliberately narrow set of event identifiers; no arguments, paths or save contents.
static inline bool x2b_exact_input(const uint16_t *chars,int32_t count,int32_t capacity,const char *expected) {
    if (!chars || !expected || count<1 || capacity<count || count>1024) return false;
    size_t n=0;
    for(;expected[n];n++) if(n>=1023 || (unsigned char)expected[n]>=128) return false;
    if((size_t)count != n+1 || chars[n]!=0) return false;
    for(size_t i=0;i<n;i++) if(chars[i]!=(uint16_t)(unsigned char)expected[i])return false;
    return true;
}
static inline bool x2b_slot_matches(uintptr_t slot,uintptr_t adjustor,uintptr_t expected,bool memberPointer) {
    return slot==expected && (!memberPointer || adjustor==0);
}
#endif
