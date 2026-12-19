#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
root=build/inline
mkdir -p "$root" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
# Supply the read-only trace address in x1 on the trace path only.
sed '/bl _ada_exercise/i\
    adr x1, events
' start.S > "$root/trace.S"
aarch64-elf-gcc -c inline/events.S -o "$root/events.o"

for test in fixed trace; do
  entry=start.S
  if [ "$test" = trace ]; then entry="$root/trace.S"; fi
  aarch64-elf-gcc -DREPETITIONS=1 -c "$entry" -o "$root/$test-short.o"
  aarch64-elf-gcc -DREPETITIONS=10000000 -c "$entry" -o "$root/$test-long.o"
  for form in value inout; do
    for mode in plain inline; do
      dest=$root/$test/$form-$mode
      mkdir -p "$dest"
      cp src/keel.ad? "$dest/"
      case $test in
        fixed) harness=src/exercise.adb ;;
        trace) harness=inline/exercise.adb; cp inline/inputs.ads "$dest/" ;;
      esac
      case $form in
        value) unit=keel; cp "$harness" "$dest/exercise.adb" ;;
        inout)
          unit=keel-in_place
          cp inout/keel-in_place.ad? "$dest/"
          { echo 'with Keel.In_Place;'; sed 's/S := Step (/Keel.In_Place.Step (/' "$harness"; } > "$dest/exercise.adb"
          ;;
      esac
      (
        cd "$dest"
        set -- --RTS=../../../rts -gnat2022 -mgeneral-regs-only -O2 -fpie -ffunction-sections -fdata-sections -fstack-usage
        if [ "$mode" = inline ]; then
          sed 's/with Global => null,/with Inline, Global => null,/' "$unit.ads" > spec.tmp
          mv spec.tmp "$unit.ads"
          set -- "$@" -gnatn
        fi
        aarch64-elf-gcc "$@" -gnatR3 -c "$unit.adb" >layout.txt 2>&1 || { cat layout.txt; exit 1; }
        aarch64-elf-gcc "$@" -fopt-info-inline -c exercise.adb 2>optimization.txt || { cat optimization.txt; exit 1; }
        for size in short long; do
          aarch64-elf-ld -z max-page-size=4096 -T ../../../../virt.ld --gc-sections \
            "../../$test-$size.o" "$unit.o" exercise.o ../../events.o -o "$size.elf"
          aarch64-elf-objcopy -O binary "$size.elf" "$size.img"
        done
        aarch64-elf-objdump -d short.elf >probe.dis
        echo "$test $form $mode"
        aarch64-elf-nm -S short.elf | grep -E '(_ada_exercise|__step| events)$'
        cat exercise.su
      )
    done
  done
done
