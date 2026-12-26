#!/bin/sh
# Run after mac/build.sh. Keep the production EL1 and the two PCI disks,
# but replace the initial EL0 program on a disposable local board.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/vz
tmp=$(mktemp -d /private/tmp/cadet-dma.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
aarch64-elf-gcc --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Os -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial \
    -c mac/board/dma_trial.adb -o "$tmp/dma_trial.o"
(cd "$d" && aarch64-elf-ld -z max-page-size=4096 --gc-sections -T actor.ld \
    --defsym=_ada_start=_ada_dma_trial board.o network_start.o services.o mmio.o vsock.o \
    "$tmp/dma_trial.o" words.o memory.o -o "$tmp/trial.elf")
aarch64-elf-objcopy -O binary "$tmp/trial.elf" "$tmp/trial.bin"
build/lua/lua-5.4.8/src/lua - "$tmp" <<'END'
local dir=arg[1]
local image=assert(io.open(dir.."/test.img","wb"))
local original=assert(io.open("build/vz/desktop.img","rb"))
image:write(original:read(0x20000))
-- One second every second, with two finite child grants of 250 ms.
image:write(string.pack("<I8I8I8I8I8I8I8",3,47,1000,0,3,1000,4))
image:seek("set",0x21000)
image:write(assert(io.open(dir.."/trial.bin","rb")):read("a"))
image:seek("set",0x117ffff)
image:write("\0")
assert(image:close())
END
cc -O2 -Wall -Werror -DCADET_DMA_TRIAL -fobjc-arc -framework Foundation \
    -framework Virtualization mac/machine.m -o "$tmp/machine"
codesign --force --sign - --entitlements mac/virtualization.plist "$tmp/machine"
cp "$d/sponsors.raw" "$tmp/ledger"
cp "$d/collection.raw" "$tmp/spaces"
"$tmp/machine" 4 "$tmp/test.img" "$tmp/ledger" "$tmp/spaces" >"$tmp/result"
grep '^PASS fresh driver' "$tmp/result"
