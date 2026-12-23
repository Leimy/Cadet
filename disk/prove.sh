#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
gnatprove -Pdisk/disk.gpr -j4 --mode=all --checks-as-errors=on --report=all --level=1 --no-inlining --timeout=4 -U
