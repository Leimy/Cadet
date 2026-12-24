#!/bin/sh
# Freestanding SPARK kernel and independently linked EL0 programs.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
d=build/native/initial
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
cc=aarch64-elf-gcc
for src in kernel/initial/grants kernel/initial/regions kernel/initial/machine \
           native/initial/actors native/initial/chain native/initial/audit \
           native/initial/director native/initial/policy native/initial/parallel native/initial/worker; do
    "$cc" --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -fstack-usage -Immu -Ikernel/initial -Inative/initial -gnatet="$d/target.atp" \
        -c "$src.adb" -o "$d/${src##*/}.o"
done
"$cc" -g -c native/memory.S -o "$d/memory.o"
"$cc" -E -P native/actor.ld.S -o "$d/actor.ld"
"$cc" -c native/initial/ports.S -o "$d/ports.o"
"$cc" -c native/initial/isolation.S -o "$d/isolation.o"
for actor in chain audit director worker policy parallel; do
    set --
    layout="$d/actor.ld"
    case "$actor" in
        worker) base=0x40400000 ;;
        policy) base=0x40410000; set -- "$d/isolation.o" ;;
        *) base= ;;
    esac
    if [ -n "$base" ]; then
        layout="$d/$actor.ld"
        "$cc" -DIMAGE_PA="$base" -E -P native/actor.ld.S -o "$layout"
    fi
    aarch64-elf-ld -z max-page-size=4096 -T "$layout" --gc-sections \
        --defsym=actor=_ada_$actor -Map="$d/$actor.map" \
        "$d/ports.o" "$@" "$d/$actor.o" "$d/actors.o" "$d/memory.o" -o "$d/$actor.elf"
done
"$cc" -E -P kernel/initial/map.ld.S -o "$d/kernel.ld"
"$cc" -g -DTIMER_TEST -c kernel/initial/entry.S -o "$d/entry.o"
aarch64-elf-ld -z max-page-size=4096 -T "$d/kernel.ld" --gc-sections \
    -Map="$d/kernel.map" "$d/entry.o" "$d/machine.o" "$d/grants.o" \
    "$d/regions.o" "$d/memory.o" -o "$d/kernel.elf"
python3 -B kernel/initial/check-link.py "$d/kernel"
aarch64-elf-objcopy -j .kernel -O binary "$d/kernel.elf" "$d/kernel.bin"
aarch64-elf-objcopy -O binary "$d/kernel.elf" "$d/kernel.img"
aarch64-elf-size "$d/kernel.elf" "$d/chain.elf" "$d/audit.elf" \
    "$d/director.elf" "$d/worker.elf" "$d/policy.elf"
