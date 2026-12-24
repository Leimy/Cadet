#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
./native/build.sh --initial
gnatprove -Pkernel/initial/initial.gpr -j4 --mode=all --checks-as-errors=on \
    --report=all --level=2 --timeout=2 --no-inlining -U
python3 -B kernel/initial/check-coverage.py
