#!/bin/sh -e
# Assembles what the engine downloads for one runtime version, release/<version>:
#   python.wasm            the interpreter (runtime/link.sh), without DWARF
#   python-stdlib.tar.gz   usr/local/lib/python315.zip (precompiled .pyc, stored uncompressed
#                          so imports never inflate), the os.py and lib-dynload landmarks
#                          getpath uses to find the prefix, and the extension modules and
#                          shared libraries that are loaded on demand
#   packages/              wheels, and index.json (packages/build.sh)
cd "$(dirname "$0")"
. ./versions.env
SDK="$(pwd)/${WASI_SDK_DIR}"
MINOR="${CPYTHON_VERSION%.*}"                      # 3.15
TAG="$(echo "${MINOR}" | tr -d .)"                 # 315
BUILD="cpython/cross-build/wasm32-wasip1"
STAGE="$(pwd)/stage"
LIB="${STAGE}/usr/local/lib/python${MINOR}"
OUT="release/${RUNTIME_VERSION}"
rm -rf "${STAGE}" "${OUT}" && mkdir -p "${LIB}" "${OUT}"

# Standard library sources, minus what cannot work in a browser sandbox (no processes,
# terminals, GUI or package installs) and the test suite.
rsync -a --exclude '__pycache__' \
  --exclude '/test/' --exclude '/idlelib/' --exclude '/tkinter/' --exclude '/turtledemo/' \
  --exclude '/turtle.py' --exclude '/ensurepip/' --exclude '/venv/' --exclude '/curses/' \
  --exclude '/multiprocessing/' --exclude '/profiling/' \
  cpython/Lib/ "${LIB}/"
# Build-time configuration, with the path of the checkout it was configured in replaced so
# builds on different machines produce the same bytes.
CONFIGURED="$(sed -n 's#^abs_builddir=[[:space:]]*\(.*\)/'"${BUILD}"'$#\1#p' "${BUILD}/Makefile")"
for f in "${BUILD}"/build/lib.wasi-wasm32-"${MINOR}"/_sysconfigdata_*.py "${BUILD}"/build/lib.wasi-wasm32-"${MINOR}"/_sysconfig_vars_*.json; do
  sed -e "s#${CONFIGURED}#/build#g" -e "s#${WASI_SDK_DIR}#wasi-sdk#g" "$f" > "${LIB}/$(basename "$f")"
done

# Compile with the interpreter itself, at the paths it runs from, so tracebacks and the
# debugger see /usr/local/lib/python3.15/... for library code.
wasmtime run --env PYTHONDONTWRITEBYTECODE=1 --dir "${STAGE}::/" "${BUILD}/python.wasm" -m compileall -b -q --invalidation-mode unchecked-hash "/usr/local/lib/python${MINOR}" || true
python3 - "${LIB}" "${STAGE}/usr/local/lib/python${TAG}.zip" <<'EOF1'
import os, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
count = 0
with zipfile.ZipFile(out, 'w', zipfile.ZIP_STORED) as z:
    for dirpath, dirs, files in os.walk(src):
        dirs[:] = sorted(d for d in dirs if d != '__pycache__')
        for name in sorted(files):
            if name.endswith('.pyc') or (name.endswith('.json') and name.startswith('_sysconfig')):
                path = os.path.join(dirpath, name)
                info = zipfile.ZipInfo(os.path.relpath(path, src), date_time=(2026, 1, 1, 0, 0, 0))
                with open(path, 'rb') as f:
                    z.writestr(info, f.read())
                count += 1
print(f'{count} modules in {os.path.basename(out)}')
EOF1
# Keep only the landmarks beside the zip.
find "${LIB}" -mindepth 1 -maxdepth 1 ! -name os.py -exec rm -rf {} +

# Loaded on demand: the extension modules (runtime/extensions.sh) and what C++ extension
# modules need, the C++ library that throws (packages/libcxx.sh); C ones need only what the
# program provides. Without debug info and names.
cp -R build/lib-dynload "${LIB}/lib-dynload"
cp build/libcxx/lib/libc++.so build/libcxx/lib/libc++abi.so build/libcxx/lib/libunwind.so \
  "${SDK}/share/wasi-sysroot/lib/wasm32-wasip1/libsetjmp.so" "${STAGE}/usr/local/lib/"
find "${STAGE}" -name '*.so' -exec "${SDK}/bin/llvm-strip" --strip-all --keep-section=dylink.0 {} \;
python3 - "${STAGE}" "${OUT}/python-stdlib.tar.gz" <<'EOF2'
import gzip, os, sys, tarfile
stage, out = sys.argv[1], sys.argv[2]
def normalize(info):
    info.uid = info.gid = 0
    info.uname = info.gname = ''
    info.mtime = 0
    info.mode = 0o755 if info.isdir() else 0o644
    return info
with open(out, 'wb') as raw, gzip.GzipFile(fileobj=raw, mode='wb', compresslevel=9, mtime=0) as gz, \
        tarfile.open(fileobj=gz, mode='w', format=tarfile.USTAR_FORMAT) as tar:
    for dirpath, dirs, files in os.walk(os.path.join(stage, 'usr')):
        dirs.sort()
        rel = os.path.relpath(dirpath, stage)
        tar.add(dirpath, arcname=rel, recursive=False, filter=normalize)
        for name in sorted(files):
            tar.add(os.path.join(dirpath, name), arcname=os.path.join(rel, name), filter=normalize)
EOF2

# Names stay in the program: a trap then says where it happened.
"${SDK}/bin/llvm-strip" --strip-debug -o "${OUT}/python.wasm" build/python.wasm
cp -R build/wheels "${OUT}/packages"
(cd "${OUT}" && find . -type f | sort | xargs shasum -a 256)
