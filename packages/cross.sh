# What the builds of compiled packages share; each <name>.sh sources it.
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
SOABI="cpython-$(echo "${CPYTHON_VERSION%.*}" | tr -d .)-wasm32-wasi"

mkdir -p "$BUILD" "$ROOT/deps"

# The build tools. Their modules are on the build python's path for the builds that import them.
tools="meson==$MESON_VERSION meson-python==$MESON_PYTHON_VERSION ninja==$NINJA_VERSION cython==$CYTHON_VERSION versioneer==$VERSIONEER_VERSION pybind11==$PYBIND11_VERSION cppy==$CPPY_VERSION setuptools_scm==$SETUPTOOLS_SCM_VERSION"
if [ "$(cat "$TOOLS/requirements" 2>/dev/null)" != "$tools" ]; then
  python3 -m venv "$TOOLS"
  "$TOOLS/bin/pip" install -q $tools
  echo "$tools" > "$TOOLS/requirements"
fi
TOOLS_SITE="$(echo "$TOOLS"/lib/python*/site-packages)"
export PATH="$TOOLS/bin:$PATH"
# On macOS meson fixes up install names, which wasm modules do not have. Elsewhere it must
# not find the stand-in: finding one, it goes on to call otool.
[ "$(uname -s)" != Darwin ] || export PATH="$ROOT/packages/shim:$PATH"

# What every C or C++ source of an extension module is compiled with.
PYFLAGS=(-fPIC -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS
  "-I$ROOT/cpython/Include" "-I$ROOT/cpython/cross-build/wasm32-wasip1")
flags="$(printf "'%s', " "${PYFLAGS[@]}")"
cat > "$BUILD/wasi.cross" <<CROSS
[binaries]
c = '$ROOT/packages/wasi-cc'
cpp = '$ROOT/packages/wasi-c++'
ar = '$SDK/bin/llvm-ar'
strip = '$SDK/bin/llvm-strip'
ranlib = '$SDK/bin/llvm-ranlib'
python = '$ROOT/packages/cross-python'
pybind11-config = '$ROOT/packages/pybind11-config'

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
# Added for matplotlib and contourpy (--cross-file "$BUILD/cxx.cross", with WASI_EXCEPTIONS
# set for the compiler): memory maps, and setjmp, which FreeType reports errors with.
flags="$flags'-D_WASI_EMULATED_MMAN', '-mllvm', '-wasm-enable-sjlj'"
cat > "$BUILD/cxx.cross" <<CROSS
[built-in options]
c_args = [$flags]
cpp_args = [$flags]
c_link_args = ['-lsetjmp']
cpp_link_args = ['-lsetjmp']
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
