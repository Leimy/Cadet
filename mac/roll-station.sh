#!/bin/sh
# Remote macOS bundle operations for linda/roll.fnl. Run as the app owner.
set -eu
umask 077
app="$HOME/Applications/Cadet Station.app"
dir="$HOME/.cadet-worker/upgrade-$2"
next="$dir/next.app"
old="$dir/previous.app"
image=Contents/Resources/paired.img
digest() { shasum -a 256 | awk '{print $1}'; }
kernel() { dd if="$1/$image" bs=131072 count=1 2>/dev/null | digest; }
verify() {
    test -d "$1" && test ! -L "$1" || exit 1
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist")" = com.leimy.cadet.station
    codesign --verify --strict --deep "$1"
    test "$(kernel "$1")" = "$2"
}
quit_app() {
    test "$(ps -p "$1" -o comm=)" = "$app/Contents/MacOS/Cadet Station"
    osascript -l JavaScript -e "ObjC.import('AppKit'); $.NSRunningApplication.runningApplicationWithProcessIdentifier($1).terminate" | grep -qx true
    for i in $(seq 1 100); do
        if ! kill -0 "$1" 2>/dev/null; then return; fi
        sleep 0.1
    done
    echo "Station did not quit cleanly" >&2
    exit 1
}
case "$1" in
    prepare)
        verify "$app" "$3"
        mkdir "$dir"
        cat > "$dir/kernel"
        test "$(wc -c < "$dir/kernel")" -eq 131072
        test "$(digest < "$dir/kernel")" = "$4"
        ditto "$app" "$next"
        dd if="$dir/kernel" of="$next/$image" bs=131072 count=1 conv=notrunc 2>/dev/null
        codesign --force --sign - "$next"
        verify "$next" "$4"
        cmp "$app/Contents/MacOS/machine" "$next/Contents/MacOS/machine"
        cmp "$app/$image" "$next/$image" 131072 131072
        ;;
    replace)
        verify "$app" "$3"
        verify "$next" "$4"
        test ! -e "$old"
        test "$(ps -p "$5" -o comm=)" = "$app/Contents/MacOS/machine"
        pid=$(ps -p "$5" -o ppid= | tr -d ' ')
        quit_app "$pid"
        touch "$dir/stopped"
        mv "$app" "$old"
        mv "$next" "$app"
        ;;
    start)
        verify "$app" "$4"
        open -g "$app"
        ;;
    verify)
        verify "$old" "$3"
        verify "$app" "$4"
        cmp "$old/$image" "$app/$image" 131072 131072
        cmp "$old/Contents/MacOS/machine" "$app/Contents/MacOS/machine"
        test "$(ps -p "$5" -o comm=)" = "$app/Contents/MacOS/machine"
        ;;
    restore)
        test -f "$dir/stopped" || exit 0
        if test -d "$old"; then
            verify "$old" "$3"
            if test -d "$app"; then
                test "$(kernel "$app")" = "$4"
                for pid in $(pgrep -x 'Cadet Station' || true); do
                    if test "$(ps -p "$pid" -o comm=)" = "$app/Contents/MacOS/Cadet Station"; then quit_app "$pid"; fi
                done
                mv "$app" "$dir/rejected.app"
            fi
            mv "$old" "$app"
        fi
        verify "$app" "$3"
        open -g "$app"
        ;;
    *) exit 2 ;;
esac
