#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./mmu/build.sh
gnatprove -Pmmu/mmu.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
