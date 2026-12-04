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
# Pure-Python packages those need, repacked so they too come with bytecode.
wheel repack "python-dateutil==$DATEUTIL_VERSION"
wheel repack "tzdata==$TZDATA_VERSION"
wheel index
