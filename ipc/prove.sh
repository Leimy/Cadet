#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./ipc/build.sh
gnatprove -Pipc/ipc.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
