#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./refuel/build.sh
gnatprove -Prefuel/refuel.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
