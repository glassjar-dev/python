#!/bin/bash
# Builds kiwisolver into build/kiwisolver/install: one extension module, compiled directly
# (its setup.py only knows the build machine's compiler). Its C++ throws: see libcxx.sh.
. "$(dirname "$0")/cross.sh"
sdist kiwisolver "$KIWISOLVER_VERSION" "$KIWISOLVER_SHA256"
SRC="$BUILD/kiwisolver/src"
OUT="$BUILD/kiwisolver/install/$SITE/kiwisolver"
mkdir -p "$OUT" "$BUILD/kiwisolver/build"
python3 kiwisolver.py "$SRC/py/src"
export WASI_EXCEPTIONS=1
{
for source in "$SRC"/py/src/*.cpp; do
  ./wasi-c++ -O2 -std=c++14 -fvisibility=hidden "${PYFLAGS[@]}" "-I$SRC" "-I$("$TOOLS/bin/python" -c 'import cppy; print(cppy.get_include())')" \
    -c "$source" -o "$BUILD/kiwisolver/build/$(basename "$source" .cpp).o"
done
./wasi-c++ -shared "$BUILD"/kiwisolver/build/*.o -o "$OUT/_cext.$SOABI.so"
cp "$SRC"/py/kiwisolver/* "$OUT/"
} > "$BUILD/kiwisolver/build.log" 2>&1 || { tail -30 "$BUILD/kiwisolver/build.log"; exit 1; }
echo "kiwisolver installed into build/kiwisolver/install"
