#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./forkjoin/build.sh
gnatprove -Pforkjoin/forkjoin.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
