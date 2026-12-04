#!/bin/bash
# Builds matplotlib into build/matplotlib/install, with the FreeType, HarfBuzz, libraqm and
# qhull its build downloads and checks. Its C++ throws: see libcxx.sh.
. "$(dirname "$0")/cross.sh"
sdist matplotlib "$MATPLOTLIB_VERSION" "$MATPLOTLIB_SHA256"
# setuptools_scm, which names the version, comes from the tools.
export WASI_EXCEPTIONS=1 PYTHONPATH="$TOOLS_SITE"
build matplotlib --cross-file "$BUILD/cxx.cross" -Db_ndebug=if-release -Db_lto=false -Dmacosx=false
# The backend that shows figures in glassjar's terminal (MPLBACKEND=module://glassjar_plot).
cp glassjar_plot.py "$BUILD/matplotlib/install/$SITE/"
