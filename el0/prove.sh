#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./el0/build.sh
gnatprove -Pel0/el0.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
