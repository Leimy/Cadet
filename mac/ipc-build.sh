#!/bin/sh
# Run after mac/build.sh. Separate directory, disposable devices, no NIC.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/vz
t=$PWD/$d/ipc
mkdir -p "$t"
# Audit the actual VZ code used for this experiment. The SPARK postcondition
# alone says nothing about the order of stores around imported barriers.
# L2 slot 528 is byte offset 4224. Fail closed if code generation changes.
aarch64-elf-objdump -d --no-show-raw-insn -j .kernel "$d/kernel.elf" | awk '
/str[[:space:]]+xzr, .*#4224\]/ { step=1; remaining=24 }
remaining > 0 { remaining-- }
remaining && /bl[[:space:]].*<invalidate_asid>/ {
    if (step==3) found++
    step=(step==1 ? 2 : 0)
}
remaining && /str[[:space:]]+x[0-9]+, .*#4224\]/ { step=(step==2 ? 3 : 0) }
END {
    if (found!=1) { print "Review VZ block break/invalidate/make/invalidate order"; exit 1 }
    print "PASS buffer handoff store and invalidation order"
}'
aarch64-elf-gcc --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Os -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -Imac/board -Immu -c mac/board/page_spaces.adb -o "$t/page_spaces.o"
aarch64-elf-gcc --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Os -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial \
    -c mac/board/page_trees.adb -o "$t/page_trees.o"
for trial in ipc_trial buffer_trial revision_trial tree_trial deep_trial; do
    out=$trial
    set --
    case "$trial" in
        ipc_trial) out=trial ;;
        tree_trial|deep_trial) set -- "$t/page_trees.o" "$t/page_spaces.o" ;;
        revision_trial) set -- "$t/page_spaces.o" ;;
    esac
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial \
        -c "mac/board/$trial.adb" -o "$t/$trial.o"
    (cd "$d" && aarch64-elf-ld -z max-page-size=4096 --gc-sections -T actor.ld \
        --defsym=ipc_data=0x42000000 --defsym=_ada_start=_ada_$trial \
        board.o network_start.o services.o mmio.o vsock.o \
        "$t/$trial.o" "$@" words.o grants.o memory.o -o "$t/$out.elf")
    aarch64-elf-objcopy -O binary "$t/$out.elf" "$t/$out.bin"
done
# Permit 1 and 2 only in this test launcher. Production keeps its minimum.
sed 's/c.CPUCount<4/c.CPUCount<1/' mac/machine.m > "$t/machine.m"
cc -O2 -Wall -Werror -fobjc-arc -Imac -framework Foundation -framework Virtualization \
    "$t/machine.m" -o "$t/machine"
codesign --force --sign - --entitlements mac/virtualization.plist "$t/machine"
for disk in a b; do dd if=/dev/zero of="$t/$disk.raw" bs=1m count=1 2>/dev/null; done
./fnl mac/ipc-variants.fnl
