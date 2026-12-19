#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./recovery/build.sh
gnatprove -Precovery/recovery.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
