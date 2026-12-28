#!/bin/sh
# Link a separate client ELF. The desktop and the Station use the normal kernel.
set -eu
cd "$(dirname "$0")/.."
if [ "${1:-}" != --worker-only ]; then
    ./display/live-build.sh
    ./spaces/repl.sh --build
fi
. ./env.sh
mkdir -p build/linda/proof
aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O3 -fno-pie \
    -Ilinda -c linda/tiles.adb -o build/linda/tiles.o
./native/link.sh build/linda/worker.elf net/client-service.c -DCADET_TILES build/linda/tiles.o
aarch64-elf-size build/linda/worker.elf

# Reuse the desktop board setup and network actors with a headless EL0 owner.
k=build/native/initial
d=build/display/initial
out=build/linda/farm
mkdir -p "$out/proof"
for unit in display/initial/launch net/initial/network linda/rays linda/farm; do
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Immu -Idisplay/initial -Inet -Inet/initial -Ilinda \
        -c "$unit.adb" -o "$out/${unit##*/}.o"
done
aarch64-elf-ld -z max-page-size=4096 --gc-sections -T "$k/actor.ld" \
    --defsym=bootstrap_entries=0x40103000 --defsym=elf_file=0x40110000 --defsym=segments=0x40140000 --defsym=startup_page=0x40150000 \
    --defsym=third_tables=0x4016d000 --defsym=dma_tables=0x40178000 --defsym=disk_tables=0x40175000 \
    --defsym=_ada_start=_ada_farm "$d/board.o" "$d/network_start.o" "$out/network.o" "$d/mmio.o" "$d/lease.o" \
    "$d/words.o" "$out/farm.o" "$out/rays.o" "$out/launch.o" build/linda/tiles.o "$d/services.o" "$d/disk_service.o" \
    "$d/desk_book.o" "$d/image_digest.o" "$d/space_loader.o" "$d/keeper_policy.o" "$d/work_queues.o" \
    "$d/receive_image.o" "$d/images.o" "$k/memory.o" -o "$out/farm.elf"
aarch64-elf-size "$out/farm.elf"
sh linda/vm.sh
