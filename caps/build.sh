#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
# The default preserves the original boot selectors. Compact layouts change
# only local slot numbers and capacity. The eight epoch counters stay fixed.
n=${1:-8}
case "$n" in
  8) give=3; revoke=6; receive=5; out=build/caps ;;
  4) give=3; revoke=4; receive=2; out=build/caps/slots-4 ;;
  2) give=2; revoke=1; receive=2; out=build/caps/slots-2 ;;
  *) echo "usage: $0 [8|4|2]" >&2; exit 2 ;;
esac
./mmu/build.sh >/dev/null
mkdir -p "$out/proof" "$out/src"
cat > "$out/src/layout.ads" <<EOF
package Layout with Pure is
   Capacity : constant := $n;
   Grant_Slot : constant := $give;
   Control_Slot : constant := $revoke;
   Receive_Slot : constant := $receive;
end Layout;
EOF
# Use exactly the same dispatch source with the alternative Authority package.
cp ipc/rendezvous.ad? "$out/src/"
for unit in authority rendezvous attachments; do
  src=caps
  if [ "$unit" = rendezvous ]; then src=$out/src; fi
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie -gnatn \
    -ffunction-sections -fdata-sections -fstack-usage -Isrc -Iinout -Icaps -I"$out/src" \
    -c "$src/$unit.adb" -o "$out/$unit.o"
done
aarch64-elf-gcc -DGRANT_SLOT="$give" -DCONTROL_SLOT="$revoke" -DRECEIVE_SLOT="$receive" \
  -c caps/user.S -o "$out/demo-user.o"
for mode in shared split; do
  dir=$out/$mode
  mkdir -p "$dir"
  for name in probe million demo; do
    set -- "build/mmu/$mode/entry.o" "build/mmu/$mode/enable.o" "build/ipc/$name-user.o"
    if [ "$name" = demo ]; then
      aarch64-elf-objcopy --redefine-sym ipc_dispatch=ipc_attachments \
        "build/mmu/$mode/entry.o" "$dir/demo-entry.o"
      set -- "$dir/demo-entry.o" "build/mmu/$mode/enable.o" "$out/demo-user.o" "$out/attachments.o"
    fi
    aarch64-elf-ld -z max-page-size=4096 -T mmu/map.ld --gc-sections -Map="$dir/$name.map" \
      "$@" build/mmu/pages.o \
      "$out/rendezvous.o" "$out/authority.o" build/ipc/keel-in_place.o -o "$dir/$name.elf"
    aarch64-elf-objcopy -O binary "$dir/$name.elf" "$dir/$name.img"
    aarch64-elf-objdump -d "$dir/$name.elf" > "$dir/$name.dis"
  done
done
