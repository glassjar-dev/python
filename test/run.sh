#!/bin/bash
# Runs release/<version>/ (or the release directory given) as the engine would, under the
# Node loader: unpacks the standard
# library and every wheel into a root directory, then runs each check_*.py and compares
# what it prints with its .expected file.
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
. "$ROOT/versions.env"
RELEASE="$(cd "${1:-$ROOT/release/$RUNTIME_VERSION}" && pwd)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
tar xzf "$RELEASE/python-stdlib.tar.gz" -C "$STAGE"
for wheel in "$RELEASE"/packages/*.whl; do
  unzip -q "$wheel" -d "$STAGE/usr/local/lib/python${CPYTHON_VERSION%.*}/site-packages"
done
# The loader finds the libraries a module names beside the program.
cp "$RELEASE/python.wasm" "$STAGE/usr/local/lib/"
status=0
for check in check_*.py; do
  cp "$check" "$STAGE/"
  if node --no-warnings loader.mjs --dir "/=$STAGE" "$STAGE/usr/local/lib/python.wasm" "/$check" 2>&1 | diff - "${check%.py}.expected"; then
    echo "ok $check"
  else
    echo "FAILED $check"; status=1
  fi
done
exit $status
