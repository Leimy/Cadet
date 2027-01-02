#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/sql
s=$d/sqlite-amalgamation-3550000
rt=compiler-rt-21.1.8.src
mkdir -p "$d"
fetch() {
    if [ ! -f "$d/$1" ]; then
        curl -fL "$2" -o "$d/$1.part"
        mv "$d/$1.part" "$d/$1"
    fi
    printf '%s  %s\n' "$3" "$d/$1" | shasum -a 256 -c -
}
fetch sqlite.zip https://www.sqlite.org/2026/sqlite-amalgamation-3550000.zip \
    c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782
fetch compiler-rt.tar.xz "https://github.com/llvm/llvm-project/releases/download/llvmorg-21.1.8/$rt.tar.xz" \
    dd54ae21aee1780fac59445b51ebff601ad016b31ac3a7de3b21126fd3ccb229
mode=${1:-}
escrow=
cut=
if [ "$mode" = --dispatch-cut ]; then
    mode=--station
    cut=build/linda/dispatch-cut
fi
if [ "$mode" = --order-cut ] || [ "$mode" = --order-rollback ]; then
    cut=build/warehouse/${mode#--}
    mode=--warehouse
fi
if [ "$mode" = --warehouse ]; then
    mode=--station
    escrow=build/warehouse/escrow.o
fi
if [ "$mode" != --engine ] && [ "$mode" != --station ]; then
    ./disk/build.sh
    ./net/stack-build.sh --extended
fi
# The resident profile reuses the same freestanding engine and VFS.
# Use the target C headers only. All arithmetic stays in general registers.
set -- -target aarch64-none-elf -mabi=aapcs-soft -mgeneral-regs-only -ffp-contract=off \
    -ffreestanding -fno-pie -ffunction-sections -fdata-sections -fno-stack-protector -fno-asynchronous-unwind-tables -Os -std=gnu11 \
    -isystem "$(dirname "$(aarch64-elf-gcc -print-file-name=libc.a)")/../include" \
    -I"$s" -Inative -fno-builtin -DNDEBUG -DSQLITE_OS_OTHER=1 -DSQLITE_THREADSAFE=0 -DSQLITE_TEMP_STORE=3 \
    -DSQLITE_OMIT_JSON -DSQLITE_ZERO_MALLOC -DSQLITE_MAX_MMAP_SIZE=0 \
    -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_OMIT_WAL -DSQLITE_ENABLE_MEMSYS5 \
    -DSQLITE_OMIT_AUTOINIT -DSQLITE_DEFAULT_MEMSTATUS=0 -DSQLITE_DEFAULT_PAGE_SIZE=1024 \
    -DSQLITE_DEFAULT_CACHE_SIZE=-32 -DSQLITE_OMIT_SHARED_CACHE \
    -DSQLITE_OMIT_DEPRECATED -DSQLITE_OMIT_TRACE -DSQLITE_OMIT_LOCALTIME \
    -DSQLITE_OMIT_TCL_VARIABLE \
    -DSQLITE_MAX_EXPR_DEPTH=48 -DSQLITE_MAX_COMPOUND_SELECT=24 -DSQLITE_MAX_COLUMN=128
if [ ! -f "$d/sqlite3.o" ] || [ sql/build.sh -nt "$d/sqlite3.o" ]; then
    unzip -oq "$d/sqlite.zip" -d "$d"
    tar -xf "$d/compiler-rt.tar.xz" -C "$d" "$rt/lib/builtins" "$rt/LICENSE.TXT"
    clang "$@" -c "$s/sqlite3.c" -o "$d/sqlite3.o"
fi
objects=""
for f in adddf3 divdf3 comparedf2 fixdfdi fixdfsi fixunsdfdi floatdidf floatundidf \
         muldf3 subdf3 fixunsdfsi floatsidf floatunsidf extendsfdf2 fp_mode; do
    objects="$objects $d/rt-$f.o"
    clang "$@" -c "$d/$rt/lib/builtins/$f.c" -o "$d/rt-$f.o"
done
if [ "$mode" = --station ]; then
    out=build/net/initial
    board=
    if [ "${CADET_VZ:-}" = 1 ]; then
        out=build/vz/sql
        mkdir -p "$out"
        board=-DAPPLE_VZ
    fi
    if [ -n "$cut" ] && [ -z "$escrow" ]; then
        test -z "$board"
        out=$cut
        mkdir -p "$out"
        set -- "$@" -DCADET_DISPATCH_CUT
    fi
    if [ -n "$escrow" ]; then
        test -z "$board"
        out=${cut:-build/warehouse/build/net/initial}
        case "$cut" in
            */order-cut) set -- "$@" -DCADET_ORDER_CUT ;;
            */order-rollback) set -- "$@" -DCADET_ORDER_ROLLBACK ;;
        esac
        mkdir -p "$out"
        aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
            -ffunction-sections -Iwarehouse -c warehouse/escrow.adb -o "$escrow"
        set -- "$@" -DCADET_WAREHOUSE
    fi
    for unit in virtblk local_block; do
        aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
            -fno-tree-loop-distribute-patterns -Idisk -c "disk/$unit.adb" -o "$out/$unit.o"
    done
    aarch64-elf-gcc $board -c disk/registers.S -o "$out/registers.o"
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fno-tree-loop-distribute-patterns -Inet -c net/paint_codec.adb -o "$out/paint_codec.o"
    sources="sql/vfs sql/libc net/service net/space-service net/station-book"
    for src in $sources; do
        clang "$@" -Wall -Wextra -Werror -DSTATION_SPACE -c "$src.c" -o "$out/${src##*/}.o"
    done
    guard=build/display/initial/space_guard.o
    if [ -n "$board" ]; then guard=build/vz/space_guard.o; fi
    aarch64-elf-ld -z max-page-size=4096 --gc-sections --defsym=station_image=1 -T sql/engine.ld \
        "$out/service.o" "$out/space-service.o" "$out/paint_codec.o" $escrow "$out/vfs.o" "$out/libc.o" \
        "$out/virtblk.o" "$out/local_block.o" "$out/registers.o" "$guard" \
        "$d/sqlite3.o" $objects build/native/libcadet.a -o "$out/space.elf"
    id=$(shasum -a 256 "$out/space.elf" | cut -d ' ' -f1)
    ./native/link.sh "$out/station.elf" sql/start.S -DSTATION_SPACE "-DENGINE_ID=\"$id\""
    if [ -n "$cut" ]; then exit 0; fi
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -Inet -c net/station_grants.adb -o "$out/station_grants.o"
    aarch64-elf-ld -z max-page-size=4096 --gc-sections --defsym=book_image=1 -T sql/engine.ld \
        "$out/station-book.o" "$out/station_grants.o" "$out/vfs.o" "$out/libc.o" \
        "$out/virtblk.o" "$out/local_block.o" "$out/registers.o" \
        "$d/sqlite3.o" $objects build/native/libcadet.a -o "$out/book.elf"
    if [ -n "$board" ]; then
        clang "$@" -Wall -Wextra -Werror -DSTATION_SPACE -c linda/projection.c -o "$out/projection.o"
        aarch64-elf-ld -z max-page-size=4096 --gc-sections --defsym=book_image=1 -T sql/engine.ld \
            "$out/projection.o" "$out/vfs.o" "$out/libc.o" "$out/virtblk.o" "$out/local_block.o" "$out/registers.o" \
            "$d/sqlite3.o" $objects build/native/libcadet.a -o "$out/projection.elf"
        id=$(shasum -a 256 "$out/projection.elf" | cut -d ' ' -f1)
        ./native/link.sh "$out/projection-entry.elf" sql/start.S -DSTATION_BOOK "-DENGINE_ID=\"$id\""
    fi
    id=$(shasum -a 256 "$out/book.elf" | cut -d ' ' -f1)
    ./native/link.sh "$out/book-entry.elf" sql/start.S -DSTATION_BOOK "-DENGINE_ID=\"$id\""
    for unit in grants reconciliation receipt_store desk_receipts; do
        aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
            -ffunction-sections -fdata-sections -Istorage -c "storage/$unit.adb" -o "$out/$unit.o"
    done
    clang "$@" -Wall -Wextra -Werror -c display/desktop-book.c -o "$out/desktop-book.o"
    aarch64-elf-ld -z max-page-size=4096 --gc-sections --defsym=station_image=1 -T sql/engine.ld \
        "$out/desktop-book.o" "$out/grants.o" "$out/reconciliation.o" "$out/receipt_store.o" \
        "$out/desk_receipts.o" "$out/vfs.o" "$out/libc.o" "$out/virtblk.o" "$out/local_block.o" \
        "$out/registers.o" "$d/sqlite3.o" $objects build/native/libcadet.a -o "$out/desktop-book.elf"
    id=$(shasum -a 256 "$out/desktop-book.elf" | cut -d ' ' -f1)
    ./native/link.sh "$out/desktop-entry.elf" sql/start.S -DSTATION_SPACE "-DENGINE_ID=\"$id\""
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -c display/initial/collection_guard.ads -o "$out/collection_guard.o"
    for unit in channels programs environments; do
        aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
            -ffunction-sections -fno-tree-loop-distribute-patterns -Idisk -c disk/$unit.adb -o "$out/$unit.o"
    done
    clang "$@" $board -I"$out/.." -Wall -Wextra -Werror -c display/collection.c -o "$out/collection.o"
    aarch64-elf-ld -z max-page-size=4096 --gc-sections --defsym=book_image=1 -T sql/engine.ld \
        "$out/collection.o" "$out/collection_guard.o" "$out/environments.o" "$out/programs.o" "$out/channels.o" $escrow "$out/vfs.o" "$out/libc.o" \
        "$out/virtblk.o" "$out/local_block.o" "$out/registers.o" "$d/sqlite3.o" $objects build/native/libcadet.a -o "$out/collection.elf"
    id=$(shasum -a 256 "$out/collection.elf" | cut -d ' ' -f1)
    ./native/link.sh "$out/collection-entry.elf" sql/start.S -DSTATION_BOOK -DDESKTOP_ENTRY "-DENGINE_ID=\"$id\""
    aarch64-elf-size "$out/desktop-book.elf" "$out/collection.elf"
    exit
fi
# The hosted ledger and this native EL0 actor use the same SPARK policy.
for unit in storage/grants storage/reconciliation storage/receipt_store sql/receipt_actor; do
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fdata-sections -Istorage -Isql -c "$unit.adb" -o "$d/${unit##*/}.o"
done
clang "$@" -Wall -Wextra -Werror -Dbook=ledger_transaction -c sql/book.c -o "$d/book.o"
for f in engine vfs libc; do
    clang "$@" -Wall -Wextra -Werror -c "sql/$f.c" -o "$d/$f.o"
done
aarch64-elf-ld -z max-page-size=4096 --gc-sections -T sql/engine.ld \
    "$d/engine.o" "$d/book.o" "$d/grants.o" "$d/receipt_actor.o" "$d/receipt_store.o" "$d/reconciliation.o" \
    "$d/vfs.o" "$d/libc.o" "$d/sqlite3.o" $objects \
    build/native/libcadet.a -o "$d/engine.elf"
# The sponsor receipt pins this small entry ELF, including the build's
# engine identity. The large ELF itself is part of the trusted boot profile.
id=$(shasum -a 256 "$d/engine.elf" | cut -d ' ' -f1)
test "${#id}" = 64
./native/link.sh "$d/start.elf" sql/start.S "-DENGINE_ID=\"$id\""
aarch64-elf-size "$d/engine.elf"
