#include "MGRebind.h"

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#ifdef __LP64__
typedef struct mach_header_64 mg_mach_header;
typedef struct segment_command_64 mg_segment_command;
typedef struct section_64 mg_section;
typedef struct nlist_64 mg_nlist;
#define MG_LC_SEGMENT LC_SEGMENT_64
#else
typedef struct mach_header mg_mach_header;
typedef struct segment_command mg_segment_command;
typedef struct section mg_section;
typedef struct nlist mg_nlist;
#define MG_LC_SEGMENT LC_SEGMENT
#endif

typedef struct MGRebindingNode {
    MGRebinding *items;
    size_t count;
    struct MGRebindingNode *next;
} MGRebindingNode;

static pthread_mutex_t MGLock = PTHREAD_MUTEX_INITIALIZER;
static MGRebindingNode *MGHead = NULL;
static bool MGRegistered = false;
static const void *MGSelfHeader = NULL;
static _Atomic size_t MGMatchedBindings = 0;

size_t MGRebindMatchedCount(void) {
    return atomic_load_explicit(&MGMatchedBindings, memory_order_relaxed);
}

static bool MGShouldSkipImage(const struct mach_header *header) {
    if (!header || header == MGSelfHeader) return true;
    Dl_info info;
    if (dladdr(header, &info) && info.dli_fname) {
        if (strncmp(info.dli_fname, "/System/", 8) == 0) return true;
        if (strncmp(info.dli_fname, "/usr/lib/", 9) == 0) return true;
    }
    return false;
}

static bool MGMakeWritable(void *addr, size_t len) {
    if (!len) return false;
    uintptr_t pageSize = (uintptr_t)getpagesize();
    uintptr_t start = (uintptr_t)addr & ~(pageSize - 1);
    uintptr_t end = ((uintptr_t)addr + len + pageSize - 1) & ~(pageSize - 1);
    size_t span = (size_t)(end - start);
    if (mprotect((void *)start, span, PROT_READ | PROT_WRITE) == 0) return true;
    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)start, (vm_size_t)span, 0,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    return kr == KERN_SUCCESS;
}

static void MGRebindSectionDirect(const MGRebindingNode *nodes,
                                  const mg_section *section,
                                  intptr_t slide) {
    uint32_t count = (uint32_t)(section->size / sizeof(void *));
    if (!count) return;
    void **bindings = (void **)((uintptr_t)slide + section->addr);
    bool madeWritable = false;

    for (uint32_t i = 0; i < count; i++) {
        void *current = bindings[i];
        if (!current) continue;
        for (const MGRebindingNode *node = nodes; node; node = node->next) {
            for (size_t j = 0; j < node->count; j++) {
                const MGRebinding *r = &node->items[j];
                if (!r->replaced || !*r->replaced) continue;
                if (current != *r->replaced || current == r->replacement) continue;
                if (!madeWritable) {
                    madeWritable = MGMakeWritable(bindings, (size_t)section->size);
                    if (!madeWritable) return;
                }
                bindings[i] = r->replacement;
                atomic_fetch_add_explicit(&MGMatchedBindings, 1, memory_order_relaxed);
                goto next_slot;
            }
        }
    next_slot:
        ;
    }
}

static void MGRebindSection(const MGRebindingNode *nodes,
                            const mg_section *section,
                            intptr_t slide,
                            const mg_nlist *symtab,
                            const char *strtab,
                            const uint32_t *indirectSymtab,
                            uint32_t indirectCount) {
    uint32_t count = (uint32_t)(section->size / sizeof(void *));
    if (!count) return;
    if (!symtab || !strtab || !indirectSymtab || section->reserved1 >= indirectCount) {
        MGRebindSectionDirect(nodes, section, slide);
        return;
    }
    const uint32_t *indirectIndices = indirectSymtab + section->reserved1;
    uint32_t maxIndirect = indirectCount - section->reserved1;
    void **bindings = (void **)((uintptr_t)slide + section->addr);
    bool madeWritable = false;

    for (uint32_t i = 0; i < count; i++) {
        void *current = bindings[i];
        const char *unprefixed = NULL;
        if (i < maxIndirect) {
            uint32_t symtabIndex = indirectIndices[i];
            if (symtabIndex != INDIRECT_SYMBOL_ABS && symtabIndex != INDIRECT_SYMBOL_LOCAL &&
                symtabIndex != (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) {
                uint32_t strOffset = symtab[symtabIndex].n_un.n_strx;
                const char *symName = strtab + strOffset;
                if (symName && symName[0] == '_' && symName[1] != '\0') unprefixed = symName + 1;
            }
        }

        for (const MGRebindingNode *node = nodes; node; node = node->next) {
            for (size_t j = 0; j < node->count; j++) {
                const MGRebinding *r = &node->items[j];
                bool byName = unprefixed && strcmp(unprefixed, r->name) == 0;
                bool byPtr = !byName && current && r->replaced && *r->replaced && current == *r->replaced;
                if (!byName && !byPtr) continue;
                if (current == r->replacement) goto next_entry;
                if (r->replaced && *r->replaced == NULL) *r->replaced = current;
                if (!madeWritable) {
                    madeWritable = MGMakeWritable(bindings, (size_t)section->size);
                    if (!madeWritable) return;
                }
                bindings[i] = r->replacement;
                atomic_fetch_add_explicit(&MGMatchedBindings, 1, memory_order_relaxed);
                goto next_entry;
            }
        }
    next_entry:
        ;
    }
}

static void MGRebindImage(const MGRebindingNode *nodes, const struct mach_header *header, intptr_t slide) {
    if (!nodes || MGShouldSkipImage(header)) return;

    const mg_mach_header *mh = (const mg_mach_header *)header;
    const mg_segment_command *linkedit = NULL;
    const struct symtab_command *symtabCmd = NULL;
    const struct dysymtab_command *dysymtabCmd = NULL;

    uintptr_t cursor = (uintptr_t)header + sizeof(mg_mach_header);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *cmd = (const struct load_command *)cursor;
        if (cmd->cmd == MG_LC_SEGMENT) {
            const mg_segment_command *seg = (const mg_segment_command *)cmd;
            if (strcmp(seg->segname, SEG_LINKEDIT) == 0) linkedit = seg;
        } else if (cmd->cmd == LC_SYMTAB) {
            symtabCmd = (const struct symtab_command *)cmd;
        } else if (cmd->cmd == LC_DYSYMTAB) {
            dysymtabCmd = (const struct dysymtab_command *)cmd;
        }
        cursor += cmd->cmdsize;
    }

    const mg_nlist *symtab = NULL;
    const char *strtab = NULL;
    const uint32_t *indirectSymtab = NULL;
    uint32_t indirectCount = 0;
    if (linkedit && symtabCmd && dysymtabCmd && dysymtabCmd->nindirectsyms > 0) {
        uintptr_t linkeditBase = (uintptr_t)slide + linkedit->vmaddr - linkedit->fileoff;
        symtab = (const mg_nlist *)(linkeditBase + symtabCmd->symoff);
        strtab = (const char *)(linkeditBase + symtabCmd->stroff);
        indirectSymtab = (const uint32_t *)(linkeditBase + dysymtabCmd->indirectsymoff);
        indirectCount = dysymtabCmd->nindirectsyms;
    }

    cursor = (uintptr_t)header + sizeof(mg_mach_header);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *cmd = (const struct load_command *)cursor;
        if (cmd->cmd == MG_LC_SEGMENT) {
            const mg_segment_command *seg = (const mg_segment_command *)cmd;
            bool isData = strcmp(seg->segname, SEG_DATA) == 0 ||
                          strcmp(seg->segname, "__DATA_CONST") == 0 ||
                          strcmp(seg->segname, "__AUTH_CONST") == 0 ||
                          strcmp(seg->segname, "__AUTH") == 0;
            if (isData) {
                const mg_section *sections = (const mg_section *)(cursor + sizeof(mg_segment_command));
                for (uint32_t s = 0; s < seg->nsects; s++) {
                    uint32_t type = sections[s].flags & SECTION_TYPE;
                    bool isGot = type == S_LAZY_SYMBOL_POINTERS ||
                                 type == S_NON_LAZY_SYMBOL_POINTERS ||
                                 strncmp(sections[s].sectname, "__got", 5) == 0 ||
                                 strncmp(sections[s].sectname, "__auth_got", 10) == 0;
                    if (isGot) {
                        MGRebindSection(nodes, &sections[s], slide, symtab, strtab, indirectSymtab, indirectCount);
                    }
                }
            }
        }
        cursor += cmd->cmdsize;
    }
}

static void MGImageAddedCallback(const struct mach_header *header, intptr_t slide) {
    pthread_mutex_lock(&MGLock);
    const MGRebindingNode *head = MGHead;
    pthread_mutex_unlock(&MGLock);
    MGRebindImage(head, header, slide);
}

int MGRebindSymbols(const MGRebinding *rebindings, size_t count) {
    if (!rebindings || !count) return -1;
    MGRebindingNode *node = calloc(1, sizeof(MGRebindingNode));
    if (!node) return -1;
    node->items = calloc(count, sizeof(MGRebinding));
    if (!node->items) { free(node); return -1; }
    memcpy(node->items, rebindings, count * sizeof(MGRebinding));
    node->count = count;

    // Resolve originals up front via dlsym so hooks always have a valid fallback
    // and direct GOT pointer-matching works on chained-fixups binaries.
    for (size_t i = 0; i < count; i++) {
        if (node->items[i].replaced && *node->items[i].replaced == NULL) {
            void *sym = dlsym(RTLD_DEFAULT, node->items[i].name);
            if (sym && sym != node->items[i].replacement) *node->items[i].replaced = sym;
        }
    }

    pthread_mutex_lock(&MGLock);
    if (!MGSelfHeader) {
        Dl_info selfInfo;
        if (dladdr((const void *)MGRebindSymbols, &selfInfo)) MGSelfHeader = selfInfo.dli_fbase;
    }
    node->next = MGHead;
    MGHead = node;
    bool needRegister = !MGRegistered;
    MGRegistered = true;
    pthread_mutex_unlock(&MGLock);

    if (needRegister) {
        _dyld_register_func_for_add_image(MGImageAddedCallback);
    } else {
        uint32_t imageCount = _dyld_image_count();
        for (uint32_t i = 0; i < imageCount; i++) {
            MGRebindImage(node, _dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
        }
    }
    return 0;
}
