#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if ! test -f build/display/vz.img || ! test -f build/display/scene.elf; then
    ./display/build.sh
fi
./spaces/repl.sh --build
cc -Wall -Werror -fobjc-arc -framework Cocoa display/paper.m -o build/display/paper
exec python3 -B display/terminal.py "$@"
