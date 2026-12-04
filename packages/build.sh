#!/bin/bash
# Builds every wheel glassjar serves, and their index, into build/wheels.
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
. "$ROOT/versions.env"
SITE="usr/local/lib/python${CPYTHON_VERSION%.*}/site-packages"
OUT="$ROOT/build/wheels"
wheel() { python3 wheel.py --python ./cross-python --strip "$ROOT/$WASI_SDK_DIR/bin/llvm-strip" "$@" "$OUT"; }
rm -rf "$OUT"

./numpy.sh
wheel build --site "$ROOT/build/numpy/install/$SITE" --name numpy --version "$NUMPY_VERSION" --package numpy
./pandas.sh
# The browser has no system time zone database.
wheel build --site "$ROOT/build/pandas/install/$SITE" --name pandas --version "$PANDAS_VERSION" --package pandas --require tzdata
# What throws C++ exceptions is linked against these.
./libcxx.sh
./contourpy.sh
wheel build --site "$ROOT/build/contourpy/install/$SITE" --name contourpy --version "$CONTOURPY_VERSION" --package contourpy
./kiwisolver.sh
wheel build --site "$ROOT/build/kiwisolver/install/$SITE" --name kiwisolver --version "$KIWISOLVER_VERSION" --package kiwisolver
./pillow.sh
wheel build --site "$ROOT/build/pillow/install/$SITE" --name pillow --version "$PILLOW_VERSION" --package PIL
./matplotlib.sh
wheel build --site "$ROOT/build/matplotlib/install/$SITE" --name matplotlib --version "$MATPLOTLIB_VERSION" \
  --package matplotlib --package mpl_toolkits --package pylab.py --package glassjar_plot.py --build "$MATPLOTLIB_BUILD"
# Pure-Python packages those need, repacked so they too come with bytecode.
for release in "python-dateutil==$DATEUTIL_VERSION" "tzdata==$TZDATA_VERSION" "cycler==$CYCLER_VERSION" \
    "fonttools==$FONTTOOLS_VERSION" "packaging==$PACKAGING_VERSION" "pyparsing==$PYPARSING_VERSION"; do
  wheel repack "$release"
done
wheel index
