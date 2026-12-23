#!/bin/sh
# Requires the native and SQL profiles from ./sql/build.sh.
set -eu
cd "$(dirname "$0")/.."
export CADET_ACCEL=${1:-hvf}
./spaces/repl.sh --build
dir=$(mktemp -d build/spaces/ledgers.XXXXXX)
for phase in setup reopen revoked; do
    CADET_PHASE="$phase" build/spaces/cadet "$dir" spaces/ledgers.fnl
done
discovery=$(mktemp -d build/spaces/discovery-live.XXXXXX)
for phase in first reopen; do
    CADET_PHASE="$phase" build/spaces/cadet "$discovery" spaces/discovery-live.fnl
done
