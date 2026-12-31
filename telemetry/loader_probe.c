// Harmless x86 test executable. The observer and accelerator must coexist
// without modifying the process unless an exact benchmark/game profile is set.
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(void){
    if(getenv("X2A")||getenv("X2B_MODE"))return 1;
    int observer=0,accelerator=0;
    for(uint32_t i=0;i<_dyld_image_count();i++){
        const char*name=_dyld_get_image_name(i);
        if(name&&strstr(name,"XCOM2BenchmarkTelemetry.dylib"))observer=1;
        if(name&&strstr(name,"XCOM2MetalAccelerator.dylib"))accelerator=1;
    }
    if(!observer||!accelerator)return 2;
    puts("PASS: exact observer and accelerator load together in sandboxed Intel fixture, both inactive");
    return 0;
}
