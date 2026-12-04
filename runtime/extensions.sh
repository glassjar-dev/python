#!/bin/bash
# Builds the standard-library modules the program loads on demand, as shared modules in
# build/lib-dynload. Everything else in the standard library is linked into python.wasm.
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
. "$ROOT/versions.env"
SDK="$ROOT/$WASI_SDK_DIR"
M="$ROOT/cpython/Modules"
FFI="$ROOT/build/libffi"
OUT="$ROOT/build/lib-dynload"
TAG="$(echo "${CPYTHON_VERSION%.*}" | tr -d .)"                 # 315
# -fmacro-prefix-map: assertions name their file, and must not name this checkout.
# --no-wasm-opt: clang would run a wasm-opt it finds on the PATH, and not every machine has one.
CC=("$SDK/bin/clang" "--sysroot=$SDK/share/wasi-sysroot" --target=wasm32-wasip1 -O2 -fPIC -shared --no-wasm-opt
    -Wl,--unresolved-symbols=import-dynamic -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID
    -D_WASI_EMULATED_PROCESS_CLOCKS -DPy_BUILD_CORE_MODULE "-fmacro-prefix-map=$ROOT=/build"
    "-I$ROOT/cpython/Include" "-I$ROOT/cpython/Include/internal" "-I$ROOT/cpython/cross-build/wasm32-wasip1")
module() { # name, then sources, libraries and flags
    local name="$1"; shift
    "${CC[@]}" "$@" -o "$OUT/$name.cpython-$TAG-wasm32-wasi.so"
}
rm -rf "$OUT" && mkdir -p "$OUT"
# mmap over WASI's emulation (anonymous maps, and files read into memory).
module mmap -D_WASI_EMULATED_MMAN "$M/mmapmodule.c" -lwasi-emulated-mman
# ctypes, on the libffi of runtime/libffi.
module _ctypes -DHAVE_FFI_PREP_CIF_VAR=1 -DHAVE_FFI_PREP_CLOSURE_LOC=1 -DHAVE_FFI_CLOSURE_ALLOC=1 "-I$FFI" \
    "$M"/_ctypes/{_ctypes,callbacks,callproc,stgdict,cfield}.c "$FFI/libffi.a" -ldl
