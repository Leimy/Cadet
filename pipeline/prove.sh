#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./pipeline/build.sh
gnatprove -Ppipeline/pipeline.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
