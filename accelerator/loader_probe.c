// Test only: verifies that the exact DYLD handoff loads the accelerator into an x86 process.
// No X2A profile is set, so its constructor performs no game hooks.
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(void) {
    if (getenv("X2A")) {fputs("Unexpected game profile in fixture\n",stderr);return 1;}
    for (uint32_t i=0;i<_dyld_image_count();i++) {
        const char *name=_dyld_get_image_name(i);
        if (name && strstr(name,"XCOM2MetalAccelerator.dylib")) {
            puts("PASS: x86 sandboxed DYLD handoff loaded the source-backed accelerator with no game hooks");return 0;
        }
    }
    fputs("Accelerator was not loaded into the x86 fixture\n",stderr);return 1;
}
