/* dlopen and friends, taken from whoever loads the program: only the loader can add a
   library to a running program. These replace the stubs of the SDK's libdl, which fail. */
#include <dlfcn.h>
#define LOADER(name) __attribute__((import_module("env"), import_name(#name)))

LOADER(dlopen) void *loader_dlopen(const char *, int);
LOADER(dlsym) void *loader_dlsym(void *, const char *);
LOADER(dlerror) char *loader_dlerror(void);
LOADER(dlclose) int loader_dlclose(void *);

void *dlopen(const char *file, int mode) { return loader_dlopen(file, mode); }
void *dlsym(void *restrict handle, const char *restrict name) { return loader_dlsym(handle, name); }
char *dlerror(void) { return loader_dlerror(); }
int dlclose(void *handle) { return loader_dlclose(handle); }

/* The libraries linked into this program, for the loader: a shared library that names one
   of them as needed gets this program's copy. PROVIDES is their names, separated by spaces. */
__asm__(".section .custom_section.provides,\"\",@\n.ascii \"" PROVIDES "\"\n");
