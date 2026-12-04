#!/bin/bash
# Builds numpy into build/numpy/install, without BLAS (its own lapack_lite) or SIMD dispatch.
. "$(dirname "$0")/cross.sh"
sdist numpy "$NUMPY_VERSION" "$NUMPY_SHA256"
# numpy builds only with the meson its source carries.
meson() { "$TOOLS/bin/python" "$BUILD/numpy/src/vendored-meson/meson/meson.py" "$@"; }
build numpy -Dallow-noblas=true -Ddisable-optimization=true
# numpy records how it was built; without this checkout's path, as in the standard library.
sed -i.orig "s#$ROOT#/build#g" "$NUMPY/numpy/__config__.py" && rm "$NUMPY/numpy/__config__.py.orig"
