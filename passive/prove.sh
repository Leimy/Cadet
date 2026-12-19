#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./passive/build.sh
gnatprove -Ppassive/passive.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
