#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
mkdir -p build/net/web/proof
log=build/net/web/prove.log
if ! gnatprove -Pnet/web/web.gpr -U -j4 --mode=all --report=all --level=2 \
        --checks-as-errors=on --timeout=4 >"$log" 2>&1; then
    grep -A3 -E 'error:|medium:|high:|low:' "$log" || tail -16 "$log"
    exit 1
fi
grep 'Success: all checks proved' "$log"
# Fail if a later refactor silently drops a critical body from the proof.
awk '
BEGIN {
    split("Web_NIC.Post Web_NIC.Collect Web_IPv4.Process Web_TCP.Serve Web_TCP.Emit Web_TCP.Process Web_HTTP.Dispatch Web_Packets.Check Web_Channels.Ask Web_Channels.Next Web_HTTP.Request Web_Sites.Publish Web_Store.Serve Web_Store.Definitions Environments.Apply Environments.Choose Environments.Merge Web_Store.Expose Web_Block.Copy Programs.Apply Journal.Commit Journal.Recover Virtblk.Transfer", names)
    for (i in names) required[names[i]]=1
}
$1 in required {
    if (!/and 0 pragma Assume statements\) and proved/ || /skipped;/) {
        print "Incomplete proof", $1
        bad=1
    }
    delete required[$1]
}
END {
    for (name in required) { print "Missing proof", name; bad=1 }
    if (bad) exit 1
}' build/net/web/proof/gnatprove/gnatprove.out
