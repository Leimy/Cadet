#!/bin/sh
# Exercise the packaged VM against an existing resident with disposable disks.
set -eu
export CADET_STATION=${1:-stud1.local}
cd "$(dirname "$0")/.."
app=$PWD/build/mac/Cadet.app
tmp=$(mktemp -d /private/tmp/cadet-live.XXXXXX)
finish() {
    # Darwin may leave a FIFO reader polling indefinitely after the last close.
    (printf x >&3) || :
    exec 3>&-
    local_pid=$runner
    runner=
    wait "$local_pid"
}
cleanup() {
    if [ -n "${runner:-}" ]; then finish || :; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
mkdir "$tmp/Spaces" "$tmp/compile" "$tmp/Compiler Cache"
cd "$app/Contents/Resources"
export CADET_LIVE="$tmp/link" CADET_IMAGES="$tmp/compile" CADET_HOME="$tmp/Spaces" CADET_BOOT_MS=150
export CADET_LEDGER_DISK="$CADET_HOME/sponsors.raw" CADET_COLLECTION_DISK="$CADET_HOME/spaces.raw"
export CADET_VZ=1 CADET_DESKTOP_PHYSICS_MS=150 KEEL_TOOLS="$tmp/Compiler Cache" TMPDIR="$tmp/"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cp build/vz/sponsors.raw "$CADET_LEDGER_DISK"
cp "${CADET_TEST_COLLECTION:-build/vz/collection.raw}" "$CADET_COLLECTION_DISK"
mkfifo "$tmp/control"
boot() {
    export CADET_CPUS=$1
    : >"$tmp/frames"
    rm -f "$CADET_LIVE"
    ../MacOS/controller <"$tmp/control" >"$tmp/frames" &
    runner=$!
    exec 3>"$tmp/control"
    for i in $(jot 300); do
        kill -0 "$runner" 2>/dev/null || exit 1
        if [ -s "$tmp/frames" ]; then return; fi
        sleep 0.1
    done
    exit 1
}
cat >"$tmp/network.fnl" <<'END'
(local c cadet)
(local d (c.display))
(local n (c.network))
(print "peer" n.peer.host n.peer.cpus n.peer.boot n.boot)
(assert (and (= d.boot n.boot) (= n.peer.host (os.getenv "CADET_STATION")) n.peer.resident
             (not n.peer.failed) (= 0 n.sent) (= 0 n.frames)))
(local blocked (c.udp 7001 "no credit"))
(assert (and (= :unfunded blocked.status) (= :nic blocked.actor) (= 0 (. (c.network) :sent))))
(assert (= :ok (. (c.deposit :uplink 400 :first-link) :status)))
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel a :uplink 100) :status))))
(fn roundtrip [port msg expected]
  (var reply (c.udp port msg))
  (for [i 1 25]
    (when (= :table (type reply))
      (print reply.status reply.actor)
      (os.execute "sleep 0.04")
      (set reply (c.udp))))
  (local m (c.network))
  (print "frames" m.sent m.nic_irqs m.received m.frames)
  (assert (= reply expected)))
(roundtrip 7001 "Hello from Cadet!" "HELLO FROM CADET!")
(roundtrip 7000 "" "")
(assert (= :restarted (c.kill (c.vsock))))
(local payload (string.rep "a\000b\255" 368))
(roundtrip 7000 payload payload)
(local final (c.network))
(assert (and (= 3 final.frames final.received final.sent) (> final.nic_irqs 0)
             (= final.boot d.boot) (= final.peer.boot n.peer.boot) (not final.pending)))
(each [_ a (pairs final.actors)]
  (assert (and (= :uplink a.sponsor) (> a.spent_ticks 0))))
(print "PASS Apple guest to Station")
END
boot "${CADET_TEST_CPUS:-4}"
../MacOS/live-repl "$CADET_HOME" "$tmp/network.fnl"
finish
