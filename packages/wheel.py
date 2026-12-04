#!/usr/bin/env python3
"""Makes the wheels glassjar serves, and the index that lists them.

  wheel.py build  --site DIR --name numpy --version 2.5.5 --package numpy [--require REQ]... [--build N] OUT
      A wheel of a package that was cross-built and installed under DIR (a site-packages
      directory). Its name, summary and requirements are those of the release on PyPI.
  wheel.py repack NAME==VERSION OUT
      The pure-Python wheel of a release on PyPI, as published.
  wheel.py index  OUT
      Writes OUT/index.json from the wheels in OUT.

Every wheel also carries compiled bytecode (.pyc) that Python trusts without looking at the
source: a browser run starts from an empty cache, and compiling a large package's source
takes longer than importing it.

--python is the build machine's CPython of the runtime's version; it compiles the bytecode.
--strip is the WASI SDK's llvm-strip; with it, extension modules lose their debug info and names.
"""
import argparse
import base64
import hashlib
import json
import pathlib
import shutil
import subprocess
import tempfile
import urllib.request
import zipfile

SITE_PACKAGES = "/usr/local/lib/python3.15/site-packages"
TAG = "cp315-cp315-wasi_wasm32"
# What a program never imports: test suites, and what building against the package needs.
DROPPED_DIRECTORIES = {"tests", "__pycache__", "include"}
DROPPED_SUFFIXES = {".a", ".h", ".pxd", ".pyx", ".c", ".cpp"}


def pypi(name, version):
    with urllib.request.urlopen(f"https://pypi.org/pypi/{name}/{version}/json") as response:
        return json.load(response)


def normalized(name):
    return name.lower().replace("-", "_").replace(".", "_")


def compile_bytecode(python, tree):
    subprocess.run(
        [python, "-m", "compileall", "-q", "-f", "--invalidation-mode", "unchecked-hash",
         "-s", str(tree), "-p", SITE_PACKAGES, str(tree)],
        check=True,
    )


def write_wheel(tree, dist_info, path):
    """Zips `tree`, with a RECORD of every file as PEP 427 asks."""
    files = sorted(file for file in tree.rglob("*") if file.is_file())
    record = dist_info / "RECORD"
    lines = []
    for file in files:
        if file == record:
            continue
        data = file.read_bytes()
        digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
        lines.append(f"{file.relative_to(tree).as_posix()},sha256={digest},{len(data)}")
    lines.append(f"{record.relative_to(tree).as_posix()},,")
    record.write_text("\n".join(lines) + "\n")
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for file in sorted(set(files) | {record}):
            # A fixed date, so the same input gives the same wheel.
            entry = zipfile.ZipInfo(file.relative_to(tree).as_posix(), (2020, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            entry.external_attr = 0o644 << 16
            archive.writestr(entry, file.read_bytes())
    print(f"{path.name}: {len(files)} files, {path.stat().st_size / 1e6:.1f} MB")


def build(args):
    info = pypi(args.name, args.version)["info"]
    with tempfile.TemporaryDirectory() as temporary:
        tree = pathlib.Path(temporary)
        for package in args.package:
            source = pathlib.Path(args.site) / package
            ignore = lambda directory, names: [
                name for name in names
                if name in DROPPED_DIRECTORIES or pathlib.Path(name).suffix in DROPPED_SUFFIXES
            ]
            if source.is_dir():
                shutil.copytree(source, tree / package, ignore=ignore)
            else:
                shutil.copy(source, tree / package)
        if args.strip:
            for module in tree.rglob("*.so"):
                subprocess.run([args.strip, "--strip-all", "--keep-section=dylink.0", str(module)], check=True)
        compile_bytecode(args.python, tree)
        dist_info = tree / f"{normalized(args.name)}-{args.version}.dist-info"
        dist_info.mkdir()
        metadata = ["Metadata-Version: 2.1", f"Name: {info['name']}", f"Version: {args.version}"]
        if info.get("summary"):
            metadata.append(f"Summary: {info['summary']}")
        if info.get("requires_python"):
            metadata.append(f"Requires-Python: {info['requires_python']}")
        metadata += [f"Requires-Dist: {requirement}" for requirement in (info.get("requires_dist") or []) + args.require]
        (dist_info / "METADATA").write_text("\n".join(metadata) + "\n")
        (dist_info / "WHEEL").write_text(
            f"Wheel-Version: 1.0\nGenerator: glassjar\nRoot-Is-Purelib: false\nTag: {TAG}\n"
            + (f"Build: {args.build}\n" if args.build else "")
        )
        build_tag = f"-{args.build}" if args.build else ""
        write_wheel(
            tree, dist_info, pathlib.Path(args.out) / f"{normalized(args.name)}-{args.version}{build_tag}-{TAG}.whl"
        )


def repack(args):
    name, version = args.release.split("==")
    release = pypi(name, version)
    file = next(
        file for file in release["urls"]
        if file["packagetype"] == "bdist_wheel" and file["filename"].endswith("-none-any.whl")
    )
    with urllib.request.urlopen(file["url"]) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != file["digests"]["sha256"]:
        raise SystemExit(f"{file['filename']}: does not match PyPI's checksum")
    with tempfile.TemporaryDirectory() as temporary:
        tree = pathlib.Path(temporary) / "tree"
        download = pathlib.Path(temporary) / file["filename"]
        download.write_bytes(data)
        with zipfile.ZipFile(download) as archive:
            archive.extractall(tree)
        compile_bytecode(args.python, tree)
        dist_info = next(tree.glob("*.dist-info"))
        write_wheel(tree, dist_info, pathlib.Path(args.out) / file["filename"])


def index(args):
    out = pathlib.Path(args.out)
    packages = {}
    for wheel in sorted(out.glob("*.whl")):
        with zipfile.ZipFile(wheel) as archive:
            name = next(name for name in archive.namelist() if name.endswith(".dist-info/METADATA"))
            metadata = archive.read(name).decode()
        fields = [line.split(": ", 1) for line in metadata.split("\n\n")[0].splitlines() if ": " in line]
        value = lambda key: next(v for k, v in fields if k == key)
        data = wheel.read_bytes()
        packages[value("Name").lower().replace("_", "-").replace(".", "-")] = {
            "name": value("Name"),
            "version": value("Version"),
            "file": wheel.name,
            "sha256": hashlib.sha256(data).hexdigest(),
            "size": len(data),
            "requires": [v for k, v in fields if k == "Requires-Dist"],
        }
    (out / "index.json").write_text(json.dumps({"python": "3.15", "packages": packages}, indent=1) + "\n")
    print(f"index.json: {', '.join(packages)}")


parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("--python", default="python3.15")
parser.add_argument("--strip")
commands = parser.add_subparsers(required=True)
command = commands.add_parser("build")
command.add_argument("--site", required=True)
command.add_argument("--name", required=True)
command.add_argument("--version", required=True)
command.add_argument("--package", action="append", required=True)
command.add_argument("--require", action="append", default=[])
# A published wheel never changes: a rebuild of the same version gets the next build number.
command.add_argument("--build", type=int)
command.add_argument("out")
command.set_defaults(run=build)
command = commands.add_parser("repack")
command.add_argument("release")
command.add_argument("out")
command.set_defaults(run=repack)
command = commands.add_parser("index")
command.add_argument("out")
command.set_defaults(run=index)
args = parser.parse_args()
pathlib.Path(args.out).mkdir(parents=True, exist_ok=True)
args.run(args)
