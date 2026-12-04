#!/bin/bash
# Builds pillow into build/pillow/install: its imaging modules, compiled directly (its
# setup.py probes the build machine), with zlib compiled in for PNG. No JPEG, FreeType,
# WebP or the rest.
. "$(dirname "$0")/cross.sh"
sdist pillow "$PILLOW_VERSION" "$PILLOW_SHA256"
SRC="$BUILD/pillow/src/src"
OBJ="$BUILD/pillow/build"
OUT="$BUILD/pillow/install/$SITE/PIL"
ZLIB="$ROOT/deps/zlib"      # unpacked by build-deps.sh
FLAGS=(-O2 -fvisibility=hidden "${PYFLAGS[@]}")
mkdir -p "$OBJ/z" "$(dirname "$OUT")"
{
for name in adler32 crc32 deflate inflate inffast inftrees trees zutil; do
  ./wasi-cc "${FLAGS[@]}" -c "$ZLIB/$name.c" -o "$OBJ/z/$name.o"
done
# libImaging's sources are the ones setup.py lists.
sources=$(python3 -c "
import re, sys
listed = re.search(r'_LIB_IMAGING = \((.*?)\n\)', open(sys.argv[1] + '/../setup.py').read(), re.S).group(1)
print(' '.join('%s/libImaging/%s.c' % (sys.argv[1], name) for name in re.findall(r'\"(\w+)\"', listed)))" "$SRC")
for source in "$SRC/_imaging.c" "$SRC"/{decode,encode,map,display,outline,path}.c "$SRC/libImaging/Mode.c" $sources; do
  ./wasi-cc "${FLAGS[@]}" -Wcast-function-type-mismatch -DHAVE_LIBZ "-DPILLOW_VERSION=\"$PILLOW_VERSION\"" "-I$ZLIB" "-I$SRC/libImaging" \
    -c "$source" -o "$OBJ/$(basename "$source" .c).o"
done
cp -R "$SRC/PIL" "$OUT"
./wasi-cc -shared "$OBJ"/*.o "$OBJ"/z/*.o -o "$OUT/_imaging.$SOABI.so"
for module in _imagingmath _imagingmorph; do
  ./wasi-cc "${FLAGS[@]}" -Wcast-function-type-mismatch "-I$SRC/libImaging" -shared "$SRC/$module.c" "$OBJ/Mode.o" -o "$OUT/$module.$SOABI.so"
done
} > "$BUILD/pillow/build.log" 2>&1 || { tail -30 "$BUILD/pillow/build.log"; exit 1; }
echo "pillow installed into build/pillow/install"
