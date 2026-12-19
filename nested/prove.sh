#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./nested/build.sh
gnatprove -Pnested/nested.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
