# What the builds of compiled packages share; numpy.sh and pandas.sh source it.
# A package is built with meson for the WASI SDK and installed under build/<name>/install,
# as it would be under the runtime's /usr/local.
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
. "$ROOT/versions.env"
SDK="$ROOT/$WASI_SDK_DIR"
BUILD="$ROOT/build"
TOOLS="$BUILD/tools"
SITE="usr/local/lib/python${CPYTHON_VERSION%.*}/site-packages"
NUMPY="$BUILD/numpy/install/$SITE"

mkdir -p "$BUILD" "$ROOT/deps"

# Cython and ninja, and versioneer for pandas. Meson is the one numpy's source carries.
if [ ! -x "$TOOLS/bin/cython" ]; then
  python3 -m venv "$TOOLS"
  "$TOOLS/bin/pip" install -q "cython==$CYTHON_VERSION" "ninja==$NINJA_VERSION" "versioneer==$VERSIONEER_VERSION"
fi
export PATH="$TOOLS/bin:$PATH"
# On macOS meson fixes up install names, which wasm modules do not have. Elsewhere it must
# not find the stand-in: finding one, it goes on to call otool.
[ "$(uname -s)" != Darwin ] || export PATH="$ROOT/packages/shim:$PATH"
meson() { "$TOOLS/bin/python" "$BUILD/numpy/src/vendored-meson/meson/meson.py" "$@"; }

flags="'-fPIC', '-D_WASI_EMULATED_SIGNAL', '-D_WASI_EMULATED_GETPID', '-D_WASI_EMULATED_PROCESS_CLOCKS', '-I$ROOT/cpython/Include', '-I$ROOT/cpython/cross-build/wasm32-wasip1'"
cat > "$BUILD/wasi.cross" <<CROSS
[binaries]
c = '$ROOT/packages/wasi-cc'
cpp = '$ROOT/packages/wasi-c++'
ar = '$SDK/bin/llvm-ar'
strip = '$SDK/bin/llvm-strip'
ranlib = '$SDK/bin/llvm-ranlib'
python = '$ROOT/packages/cross-python'

[built-in options]
c_args = [$flags]
cpp_args = [$flags]

[host_machine]
system = 'wasi'
cpu_family = 'wasm32'
cpu = 'wasm32'
endian = 'little'

[properties]
longdouble_format = 'IEEE_QUAD_LE'
CROSS

sdist() { # name version sha256: the release's source from PyPI, unpacked into build/<name>/src
  local archive="$ROOT/deps/$1.tar.gz"
  [ -f "$archive" ] || curl -sSL "https://files.pythonhosted.org/packages/source/${1:0:1}/$1/$1-$2.tar.gz" -o "$archive"
  echo "$3  $archive" | shasum -a 256 -c -
  rm -rf "$BUILD/$1" && mkdir -p "$BUILD/$1/src" && tar xzf "$archive" -C "$BUILD/$1/src" --strip-components=1
}

build() { # name, then meson options: configures, compiles and installs build/<name>/src
  local name="$1"; shift
  (cd "$BUILD/$name" && {
    meson setup build src --cross-file "$BUILD/wasi.cross" --buildtype release "$@" \
      && meson compile -C build \
      && meson install -C build --destdir "$BUILD/$name/install"
  } > build.log 2>&1) || { tail -30 "$BUILD/$name/build.log"; exit 1; }
  echo "$name installed into build/$name/install"
}
