#!/bin/sh
# Boot the network service with the desktop's SPARK kernel.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
./display/live-build.sh
k=build/native/initial
s=build/display/initial
d=build/net/initial
mkdir -p "$d"
cc=aarch64-elf-gcc
for unit in net/lease net/datagrams net/initial/network_start net/initial/network; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fstack-usage -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Immu -Idisplay/initial -Inet -Inet/initial -c "$unit.adb" -o "$d/${unit##*/}.o"
done
"$cc" -D_ada_start=_ada_network_start -c display/initial/ports.S -o "$d/ports.o"
"$cc" -c net/initial/mmio.S -o "$d/mmio.o"
aarch64-elf-ld -z max-page-size=4096 --gc-sections -T "$k/actor.ld" \
    --defsym=elf_file=0x40110000 --defsym=segments=0x40140000 --defsym=startup_page=0x40150000 \
    --defsym=dma_tables=0x40178000 --defsym=_ada_desktop=_ada_network \
    -Map="$d/network.map" "$d/ports.o" "$s/words.o" "$s/start.o" "$s/launch.o" \
    "$s/services.o" "$s/work_queues.o" "$s/images.o" "$s/receive_image.o" \
    "$d/network_start.o" "$d/network.o" "$d/mmio.o" "$d/lease.o" "$k/memory.o" -o "$d/network.elf"
aarch64-elf-objcopy -O binary "$d/network.elf" "$d/network.bin"
python3 -B display/initial/pack.py --network
sh net/link-actors.sh "$d" "$d/datagrams.o"
echo "Built $d/network.img with the desktop kernel and separate actor ELFs"
