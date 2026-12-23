#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
src=build/lua/lua-5.4.8/src
if [ ! -f "$src/liblua.a" ] || [ ! -f build/policy/fennel ]; then
    echo "Build the host Lua and Fennel tools with ./policy/host.sh first." >&2
    exit 1
fi
mkdir -p build/spaces
# Separate build output lets a demo run alongside the persistent session.
bin="$(/bin/pwd)/build/spaces/cadet"
cc -std=c17 -Wall -Wextra -Werror -O2 -I"$src" spaces/shell.c spaces/journal.c spaces/guest-repl.c \
    "$src/liblua.a" -lm -o "$bin.$$"
mv "$bin.$$" "$bin"
case "$#" in
    0) exec "$bin" .cadet ;;
    1) case "$1" in
        --build) exit 0 ;;
        --archive)
            if [ ! -d .cadet/main ]; then echo "No saved Spaces to archive."; exit 0; fi
            exec "$bin" .cadet --archive ;;
        --fresh) exec "$bin" "$(mktemp -d build/spaces/fresh.XXXXXX)" ;;
        --demo) exec "$bin" "$(mktemp -d build/spaces/demo.XXXXXX)" --demo ;;
        --check)
            dir=$(mktemp -d build/spaces/actors.XXXXXX)
            echo "Fork checks in $dir"
            "$bin" "$dir" spaces/forks.fnl
            "$bin" "$dir" spaces/resume.fnl
            # Exercise the real interactive evaluator as well as file mode.
            "$bin" "$dir" --repl < spaces/repl-test.fnl > "$dir/transcript" 2>&1
            grep -q 'REPL result.*126' "$dir/transcript" || { cat "$dir/transcript"; exit 1; }
            echo "PASS interactive Fennel evaluation against a reopened fork"
            discovery=$(mktemp -d build/spaces/discovery.XXXXXX)
            "$bin" "$discovery" spaces/discovery.fnl
            namespaces=$(mktemp -d build/spaces/namespaces.XXXXXX)
            echo "Namespace checks in $namespaces"
            CADET_PHASE=setup "$bin" "$namespaces" spaces/namespaces.fnl
            CADET_PHASE=reopen "$bin" "$namespaces" spaces/namespaces.fnl
            supervision=$(mktemp -d build/spaces/supervision.XXXXXX)
            CADET_PHASE=setup "$bin" "$supervision" spaces/supervision.fnl
            CADET_PHASE=reopen "$bin" "$supervision" spaces/supervision.fnl
            reads=$(mktemp -d build/spaces/reads.XXXXXX)
            echo "Read tracking checks in $reads"
            "$bin" "$reads" spaces/reads.fnl
            "$bin" "$reads" spaces/reads-reopen.fnl
            formulas=$(mktemp -d build/spaces/formulas.XXXXXX)
            echo "Formula checks in $formulas"
            "$bin" "$formulas" spaces/formulas.fnl
            "$bin" "$formulas" spaces/formulas-reopen.fnl
            backup=$(mktemp -d build/spaces/archive.XXXXXX)
            cp -R "$formulas" "$backup/.cadet"
            (cd "$backup" && "$bin" .cadet --archive)
            test ! -d "$backup/.cadet"
            diff -r "$formulas" "$backup"/.cadet-archive/*/.cadet
            # The source fixture remains available for inspection until clean.sh.
            rm -rf -- "$backup"
            echo "PASS archive preserved all journals, definitions and fork origins"
            exit 0 ;;
        *.fnl) exec "$bin" .cadet "$1" ;;
    esac ;;
    2) if [ "$1" = --fresh ]; then
           case "$2" in *.fnl) exec "$bin" "$(mktemp -d build/spaces/fresh.XXXXXX)" "$2" ;; esac
       fi ;;
esac
echo "Usage: ./spaces/repl.sh [--fresh [file.fnl]|--demo|--archive|--check|--build|file.fnl]" >&2
exit 2
