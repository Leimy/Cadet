#!/bin/sh
# Exercise both halves of the guard without changing the boot artifacts.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
original=${1:-build/native/initial}
tmp=$(mktemp -d /private/tmp/keel-link.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
set --
for name in entry machine grants regions memory; do
    cp "$original/$name.o" "$tmp/"
    set -- "$@" "$tmp/$name.o"
done
link() {
    aarch64-elf-ld -r -Map="$tmp/probe.map" -o "$tmp/probe.elf" "$@"
}
reject() {
    if kernel/initial/check-link.sh "$tmp/probe" 2>"$tmp/log"; then
        echo "Unexpectedly accepted C in privileged image" >&2
        exit 1
    fi
    grep -q "$1" "$tmp/log" || { cat "$tmp/log" >&2; exit 1; }
}
link "$@"
kernel/initial/check-link.sh "$tmp/probe"
aarch64-elf-gcc -g -ffreestanding -c native/clerk.c -o "$tmp/foreign.o"
link "$@" "$tmp/foreign.o"
reject "Unexpected privileged link inputs"
mv "$tmp/foreign.o" "$tmp/machine.o"
link "$@"
reject "Privileged image must have exactly"
echo "PASS privileged build refused both extra and renamed C objects"
