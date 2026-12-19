#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ "$#" != 7 ]; then
    echo "usage: $0 DB SPACE PROGRAM.fnl UNITS RATE SPONSOR MILLISECONDS" >&2
    exit 2
fi
export CADET_DB="$1" CADET_SPACE="$2" CADET_SOURCE="$3" CADET_UNITS="$4"
export CADET_RATE="$5" CADET_SPONSOR="$6" CADET_MS="$7"
exec ./spaces/repl.sh --fresh storage/install.fnl
