#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
src=build/lua/lua-5.4.8/src
mkdir -p build/spaces
cc -std=c17 -Wall -Wextra -Werror -O2 -I"$src" spaces/loopback.c spaces/guest.c spaces/journal.c "$src/liblua.a" -lm -o build/spaces/loopback
case "${1:-replay}" in
    replay) exec ./build/spaces/loopback replay "$(mktemp -d build/spaces/run.XXXXXX)" ;;
    tcg|hvf) exec ./build/spaces/loopback live "$1" "$(mktemp -d build/spaces/run.XXXXXX)" ;;
    reopen) exec ./build/spaces/loopback reopen "${2:?missing run directory}" ;;
    compact)
        dir=$(mktemp -d build/spaces/run.XXXXXX)
        ./build/spaces/loopback compact "${2:-tcg}" "$dir"
        exec ./build/spaces/loopback verify "$dir"
        ;;
    recovery)
        # Use disposable copies for tail recovery and rejection tests.
        root=$(mktemp -d build/spaces/recovery.XXXXXX)
        original=$(mktemp -d build/spaces/run.XXXXXX)
        ./build/spaces/loopback live tcg "$original"
        cp -R "$original" "$root/"
        copy="$root/${original##*/}"
        printf '00000007 040 publish 1 v1' >> "$copy/space.log"
        ./build/spaces/loopback reopen "$copy"
        cmp "$original/space.log" "$copy/space.log"
        printf '00000007 040 short\n' >> "$copy/space.log"
        cp "$copy/space.log" "$root/before"
        if ./build/spaces/loopback reopen "$copy" >"$root/error" 2>&1; then
            echo "unexpected success with malformed complete record" >&2
            exit 1
        fi
        grep -q 'incorrect sequence or length' "$root/error"
        cmp "$root/before" "$copy/space.log"
        echo "PASS repaired incomplete append and refused malformed complete record"
        ;;
    *) echo "usage: $0 [replay|tcg|hvf|reopen RUN_DIR|recovery|compact [tcg|hvf]]" >&2; exit 2 ;;
esac
