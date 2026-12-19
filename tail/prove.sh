#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./tail/build.sh
gnatprove -Ptail/tail.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
