#pragma once
#include <stddef.h>

typedef struct {
    const char *name;       // C symbol name without leading underscore
    void *replacement;      // Hook function pointer
    void **replaced;        // Optional output slot for original function pointer
} MGRebinding;

// Rebinds lazy and non-lazy symbol pointers across loaded and future non-system
// Mach-O images (fishhook-style, safe on jailed iOS without code patching).
int MGRebindSymbols(const MGRebinding *rebindings, size_t count);
