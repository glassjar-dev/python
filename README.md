# glassjar python

The Python that [glassjar](https://github.com/glassjar-dev/engine) runs in the browser:
CPython 3.15 for `wasm32-wasip1`, built with CPython's own WASI build (`Platforms/WASI`)
and WASI SDK 33, linked so that it can load compiled extension modules, plus the wheels of
the compiled packages glassjar serves.

| Module | Library |
| --- | --- |
| `zlib`, `gzip`, `zipfile` (deflate) | zlib 1.4 |
| `bz2` | bzip2 1.0.8 |
| `lzma` | xz 5.8.4 (liblzma) |
| `sqlite3` | SQLite 3.54.1 (no threads, mmap, WAL or extensions) |
| `decimal` (C) | CPython's bundled libmpdec |
| `ctypes` | libffi 3.8.2 with the backend in `runtime/libffi` |
| `mmap` | WASI's emulation (anonymous maps, and files read into memory) |

Not available, as on any WASI Python: `ssl`, `hashlib`'s OpenSSL hashes (the built-in
ones work), `readline`, `multiprocessing`, `curses`, `tkinter`.

## Output

`./build.sh` writes `release/<version>/`, the directory the CDN serves as
`python/<version>/`. The version is `RUNTIME_VERSION` in `versions.env`.

`python.wasm`: the interpreter without DWARF. It is an ordinary fixed-address program, so
it runs at the speed of a static build, that also exports its symbols and all of libc and
takes `dlopen` from the engine's loader. Extension modules are position-independent shared
modules (`clang -shared`) that the loader binds to it.

`python-stdlib.tar.gz`, unpacked at `/`:

- `usr/local/lib/python315.zip`: the standard library as precompiled modules (hash-based
  `.pyc`, stored uncompressed so imports never inflate).
- `usr/local/lib/python3.15/os.py` and `lib-dynload/`: the landmarks `getpath` uses to find
  the prefix. `lib-dynload` holds `_ctypes` and `mmap`, the two standard-library modules
  that are loaded on demand; all others are linked into `python.wasm`.
- `usr/local/lib/libc++.so`, `libc++abi.so`, `libsetjmp.so`: what C++ extension modules need.

`packages/`: wheels (`cp315-cp315-wasi_wasm32` for compiled packages) and `index.json`,
which lists each wheel's file, checksum, size and requirements. Every wheel carries
unchecked-hash `.pyc` files, because a browser run starts from an empty cache.

## Layout

| Path | What it does |
| --- | --- |
| `versions.env` | Every pinned input: versions and checksums. |
| `build.sh` | The whole chain below, from a clean checkout to a tested `release/<version>/`. |
| `build-deps.sh` | zlib, bzip2, liblzma and SQLite into the WASI SDK's sysroot. |
| `runtime/link.sh`, `dl-import.c` | Links `build/python.wasm` from the objects of CPython's WASI build. |
| `runtime/libffi/` | libffi for `wasm32-wasip1` into `build/libffi`. |
| `runtime/extensions.sh` | `_ctypes` and `mmap` into `build/lib-dynload`. |
| `packages/cross.sh` | What compiled packages share: build tools, the meson cross file, download and build steps. |
| `packages/wasi-cc`, `wasi-c++`, `cross-python`, `shim/` | The compiler and Python that meson is given. |
| `packages/numpy.sh`, `pandas.sh` | One compiled package each, into `build/<name>/install`. |
| `packages/wheel.py`, `build.sh` | Wheels and `index.json` into `build/wheels`. |
| `package.sh` | Assembles `release/<version>/`. |
| `test/` | A Node loader in the engine's role, and checks that run a release under it. |

Downloads go to `deps/`, everything built to `build/`, and neither is tracked.

## Build

Needs Python 3.11+, Node 22+, `wasmtime`, `pkg-config`, `rsync` and network access (sources,
and PyPI for wheel metadata and the pure-Python wheels).

```sh
./build.sh
```

Each step can be run alone once the steps before it have run, for example
`./packages/build.sh && ./package.sh && ./test/run.sh` after changing a package.
`./test/run.sh [release directory]` runs every `test/check_*.py` under the Node loader and
compares its output with the `.expected` file beside it.

## Adding a package

A pure-Python package needs one line in `packages/build.sh`, and its version in `versions.env`:

```sh
wheel repack "six==$SIX_VERSION"
```

That takes the release's wheel from PyPI, checks it against PyPI's checksum and adds the
bytecode.

A compiled package that builds with meson needs:

1. Its version and the SHA-256 of its source archive on PyPI in `versions.env`.
2. `packages/<name>.sh`, after `numpy.sh`: `sdist` unpacks the source and `build` runs meson
   with the options given. `pandas.sh` shows a package that builds against numpy.
3. A `wheel build` line in `packages/build.sh`, after the packages it builds against.
   `--require` adds a requirement the PyPI release does not name.
4. A `test/check_<name>.py` that imports it and prints results worth comparing, and its
   `.expected` output.

Then `./packages/build.sh && ./package.sh && ./test/run.sh`. A package's requirements must
be in the index too, or the engine cannot install it.

## Reproducibility

Everything is rebuilt from the pinned inputs in `versions.env`, and no tool of the build
machine ends up in the output: clang is kept from running a `wasm-opt` it finds on the `PATH`.

On one platform the release is byte-identical wherever the checkout is. Paths of the
checkout are replaced with `/build` (`-fmacro-prefix-map` for the files assertions name,
`sed` for recorded configuration).

Between macOS and Linux most files are byte-identical too: the standard library's modules,
`_ctypes`, `mmap`, the pandas wheel and all but one of numpy's modules. These differ:

- `python.wasm` and numpy's `_multiarray_umath`: a few bytes in one function each (two
  stack slots in the other order). The WASI SDK's compiler and prebuilt libraries are not
  the same build on each platform.
- `libc++abi.so`, which is copied from the WASI SDK.
- `_sysconfigdata`/`_sysconfig_vars` in the standard library (the build machine's triple
  and wasmtime path) and `numpy/__config__.py` (its operating system and processor).

CI (`.github/workflows/build.yml`) runs the same build on Linux.
