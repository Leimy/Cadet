#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/display/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp display/model/Collection.* display/model/Launch.* "$out/"
cd "$out"
check_model() {
    model=$1
    shift
    for mode in "$model" "$@"; do
        if [ "$mode" != "$model" ]; then
            sed "s/$mode = FALSE/$mode = TRUE/" "$model.cfg" >"$mode.cfg"
        fi
        status=0
        "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
            -config "$mode.cfg" "$model.tla" >"$mode.log" 2>&1 || status=$?
        if [ "$mode" = "$model" ]; then
            [ "$status" = 0 ] || { tail -30 "$mode.log"; exit 1; }
            grep 'distinct states found' "$mode.log"
        else
            case "$mode" in
                Early|Overwrite) invariant=Durable ;;
                AcceptOld) invariant=Fresh ;;
                Mix|IgnoreEdit) invariant=Consistent ;;
                PinEarly) invariant=Replay ;;
            esac
            [ "$status" != 0 ] && grep "Invariant $invariant is violated" "$mode.log" || exit 1
            grep '^State ' "$mode.log"
        fi
    done
}
check_model Collection Early Overwrite AcceptOld
check_model Launch Mix IgnoreEdit PinEarly
