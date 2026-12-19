#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
    tcg) cpu=cortex-a53 ;;
    hvf) cpu=host ;;
    *) echo "usage: $0 tcg|hvf SOCKET [native|fennel]" >&2; exit 2 ;;
esac
case ${3:-fennel} in
    fennel) image=build/formula/storage.img ;;
    native) image=build/native/storage.img ;;
    *) echo "choose fennel or native" >&2; exit 2 ;;
esac
exec timeout 8 qemu-system-aarch64 -machine virt,gic-version=3 -smp 4 \
    -m 1G -nodefaults -display none -nic none -no-reboot -cpu "$cpu" -accel "$1" \
    -chardev "socket,id=store,path=$2" -serial chardev:store -kernel "$image"
