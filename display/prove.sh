#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
gnatprove -Pdisplay/display.gpr -j4 --mode=all --checks-as-errors=on --report=all --level=1 --no-inlining --timeout=3 -U
