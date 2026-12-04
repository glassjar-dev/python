#!/bin/bash
# Runs release/<version>/ (or the release directory given) as the engine would, under the
# Node loader: unpacks the standard library and every wheel the index names into a root
# directory, then runs each check_*.py and compares what it prints with its .expected file.
set -e
RELEASE="${1:+$(cd "$1" && pwd)}"
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
. "$ROOT/versions.env"
RELEASE="${RELEASE:-$ROOT/release/$RUNTIME_VERSION}"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
tar xzf "$RELEASE/python-stdlib.tar.gz" -C "$STAGE"
for wheel in $(sed -n 's/^ *"file": "\(.*\)",$/\1/p' "$RELEASE/packages/index.json"); do
  unzip -q "$RELEASE/packages/$wheel" -d "$STAGE/usr/local/lib/python${CPYTHON_VERSION%.*}/site-packages"
done
# The loader finds the libraries a module names beside the program.
cp "$RELEASE/python.wasm" "$STAGE/usr/local/lib/"
status=0
for check in check_*.py; do
  cp "$check" "$STAGE/"
  if node --no-warnings loader.mjs --dir "/=$STAGE" --env HOME=/ --env MPLCONFIGDIR=/matplotlib "$STAGE/usr/local/lib/python.wasm" "/$check" 2>&1 | diff - "${check%.py}.expected"; then
    echo "ok $check"
  else
    echo "FAILED $check"; status=1
  fi
done
exit $status
