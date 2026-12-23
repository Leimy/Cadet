#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
PATH="$KEEL_TOOLS/gnat-aarch64-darwin-16.1.0-1/bin:$PATH"
mkdir -p build/storage/proof
gnatprove -Pstorage/grants.gpr --mode=all --checks-as-errors=on --report=all \
    --level=2 --timeout=3 --no-inlining -j4 -U
