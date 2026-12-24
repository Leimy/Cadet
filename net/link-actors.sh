#!/bin/sh
# The SPARK kernel and mixed guest load the same user programs.
set -eu
out=$1
parser=$2
for actor in nic ipv4 service client-nic client-ipv4 client-service; do
    ./native/link.sh "$out/$actor.elf" "net/$actor.c"
done
for actor in udp client-udp; do
    ./native/link.sh "$out/$actor.elf" "net/$actor.c" "$parser"
done
./native/link.sh "$out/busy.elf" net/service.c -DPAIR_WORK
