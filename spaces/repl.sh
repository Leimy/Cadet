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
cc -std=c17 -Wall -Wextra -Werror -O2 -I"$src" spaces/shell.c spaces/journal.c \
    "$src/liblua.a" -lm -o "$bin.$$"
mv "$bin.$$" "$bin"
case "$#" in
    0) exec "$bin" .cadet ;;
    1) case "$1" in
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
            reads=$(mktemp -d build/spaces/reads.XXXXXX)
            echo "Read tracking checks in $reads"
            "$bin" "$reads" spaces/reads.fnl
            "$bin" "$reads" spaces/reads-reopen.fnl
            exit 0 ;;
        *.fnl) exec "$bin" .cadet "$1" ;;
    esac ;;
esac
echo "Usage: ./spaces/repl.sh [--demo|--check|file.fnl]" >&2
exit 2
