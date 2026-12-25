#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/display/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp display/model/Collection.* display/model/Launch.* display/model/Autostart.* display/model/Trial.* "$out/"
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
                IgnoreOwner|PayMissing) invariant=Authorized ;;
                SkipCheck) invariant=Checked ;;
                ReplayGrant|KeepTicket) invariant=Once ;;
                Rewire) invariant=Isolated ;;
            esac
            [ "$status" != 0 ] && grep "Invariant $invariant is violated" "$mode.log" || exit 1
            grep '^State ' "$mode.log"
        fi
    done
}
check_model Collection Early Overwrite AcceptOld
check_model Launch Mix IgnoreEdit PinEarly
check_model Autostart IgnoreOwner PayMissing ReplayGrant Rewire
check_model Trial KeepTicket SkipCheck
