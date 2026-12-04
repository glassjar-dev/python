#!/bin/bash
# Builds pandas into build/pandas/install, against the numpy of numpy.sh.
. "$(dirname "$0")/cross.sh"
sdist pandas "$PANDAS_VERSION" "$PANDAS_SHA256"
# pandas' build asks the build python where numpy's headers are, and Cython for numpy's
# declarations (numpy/__init__.pxd). That numpy is a WASI build the build machine cannot
# import, so a stand-in numpy answers the first and a cython with a search path the second.
mkdir -p "$BUILD/pandas/stub/numpy"
echo "get_include = lambda: '$NUMPY/numpy/_core/include'" > "$BUILD/pandas/stub/numpy/__init__.py"
printf '#!/bin/sh\nexec "%s" -I "%s" "$@"\n' "$TOOLS/bin/cython" "$NUMPY" > "$BUILD/pandas/stub/cython"
chmod +x "$BUILD/pandas/stub/cython"
export PATH="$BUILD/pandas/stub:$PATH"
# versioneer, which names the version, comes from the tools.
export PYTHONPATH="$BUILD/pandas/stub:$(echo "$TOOLS"/lib/python*/site-packages)"
build pandas
