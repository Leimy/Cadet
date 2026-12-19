#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./inversion/build.sh
gnatprove -Pinversion/inversion.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
