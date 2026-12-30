#!/bin/sh
# Audit all input objects (even discarded sections), then every DWARF unit.
# The assembly tag 32769 is the GNU assembler DW_LANG_Mips_Assembler tag.
set -eu
base=$1
dir=${2:-$(dirname "$base")}
loads=$(awk '$1=="LOAD" && $0!="LOAD linker stubs" {print $2}' "$base.map")
expected=$(printf '%s\n' "$dir/entry.o" "$dir/machine.o" "$dir/grants.o" "$dir/regions.o" "$dir/memory.o")
warm=0
if [ "${3:-}" = --warm ]; then
    warm=1
    expected=$(printf '%s\n' "$expected" "$dir/warm_policy.o")
fi
[ "$loads" = "$expected" ] || { echo "Unexpected privileged link inputs: $loads" >&2; exit 1; }
info=$(aarch64-elf-readelf -wi "$base.elf")
printf '%s\n' "$info" | awk -v warm="$warm" '
BEGIN {
    split("kernel/initial/entry.S kernel/initial/machine.adb kernel/initial/grants.adb kernel/initial/regions.adb native/memory.S mac/board/warm_policy.adb",src)
    required=5+warm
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
    if (bad || unit!=required || units!=required || names!=required || languages!=required) {
        print "Privileged image must have exactly the approved Ada/assembly sources" > "/dev/stderr"
        exit 1
    }
    printf "PASS privileged link including boot: %d Ada units, 2 assembly units, zero C\n", 3+warm
}'
# Warm boards audit their separate handoff page in mac/warm-build.sh.
# A relocatable link used by the rejection test has no .kernel yet.
section=
if aarch64-elf-objdump -h "$base.elf" | grep -q ' \.kernel '; then section='-j .kernel'; fi
# Regression guard for the two instruction sequences in the translation
# model. The CPU semantics and the paths reaching them remain trusted.
aarch64-elf-objdump -d --no-show-raw-insn $section "$base.elf" | awk '
/^[[:xdigit:]]+ <.*>:/ { label=$2; next }
NF<2 { next }
$2=="tlbi" { count++; if (label=="<enable>:" && $3=="vmalle1") boot++ }
label=="<invalidate_asid>:" {
    $1=""; sub(/^ /,"")
    invalidate=invalidate $0 "|"
}
label=="<selected>:" && !released {
    if ($2=="stlr") {
        released=1
        ordered=(a=="dsb ishst" && b=="msr ttbr0_el1, x1" && c=="isb" &&
                 d=="adr x9," && $3=="xzr," && $4=="[x9]")
    }
    a=b; b=c; c=d
    d=$2
    if (NF>=3) d=d " " $3
    if ($2=="msr") d=d " " $4
}
END {
    if (invalidate!="lsl x0, x0, #48|dsb ishst|tlbi aside1is, x0|dsb ish|isb|ret|" ||
        count!=2 || boot!=1 || !ordered) {
        print "Unexpected ASID invalidation or root handoff sequence" > "/dev/stderr"
        exit 1
    }
    print "PASS broadcast ASID retirement and root switch before unlock"
}'
