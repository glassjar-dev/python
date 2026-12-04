/* libffi target for WebAssembly without JavaScript (wasm32-wasi). See ffi.c. */
#ifndef LIBFFI_TARGET_H
#define LIBFFI_TARGET_H

#ifndef LIBFFI_H
#error "Please do not include ffitarget.h directly into your source.  Use ffi.h instead."
#endif

typedef unsigned long ffi_arg;
typedef signed long ffi_sarg;

typedef enum ffi_abi {
  FFI_FIRST_ABI = 0,
  FFI_WASM32,
  FFI_LAST_ABI,
  FFI_DEFAULT_ABI = FFI_WASM32
} ffi_abi;

#define FFI_CLOSURES 1
/* A closure's code is a slot in the function table; the slot's index is kept here. */
#define FFI_TRAMPOLINE_SIZE 4
#define FFI_NATIVE_RAW_API 0
#define FFI_TARGET_SPECIFIC_VARIADIC 1
#define FFI_TARGET_HAS_COMPLEX_TYPE 1
/* The number of named arguments, and the function that calls with this signature. */
#define FFI_EXTRA_CIF_FIELDS \
  unsigned nfixedargs;       \
  void (*call)(void (*)(void), void *, void *)

#endif
