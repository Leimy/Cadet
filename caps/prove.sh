#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
n=${1:-8}
./caps/build.sh "$n"
dir=../build/caps
if [ "$n" != 8 ]; then dir="$dir/slots-$n"; fi
gnatprove -XCAPS_DIR="$dir" -Pcaps/caps.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
