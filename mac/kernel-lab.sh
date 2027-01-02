#!/bin/sh
# Separate disk copies and a local board without a NIC. Keep the ordinary
# app image and the user's saved desktop out of the handoff experiment.
set -eu
cd "$(dirname "$0")/.."
app="$PWD/build/mac/Cadet.app"
test -x "$app/Contents/MacOS/Cadet" || { echo 'Build with ./mac/build.sh first.' >&2; exit 1; }
./mac/warm-build.sh --desktop 1
export CADET_WARM_DIR="$PWD/build/vz/live-kernel"
case "${1:-}" in
    --check) exec ./mac/reopen.sh "$app" --warm "${2:-4}" ;;
    --smoke) ./mac/warm-build.sh --desktop 5 ;;
    "") ;;
    *) echo "usage: $0 [--check [CPUs] | --smoke]" >&2; exit 1 ;;
esac
exec "$app/Contents/MacOS/Cadet" --kernel-lab "$@"
