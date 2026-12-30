/* Freestanding Mojo ABI for POSIX targets. Include in one translation unit. */
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

void *KGEN_CompilerRT_AlignedAlloc(size_t alignment, size_t size) {
    // A byte buffer can request alignment 1. posix_memalign requires at
    // least pointer alignment, which also satisfies these smaller requests.
    if (alignment < sizeof(void *)) alignment = sizeof(void *);
    void *result = NULL;
    return posix_memalign(&result, alignment, size) == 0 ? result : NULL;
}

void KGEN_CompilerRT_AlignedFree(void *pointer) {
    free(pointer);
}

// Recoverable Mojo errors request a trace too. Zero frames means unavailable.
int64_t KGEN_CompilerRT_GetStackTrace(void **frames, int64_t skip) {
    (void)skip;
    *frames = NULL;
    return 0;
}

int KGEN_CompilerRT_fprintf(uintptr_t stream, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vfprintf((FILE *)stream, format, args);
    va_end(args);
    return result;
}
