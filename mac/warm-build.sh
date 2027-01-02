#!/bin/sh
# Opt-in VZ test board. No packaged kernel or live volume is modified.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/vz
t=$d/warm
live=
images="1 2 3 4"
if [ "${1:-}" = --desktop ]; then
    t=$d/live-kernel
    live=-DKEEL_LIVE
    images=${2:-1}
    case "$images" in
        [1-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5]) ;;
        *) echo "Choose a build number from 1 to 255" >&2; exit 1;;
    esac
fi
mkdir -p "$t"
gcc=aarch64-elf-gcc
compile() {
    "$gcc" --RTS=build/rts -gnat2022 -g -mgeneral-regs-only "$1" -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial -Ilinda \
        -c "$2" -o "$3"
}
if [ -z "$live" ]; then
    mkdir -p "$t/spaces"
    compile -Os mac/board/warm_trial.adb "$t/warm_trial.o"
    (cd "$d" && aarch64-elf-ld -z max-page-size=4096 --gc-sections -T actor.ld \
        --defsym=_ada_start=_ada_warm_trial board.o network_start.o services.o mmio.o vsock.o \
        warm/warm_trial.o words.o grants.o memory.o -o warm/init.elf)
    aarch64-elf-objcopy -O binary "$t/init.elf" "$t/init.bin"
fi
"$gcc" -DAPPLE_VZ -DKEEL_WARM -E -P kernel/initial/map.ld.S -o "$t/kernel.ld"
for n in $images; do
    dir=$t/$n
    mkdir -p "$dir"
    opt=-Os
    if [ "$n" = 2 ] || [ "$n" -ge 5 ]; then opt=-O2; fi
    for unit in grants regions machine; do
        compile "$opt" kernel/initial/$unit.adb "$dir/$unit.o"
    done
    compile -Os mac/board/warm_policy.adb "$dir/warm_policy.o"
    test -z "$(aarch64-elf-nm -u "$dir/warm_policy.o")"
    if aarch64-elf-objdump -d "$dir/warm_policy.o" | grep -Eq '(^|[^[:alnum:]_])sp([^[:alnum:]_]|$)'; then
        echo "Recovery decision needs a stack" >&2
        exit 1
    fi
    "$gcc" -g -c native/memory.S -o "$dir/memory.o"
    "$gcc" -g -DTIMER_TEST -DAPPLE_VZ -DKEEL_WARM=$n $live -c kernel/initial/entry.S -o "$dir/entry.o"
    aarch64-elf-ld -z max-page-size=4096 -T "$t/kernel.ld" --gc-sections -Map="$dir/kernel.map" \
        "$dir/entry.o" "$dir/machine.o" "$dir/grants.o" "$dir/regions.o" "$dir/memory.o" "$dir/warm_policy.o" -o "$dir/kernel.elf"
    ./kernel/initial/check-link.sh "$dir/kernel" "$dir" --warm
    aarch64-elf-objcopy -O binary "$dir/kernel.elf" "$dir/kernel.img"
    aarch64-elf-objcopy -O binary -j .handoff "$dir/kernel.elf" "$dir/handoff.bin"
    test -s "$dir/handoff.bin"
    aarch64-elf-objdump -d -j .handoff "$dir/kernel.elf" | grep -q '<warm_policy>:'
    cmp "$t/1/handoff.bin" "$dir/handoff.bin"
    test "$(stat -f %z "$dir/kernel.img")" -le 65536
    aarch64-elf-strip -s "$dir/kernel.elf" -o "$dir/checked.elf"
    mv "$dir/checked.elf" "$dir/boot.elf"
done
if [ -n "$live" ]; then
    if [ "$images" = 1 ]; then
        for role in desktop collection; do
            engine=desktop-book
            mode=STATION_SPACE
            if [ "$role" = collection ]; then engine=collection; mode=STATION_BOOK; fi
            id=$(shasum -a 256 "$d/sql/$engine.elf" | cut -d ' ' -f1)
            ./native/link.sh "$t/$role-entry.elf" sql/start.S -DLIVE_DESKTOP "-D$mode" "-DENGINE_ID=\"$id\""
        done
        ./fnl mac/warm-pack.fnl
    fi
    echo "Checked desktop kernel $t/$images/boot.elf"
    exit
fi
for disk in a b; do dd if=/dev/zero of="$t/$disk.raw" bs=1m count=1 2>/dev/null; done
env -u CADET_LIVE -u KEEL_SELECT -u KEEL_PARENT -u KEEL_IMAGE KEEL_BUILD=yes \
    build/mac/Cadet.app/Contents/MacOS/cadet-repl "$t/spaces" mac/kernel-spaces.fnl
