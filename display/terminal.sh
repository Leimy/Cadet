#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case " $* " in
*" --live "*|*" --check-live "*|*" --program "*|*" --program="*)
    d=build/display/live
    # A provisioned desktop can boot without the loose install assets.
    install=yes
    case " $* " in
        *" --fresh "*|*" --check-live "*|*" --program "*|*" --program="*) ;;
        *) if ./fnl display/provisioned.fnl "$@"; then install=no; fi ;;
    esac
    assets_ready() {
        for file in "$d"/display.elf "$d"/clock.elf "$d"/simulation.elf "$d"/clock.source "$d"/simulation.source \
                    build/net/initial/client-nic.elf build/net/initial/client-ipv4.elf \
                    build/net/initial/client-udp.elf build/net/initial/client-service.elf; do
            test -s "$file" || return 1
        done
    }
    if ! test -f "$d/initial.stamp" || ! test -f build/display/desktop.img ||
       ! test -x build/storage/store || { test "$install" = yes && ! assets_ready; }; then
        ./display/live-build.sh
    else
        for file in kernel/initial/*.ad? kernel/initial/entry.S kernel/initial/map.ld.S \
            kernel/initial/check-link.sh kernel/check-layout.sh kernel/frames.inc kernel/layout.h kernel/smp.h \
            native/initial/build.sh native/sdk.sh native/actor.ld.S mmu/pages.ads native/memory.S native/ports.S \
            nested/gic.inc vectors.inc pairs.inc \
            net/initial/*.ad? net/initial/mmio.S net/*.h net/client-*.c net/nic.c net/udp.c net/service.c net/space-service.c net/paint_codec.ad? net/station-book.c net/station_grants.ad? disk/virtblk.ad? disk/local_block.ad? sql/build.sh sql/engine.ld sql/start.S sql/vfs.c sql/libc.c net/ipv4.c net/datagrams.ad? net/space_guard.ads net/keeper_policy.ads net/lease.ad? \
            net/link-actors.sh display/collection.c display/resolve.inc display/trial.inc display/desktop-book.* storage/account.inc storage/affine.inc storage/receipts.inc storage/*.ad? display/initial/*; do
            if [ "$file" -nt "$d/initial.stamp" ]; then
                ./display/initial/build.sh
                break
            fi
        done
        for file in display/live/*.ad? display/live-build.sh spaces/guest_spaces.ad?; do
            if [ "$install" = yes ] && [ "$file" -nt "$d/simulation.elf" ]; then
                ./display/live-build.sh --actors
                break
            fi
        done
        for file in net/stack.h sql/book.h display/desktop-book.h storage/*.inc storage/grants.ad? storage/receipt*.ad? storage/reconciliation.ad? storage/server.c storage/host.sh; do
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
exec ./fnl display/terminal.fnl "$@"
