#!/bin/bash
# Builds libc++, libc++abi and libunwind as shared libraries with C++ exceptions, into
# build/libcxx. The WASI SDK ships them with exceptions only as static, fixed-address
# archives, which cannot be linked into a shared module. Configured as the SDK configures
# its own (cmake/wasi-sdk-sysroot.cmake), with position-independent code and shared
# libraries on. Needs cmake.
. "$(dirname "$0")/cross.sh"
LLVM="$ROOT/deps/llvm"
if [ ! -d "$LLVM" ]; then
  git -c advice.detachedHead=false clone -q --depth 1 --filter=blob:none --sparse --branch "llvmorg-$LLVM_VERSION" https://github.com/llvm/llvm-project.git "$LLVM"
  git -C "$LLVM" sparse-checkout set libcxx libcxxabi libunwind runtimes cmake llvm/cmake llvm/utils/llvm-lit libc third-party
fi
[ "$(git -C "$LLVM" rev-parse HEAD)" = "$LLVM_COMMIT" ] || { echo "deps/llvm is not LLVM $LLVM_VERSION ($LLVM_COMMIT)" >&2; exit 1; }
git -C "$LLVM" checkout -q -- .
edit() { # file, then sed's arguments
  local file="$LLVM/$1"; shift
  sed -i.orig "$@" "$file" && rm "$file.orig"
}
# libunwind exports with __declspec on anything that is not ELF or Mach-O; WebAssembly
# takes visibility attributes like those two.
edit libunwind/src/config.h 's/#if !defined(__ELF__) && !defined(__MACH__) && !defined(_AIX)$/#if !defined(__ELF__) \&\& !defined(__MACH__) \&\& !defined(_AIX) \&\& !defined(__wasm__)/'
# Compiled code calls these two from every landing pad, so a shared libunwind has to export them.
edit libunwind/src/Unwind-wasm.c \
  -e 's/^thread_local struct _Unwind_LandingPadContext __wasm_lpad_context;/_LIBUNWIND_EXPORT thread_local struct _Unwind_LandingPadContext __wasm_lpad_context;/' \
  -e 's/^_Unwind_Reason_Code _Unwind_CallPersonality(void \*exception_ptr) {/_LIBUNWIND_EXPORT _Unwind_Reason_Code _Unwind_CallPersonality(void *exception_ptr) {/'
# So does libc++abi, with the function every landing pad names as its personality.
edit libcxxabi/src/cxa_personality.cpp 's/^_Unwind_Reason_Code __gxx_personality_wasm0$/_LIBCXXABI_FUNC_VIS _Unwind_Reason_Code __gxx_personality_wasm0/'
[ "$(git -C "$LLVM" diff --numstat | wc -l)" -eq 3 ] || { echo "the patches no longer apply to LLVM $LLVM_VERSION" >&2; exit 1; }

FLAGS="--target=wasm32-wasip1 --sysroot $SDK/share/wasi-sysroot -fwasm-exceptions -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_MMAN -ffile-prefix-map=$ROOT=/build"
rm -rf "$BUILD/libcxx" "$BUILD/libcxx-build"
{ cmake -G Ninja -S "$LLVM/runtimes" -B "$BUILD/libcxx-build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=WASI -DCMAKE_SYSTEM_PROCESSOR=wasm32 \
  -DCMAKE_C_COMPILER="$SDK/bin/clang" -DCMAKE_CXX_COMPILER="$SDK/bin/clang++" \
  -DCMAKE_AR="$SDK/bin/llvm-ar" -DCMAKE_RANLIB="$SDK/bin/llvm-ranlib" \
  -DCMAKE_C_COMPILER_TARGET=wasm32-wasip1 -DCMAKE_CXX_COMPILER_TARGET=wasm32-wasip1 \
  -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON \
  -DCMAKE_INSTALL_PREFIX="$BUILD/libcxx" \
  -DLLVM_ENABLE_RUNTIMES="libunwind;libcxx;libcxxabi" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DLIBCXX_ENABLE_THREADS=ON -DLIBCXX_HAS_PTHREAD_API=ON \
  -DLIBCXX_HAS_EXTERNAL_THREAD_API=OFF -DLIBCXX_HAS_WIN32_THREAD_API=OFF \
  -DLLVM_COMPILER_CHECKED=ON \
  -DLIBCXX_ENABLE_SHARED=ON -DLIBCXX_ENABLE_EXCEPTIONS=ON -DLIBCXX_ENABLE_FILESYSTEM=ON \
  -DLIBCXX_ENABLE_ABI_LINKER_SCRIPT=OFF -DLIBCXX_CXX_ABI=libcxxabi \
  -DLIBCXX_HAS_MUSL_LIBC=OFF -DLIBCXX_ABI_VERSION=2 \
  -DLIBCXXABI_ENABLE_EXCEPTIONS=ON -DLIBCXXABI_ENABLE_SHARED=ON \
  -DLIBCXXABI_SILENT_TERMINATE=ON -DLIBCXXABI_ENABLE_THREADS=ON -DLIBCXXABI_HAS_PTHREAD_API=ON \
  -DLIBCXXABI_HAS_EXTERNAL_THREAD_API=OFF -DLIBCXXABI_HAS_WIN32_THREAD_API=OFF \
  -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
  -DLIBUNWIND_ENABLE_SHARED=ON -DLIBUNWIND_ENABLE_THREADS=ON -DLIBUNWIND_USE_COMPILER_RT=ON \
  -DLIBUNWIND_INCLUDE_TESTS=OFF \
  -DUNIX=ON \
  -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_ASM_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="-Wl,--unresolved-symbols=import-dynamic --no-wasm-opt" \
  -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
  && ninja -C "$BUILD/libcxx-build" install
} > "$BUILD/libcxx.log" 2>&1 || { tail -30 "$BUILD/libcxx.log"; exit 1; }
echo "libc++, libc++abi and libunwind installed into build/libcxx"
