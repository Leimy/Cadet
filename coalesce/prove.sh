#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./coalesce/build.sh
gnatprove -Pcoalesce/coalesce.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
