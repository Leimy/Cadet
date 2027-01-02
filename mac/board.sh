#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/vz
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
gcc=aarch64-elf-gcc
ld=aarch64-elf-ld
compile() {
    "$gcc" --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -fstack-usage -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial -Ilinda \
        -gnatet="$d/target.atp" -c "$1" -o "$d/$(basename "$1" | cut -d. -f1).o"
}
for unit in grants regions machine; do compile kernel/initial/$unit.adb; done
"$gcc" -g -c native/memory.S -o "$d/memory.o"
"$gcc" -DAPPLE_VZ -E -P kernel/initial/map.ld.S -o "$d/kernel.ld"
"$gcc" -g -DTIMER_TEST -DAPPLE_VZ -c kernel/initial/entry.S -o "$d/entry.o"
"$ld" -z max-page-size=4096 -T "$d/kernel.ld" --gc-sections -Map="$d/kernel.map" \
    "$d/entry.o" "$d/machine.o" "$d/grants.o" "$d/regions.o" "$d/memory.o" -o "$d/kernel.elf"
./kernel/initial/check-link.sh "$d/kernel"
aarch64-elf-objcopy -O binary "$d/kernel.elf" "$d/kernel.img"
"$gcc" -E -P native/actor.ld.S -o "$d/actor.ld"
compile display/initial/work_queues.ads
compile net/keeper_policy.ads
compile net/space_guard.ads
for unit in images receive_image services disk_service desk_book image_digest space_loader desktop launch start; do
    compile display/initial/$unit.adb
done
compile mac/board/network_start.adb
compile net/initial/network.adb
"$gcc" -DAPPLE_VZ -c net/initial/mmio.S -o "$d/mmio.o"
"$gcc" -DAPPLE_VZ -D_ada_start=_ada_network_start -c display/initial/ports.S -o "$d/board.o"
"$gcc" -c native/ports.S -o "$d/words.o"
compile mac/board/vsock.adb
# The proved EL0 driver may call only the specified machine primitives.
# Reject an unmodelled library or raw memory helper in the built object.
imports=$(aarch64-elf-nm -u "$d/vsock.o")
printf '%s\n' "$imports" | awk '
$1 != "U" || $2 !~ /^(__gnat_last_chance_handler|desktop_fail|control|barrier|(read|write)_(byte|half|word|double))$/ {
    print "Unexpected vsock import", $0
    exit 1
}'
(cd "$d" && "$ld" -z max-page-size=4096 --gc-sections -T actor.ld \
    --defsym=bootstrap_entries=0x40103000 --defsym=elf_file=0x40110000 --defsym=segments=0x40140000 --defsym=startup_page=0x40150000 \
    board.o network_start.o network.o mmio.o vsock.o -Map=desktop.map words.o start.o launch.o services.o \
    disk_service.o desk_book.o image_digest.o space_loader.o keeper_policy.o work_queues.o desktop.o receive_image.o images.o memory.o -o desktop.elf)
aarch64-elf-objcopy -O binary "$d/desktop.elf" "$d/desktop.bin"
aarch64-elf-size "$d/kernel.elf" "$d/desktop.elf"
./native/sdk.sh
mkdir -p build/display/live
compile net/datagrams.adb
./native/link.sh "$d/client-nic.elf" net/client-nic.c -DAPPLE_VZ
./native/link.sh "$d/client-ipv4.elf" net/client-ipv4.c
./native/link.sh "$d/client-udp.elf" net/client-udp.c "$d/datagrams.o"
./native/link.sh "$d/client-service.elf" net/client-service.c
# Read-only defaults for pre-network collections. The collection actor
# also compares an installed NIC image with the one shipped in this app.
{
    for role in nic ipv4 udp service; do
        echo "static const unsigned char factory_$role[] = {"
        xxd -i < "$d/client-$role.elf"
        echo "};"
    done
} > "$d/factory.h"
./display/live-build.sh --vz
CADET_VZ=1 ./sql/build.sh --station
sh net/web/repl-build.sh --desktop
./native/link.sh "$d/nic.elf" net/nic.c -DAPPLE_VZ
./native/link.sh "$d/ipv4.elf" net/ipv4.c
# Freestanding crypto is linked only into the two unprivileged transports.
archive="$d/monocypher-4.0.3.tar.gz"
if [ ! -f "$archive" ]; then
    curl -fsSL "https://monocypher.org/download/${archive##*/}" -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "40904ada5c7ee4f7741733e38b69a30a4b0561cbffba5ffe7c2dce16136d540251ec0d9056ff606510d3b5b708fb8a40db7e0870d4a0b2dc17ba2bfb880f8965  $archive" | shasum -a 512 -c -
tar -xzf "$archive" -C "$d"
crypto="$d/monocypher-4.0.3/src"
compile mac/board/entropy.adb
"$gcc" -DCADET_VOLUME -c disk/registers.S -o "$d/volume.o"
for role in udp client-udp; do
    out=$role
    if [ "$role" = client-udp ]; then out=paired-udp; fi
    ./native/link.sh "$d/$out.elf" "net/$role.c" "$d/datagrams.o" -DCADET_PAIRED \
        -ffunction-sections -fdata-sections -Wl,--gc-sections -I"$crypto" -Inet net/paired.c net/identity.c mac/board/identity-device.c \
        "$d/entropy.o" "$d/volume.o" "$d/sql/virtblk.o" "$d/sql/local_block.o" "$crypto/monocypher.c"
    # The block driver reserves the private scratch range starting at +1312.
    aarch64-elf-size "$d/$out.elf" | awk 'NR==2 && $2+$3>1280 {exit 1}'
done
"$gcc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -O3 -fno-pie -Ilinda -c linda/tiles.adb -o "$d/tiles.o"
compile linda/rays.adb
compile linda/reconcile.adb
./native/link.sh "$d/reconcile.elf" "$d/reconcile.o" -Wl,--defsym=actor=_ada_reconcile
# Specialize the headless network owner at link time. This keeps the
# unused desktop and ledger paths out of the existing 32 KiB EL0 window.
mkdir -p "$d/worker"
for source in net/initial/network linda/farm linda/authorize; do
    "$gcc" --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Oz -flto -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial -Ilinda \
        -gnatet="$d/target.atp" -c "$source.adb" -o "$d/worker/${source##*/}.o"
done
(cd "$d" && "$gcc" -mgeneral-regs-only -Oz -flto -fno-pie -nostdlib -fstack-usage \
    -Wl,-z,max-page-size=4096,--build-id=none,--gc-sections -T actor.ld \
    -Wl,--defsym=bootstrap_entries=0x40103000,--defsym=elf_file=0x40110000,--defsym=segments=0x40140000,--defsym=startup_page=0x40150000 \
    -Wl,--defsym=_ada_start=_ada_farm board.o network_start.o worker/network.o mmio.o vsock.o words.o worker/farm.o worker/authorize.o rays.o tiles.o launch.o services.o \
    disk_service.o desk_book.o image_digest.o space_loader.o keeper_policy.o work_queues.o receive_image.o images.o memory.o -o farm.elf)
aarch64-elf-objcopy -O binary "$d/farm.elf" "$d/farm.bin"
sh linda/vm.sh "$d/sql/libc.o" "$d"
build/lua/lua-5.4.8/src/lua mac/pack.lua
