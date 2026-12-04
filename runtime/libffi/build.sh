#!/bin/bash
# Builds libffi for wasm32-wasip1 into build/libffi: upstream libffi's portable part with
# the backend in ffi.c. Upstream's own WebAssembly backend needs Emscripten's JavaScript.
set -e
cd "$(dirname "$0")"
ROOT="$(cd ../.. && pwd)"
. "$ROOT/versions.env"
SDK="$ROOT/$WASI_SDK_DIR"
SRC="$ROOT/deps/libffi"
OUT="$ROOT/build/libffi"
mkdir -p "$ROOT/deps"
[ -f "$SRC.tar.gz" ] || curl -sSL "https://github.com/libffi/libffi/releases/download/v$LIBFFI_VERSION/libffi-$LIBFFI_VERSION.tar.gz" -o "$SRC.tar.gz"
echo "$LIBFFI_SHA256  $SRC.tar.gz" | shasum -a 256 -c -
rm -rf "$SRC" "$OUT" && mkdir -p "$SRC" "$OUT" && tar xzf "$SRC.tar.gz" -C "$SRC" --strip-components=1

# What upstream's configure would write.
sed -e "s/@VERSION@/$LIBFFI_VERSION/" -e 's/@TARGET@/WASM32/' -e 's/@HAVE_LONG_DOUBLE@/1/' \
    -e 's/@FFI_EXEC_TRAMPOLINE_TABLE@/0/' -e "s/@FFI_VERSION_STRING@/$LIBFFI_VERSION/" \
    -e "s/@FFI_VERSION_NUMBER@/$LIBFFI_VERSION_NUMBER/" "$SRC/include/ffi.h.in" > "$OUT/ffi.h"
cp ffitarget.h "$OUT/"
cat > "$OUT/fficonfig.h" <<'CONFIG'
#define HAVE_ALLOCA_H 1
#define STDC_HEADERS 1
#define HAVE_MEMCPY 1
#define HAVE_LONG_DOUBLE 1
#define FFI_HIDDEN __attribute__((visibility("hidden")))
CONFIG

CC=("$SDK/bin/clang" "--sysroot=$SDK/share/wasi-sysroot" --target=wasm32-wasip1 -O2 -fPIC "-I$OUT" "-I$SRC/include")
for source in "$SRC/src/prep_cif.c" "$SRC/src/types.c" ffi.c; do
    "${CC[@]}" -c "$source" -o "$OUT/$(basename "$source" .c).o"
done
"$SDK/bin/llvm-ar" rcs "$OUT/libffi.a" "$OUT"/*.o
