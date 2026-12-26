#!/bin/sh
# Audit all input objects (even discarded sections), then every DWARF unit.
# The assembly tag 32769 is the GNU assembler DW_LANG_Mips_Assembler tag.
set -eu
base=$1
dir=${2:-$(dirname "$base")}
loads=$(awk '$1=="LOAD" && $0!="LOAD linker stubs" {print $2}' "$base.map")
expected=$(printf '%s\n' "$dir/entry.o" "$dir/machine.o" "$dir/grants.o" "$dir/regions.o" "$dir/memory.o")
[ "$loads" = "$expected" ] || { echo "Unexpected privileged link inputs: $loads" >&2; exit 1; }
info=$(aarch64-elf-readelf -wi "$base.elf")
printf '%s\n' "$info" | awk '
BEGIN {
    split("kernel/initial/entry.S kernel/initial/machine.adb kernel/initial/grants.adb kernel/initial/regions.adb native/memory.S",src)
}
/Compilation Unit @/ { unit++; top=0 }
/DW_TAG_compile_unit/ { top=1; units++ ; next }
/Abbrev Number/ { top=0 }
top && /DW_AT_name +:/ {
    if ($NF!=src[unit]) bad=1
    names++
}
top && /DW_AT_language +:/ {
    sub(/^.*DW_AT_language *: */, "")
    if ($1!=(unit==1 || unit==5 ? 32769 : 13)) bad=1
    languages++
}
END {
    if (bad || unit!=5 || units!=5 || names!=5 || languages!=5) {
        print "Privileged image must have exactly the five Ada/assembly sources" > "/dev/stderr"
        exit 1
    }
    print "PASS privileged link including boot: 3 Ada units, 2 assembly units, zero C"
}'
