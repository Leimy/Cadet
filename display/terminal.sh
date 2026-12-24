#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case " $* " in
*" --live "*|*" --check-live "*|*" --program "*|*" --program="*)
    d=build/display/live
    if ! test -f "$d.img" || ! test -f "$d/simulation.elf" || ! test -f "$d/display.elf" ||
       ! test -f "$d/clock.elf" || ! test -x build/storage/store; then
        ./display/live-build.sh
    else
        if [ kernel/dispatch.c -nt "$d.img" ] || [ kernel/notify.h -nt "$d.img" ] ||
           [ net/launch.c -nt "$d.img" ] || [ net/platform.c -nt "$d.img" ] || [ net/stack.h -nt "$d.img" ]; then
            ./net/stack-build.sh --fanout
        fi
        for file in display/live/*.ad? display/live-build.sh spaces/guest_spaces.ad?; do
            if [ "$file" -nt "$d/simulation.elf" ]; then
                ./display/live-build.sh --actors
                break
            fi
        done
        for file in net/stack.h sql/book.h storage/*.inc storage/grants.ad? storage/receipt*.ad? storage/reconciliation.ad? storage/server.c storage/host.sh; do
            if [ "$file" -nt build/storage/store ]; then
                ./storage/host.sh
                break
            fi
        done
    fi ;;
*)
    if ! test -f build/display/vz.img || ! test -f build/display/scene.elf; then
        ./display/build.sh
    fi ;;
esac
./spaces/repl.sh --build
cc -Wall -Werror -fobjc-arc -framework Cocoa display/paper.m -o build/display/paper
exec python3 -B display/terminal.py "$@"
