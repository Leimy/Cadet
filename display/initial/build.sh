#!/bin/sh
# The desktop uses the same privileged image as the stand-alone tests.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
./native/sdk.sh
./native/build.sh --initial
d=build/display/initial
k=build/native/initial
mkdir -p "$d" build/display/live build/net/initial
cc=aarch64-elf-gcc
"$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie -Immu -Idisplay/initial \
    -c display/initial/work_queues.ads -o "$d/work_queues.o"
"$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie -Immu -Inet -c net/keeper_policy.ads -o "$d/keeper_policy.o"
for unit in images receive_image services disk_service desk_book image_digest space_loader desktop launch start exercise outage; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fstack-usage -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Immu -Idisplay/initial -Inet -Inet/initial -c display/initial/"$unit".adb -o "$d/$unit.o"
done
for unit in net/lease net/datagrams net/initial/network_start net/initial/network; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fstack-usage -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Immu -Idisplay/initial -Inet -Inet/initial -c "$unit.adb" -o "$d/${unit##*/}.o"
done
"$cc" -c net/initial/mmio.S -o "$d/mmio.o"
"$cc" -D_ada_start=_ada_network_start -c display/initial/ports.S -o "$d/board.o"
"$cc" -c display/initial/ports.S -o "$d/ports.o"
"$cc" -c native/ports.S -o "$d/words.o"
aarch64-elf-ld -z max-page-size=4096 --gc-sections -T "$k/actor.ld" \
    --defsym=bootstrap_entries=0x40103000 --defsym=elf_file=0x40110000 --defsym=segments=0x40140000 --defsym=startup_page=0x40150000 \
    --defsym=third_tables=0x4016d000 --defsym=dma_tables=0x40178000 --defsym=disk_tables=0x40175000 "$d/board.o" "$d/network_start.o" "$d/network.o" "$d/mmio.o" "$d/lease.o" \
    -Map="$d/desktop.map" "$d/words.o" "$d/start.o" "$d/launch.o" "$d/services.o" "$d/disk_service.o" "$d/desk_book.o" "$d/image_digest.o" "$d/space_loader.o" "$d/keeper_policy.o" "$d/work_queues.o" "$d/desktop.o" "$d/receive_image.o" "$d/images.o" "$k/memory.o" \
    -o "$d/desktop.elf"
# A flat boot enters at Code_Base, before any Ada register marshalling.
if ! aarch64-elf-nm "$d/desktop.elf" | grep -q '^00000000400a1000 T _start$'; then
    echo "The EL0 entry stub must come first in the boot program" >&2
    exit 1
fi
aarch64-elf-objcopy -O binary "$d/desktop.elf" "$d/desktop.bin"
# Alternate EL0 coordinator for the exhaustion test, never in live.img.
aarch64-elf-ld -z max-page-size=4096 --gc-sections -T "$k/actor.ld" \
    --defsym=_ada_desktop=_ada_exercise "$d/ports.o" "$d/words.o" "$d/start.o" "$d/launch.o" \
    "$d/services.o" "$d/work_queues.o" "$d/exercise.o" "$k/memory.o" -o "$d/exercise.elf"
aarch64-elf-objcopy -O binary "$d/exercise.elf" "$d/exercise.bin"
# Controlled cutoff and a saved worker continuation, in EL0 only.
aarch64-elf-ld -z max-page-size=4096 --gc-sections -T "$k/actor.ld" \
    --defsym=_ada_start=_ada_outage "$d/ports.o" "$d/words.o" "$d/launch.o" \
    "$d/services.o" "$d/work_queues.o" "$d/outage.o" "$k/memory.o" -o "$d/outage.elf"
aarch64-elf-objcopy -O binary "$d/outage.elf" "$d/outage.bin"
cp "$k/kernel.elf" build/display/live.elf
cp "$k/kernel.map" build/display/live.map
cp "$k/kernel.bin" build/display/live/kernel.bin
sh kernel/check-layout.sh build/display/live
ln -sf ../../display/live.img build/net/initial/network.img
sh net/link-actors.sh build/net/initial "$d/datagrams.o"
"$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
    -c net/space_guard.ads -o "$d/space_guard.o"
./sql/build.sh --station
python3 -B display/initial/pack.py
touch build/display/live/initial.stamp
