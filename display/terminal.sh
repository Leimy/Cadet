#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case " $* " in
*" --live "*|*" --check-live "*)
    d=build/display/live
    if ! test -f "$d.img" || ! test -f "$d/simulation.elf" || ! test -f "$d/display.elf" ||
       ! test -f "$d/clock.elf" || ! test -x build/storage/store; then
        ./display/live-build.sh
    fi ;;
*)
    if ! test -f build/display/vz.img || ! test -f build/display/scene.elf; then
        ./display/build.sh
    fi ;;
esac
./spaces/repl.sh --build
cc -Wall -Werror -fobjc-arc -framework Cocoa display/paper.m -o build/display/paper
exec python3 -B display/terminal.py "$@"
