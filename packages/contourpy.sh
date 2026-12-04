#!/bin/bash
# Builds contourpy into build/contourpy/install. Its C++ throws: see libcxx.sh.
. "$(dirname "$0")/cross.sh"
sdist contourpy "$CONTOURPY_VERSION" "$CONTOURPY_SHA256"
export WASI_EXCEPTIONS=1 PYTHONPATH="$TOOLS_SITE"
build contourpy --cross-file "$BUILD/cxx.cross" -Db_ndebug=if-release -Db_lto=false -Dwerror=false
# contourpy records how it was built; without this checkout's path, as numpy.
CONFIG="$BUILD/contourpy/install/$SITE/contourpy/util/_build_config.py"
sed -i.orig "s#$ROOT#/build#g" "$CONFIG" && rm "$CONFIG.orig"
