#pragma once
#include <stddef.h>

typedef struct {
    const char *name;       // C symbol name without leading underscore
    void *replacement;      // Hook function pointer
    void **replaced;        // Optional output slot for original function pointer
} MGRebinding;

// Rebinds lazy and non-lazy symbol pointers across loaded and future non-system
// Mach-O images (fishhook-style + chained-fixups GOT pointer fallback).
int MGRebindSymbols(const MGRebinding *rebindings, size_t count);
size_t MGRebindMatchedCount(void);
