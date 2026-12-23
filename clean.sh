#!/bin/sh
# Preview by default. Only the temporary trees created by test harnesses
# and clean checkout builds belong here. Keep interactive fresh/demo roots.
set -eu
cd "$(dirname "$0")"
case "$#:${1-}" in
    0:) apply=no ;;
    1:--apply) apply=yes ;;
    *) echo "Usage: ./clean.sh [--apply]" >&2; exit 2 ;;
esac
test -d build || exit 0
test ! -L build || { echo "Refusing a symlinked build root" >&2; exit 1; }
root=$(pwd -P)
# Check only this user's open files. Never proceed with an incomplete scan.
opened=$(lsof -nP -a -u "$(id -un)" -Fn)
set --
for stem in formula/clean native/check native/clean native/detach \
    storage/check storage/clean storage/install \
    spaces/actors spaces/checkout spaces/formulas \
    spaces/ledgers spaces/namespaces spaces/reads spaces/recovery spaces/routes spaces/run spaces/supervision
do
    test ! -L "build/${stem%/*}" || continue
    for dir in "build/$stem".??????; do
        test -d "$dir" && test ! -L "$dir" || continue
        case "${dir##*.}" in *[!A-Za-z0-9]*) continue ;; esac
        if test -e "$dir/.git" || test -e "$dir/.cadet" || test -e "$dir/.cadet-live" || test -e "$dir/.cadet-archive"; then
            continue
        fi
        case "$opened" in *"n$root/$dir"*) echo "In use: $dir" >&2; continue ;; esac
        set -- "$@" "$dir"
    done
done
if [ "$#" = 0 ]; then echo "No disposable test directories."; exit 0; fi
du -sch "$@"
if [ "$apply" = yes ]; then
    rm -rf -- "$@"
    echo "Removed $# disposable test directories."
else
    echo "Preview of $# test directories. Stop tests and run ./clean.sh --apply to remove them."
fi
