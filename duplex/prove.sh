#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./duplex/build.sh
gnatprove -Pduplex/duplex.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
