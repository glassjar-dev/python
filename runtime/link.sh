#!/bin/bash
# Links build/python.wasm: CPython as an ordinary fixed-address WASI program (the objects
# and flags of CPython's own WASI build) that can also host shared libraries. It exports
# its own symbols and all of libc, its function table and stack pointer, and takes dlopen
# from its loader. Extension modules are position-independent shared modules; the program
# is not, so it runs at the speed of a static build.
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
. "$ROOT/versions.env"
SDK="$ROOT/$WASI_SDK_DIR"
LIB="$SDK/share/wasi-sysroot/lib/wasm32-wasip1"
BUILD="$ROOT/cpython/cross-build/wasm32-wasip1"
OUT="$ROOT/build"
# What a shared library may expect from these libraries is what their shared builds export.
PROVIDED=(libc libwasi-emulated-signal libwasi-emulated-getpid libwasi-emulated-process-clocks libwasi-emulated-mman)
mkdir -p "$OUT"

(cd "$LIB" && node -e '
  const names = new Set();
  for (const file of process.argv.slice(1))
    for (const { name } of WebAssembly.Module.exports(new WebAssembly.Module(require("fs").readFileSync(file))))
      if (!name.startsWith("__wasm_") && name !== "_initialize") names.add(name);
  console.log([...names].map((name) => `--undefined=${name}\n--export-if-defined=${name}`).join("\n"));
' "${PROVIDED[@]/%/.so}") > "$OUT/provided.rsp"

provides="$(printf '%s.so ' "${PROVIDED[@]}" libdl)"
"$SDK/bin/clang" "--sysroot=$SDK/share/wasi-sysroot" --target=wasm32-wasip1 -O2 "-DPROVIDES=\"${provides% }\"" \
    -c dl-import.c -o "$OUT/dl-import.o"
# CPython's own link line, with its output and libdl replaced.
link="$(make -C "$BUILD" -n -W Programs/python.o python.wasm | grep -e '-o python.wasm')"
link="${link/-o python.wasm/-o $OUT/python.wasm}"
link="${link/-ldl/$OUT/dl-import.o}"
# The build tree may have moved since it was configured: point its paths at this checkout.
configured="${link%%/wasi-sdk-*}"
link="${link//$configured/$ROOT}"
cd "$BUILD"
# libc's shared build formats long doubles; its static one only with this library.
eval "$link" -Wl,--export-dynamic -Wl,--export-table -Wl,--growable-table \
    -Wl,--export=__stack_pointer -lwasi-emulated-mman -lc-printscan-long-double "-Wl,@$OUT/provided.rsp"
