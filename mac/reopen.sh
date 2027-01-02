#!/bin/sh
# A full AppKit desktop session without a window, using the packaged
# controller, REPL and VM. Only the private test disks survive the reboot.
set -eu
cd "$(dirname "$0")/.."
lua=$PWD/build/lua/lua-5.4.8/src/lua
app=${1:-"$PWD/build/mac/Cadet.app"}
root=$PWD
tmp=$(mktemp -d /private/tmp/cadet-live.XXXXXX)
finish() {
    # Darwin may leave a FIFO reader polling indefinitely after the last close.
    printf x >&3 || :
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
cache=${KEEL_TOOLS:-"$PWD/.tools"}
if [ "${2:-}" != --guest ] && [ "${2:-}" != --documents ] && [ "${2:-}" != --warm ]; then
    cp "$cache"/gnat-aarch64-elf-*.tar.gz "$cache/system.ads" "$tmp/Compiler Cache/"
fi
# Optional A/B/A rehearsal. Keep the host, common EL0 images and private disks
# fixed. Use only a known local Preview 6 prefix in the disposable fixture.
candidate=$(cd "$app/Contents/Resources" && pwd)
if [ "${2:-}" = --upgrade ]; then
    unzip -p "${3:?supply the local Preview 6 archive}" Cadet.app/Contents/Resources/build/vz/desktop.img >"$tmp/old.img"
    dd if="$tmp/old.img" of="$tmp/old.bin" bs=131072 count=1 2>/dev/null
    echo "2a576a777553be0c46fba439639d0f348b6e975c7da5b46bf526597aee4c250b  $tmp/old.bin" | shasum -a 256 -c -
    ditto "$app/Contents" "$tmp/fixture"
    baseline="$tmp/fixture/Resources"
    # Match the old header's RAM extent. Preview 6 has no mapping for
    # the trailing 4 MiB guest prompt, so omit it only on baseline boots.
    head -c "$(stat -f %z "$tmp/old.img")" "$candidate/build/vz/desktop.img" >"$baseline/build/vz/desktop.img"
    dd if="$tmp/old.bin" of="$baseline/build/vz/desktop.img" bs=131072 count=1 conv=notrunc 2>/dev/null
    if head -c 131072 "$candidate/build/vz/desktop.img" | cmp -s "$tmp/old.bin" -; then
        echo 'Expected a different candidate kernel' >&2
        exit 1
    fi
    cd "$baseline"
else
    cd "$candidate"
fi
export CADET_LIVE="$tmp/link" CADET_IMAGES="$tmp/compile" CADET_HOME="$tmp/Spaces" CADET_BOOT_MS=150
export CADET_LEDGER_DISK="$CADET_HOME/sponsors.raw" CADET_COLLECTION_DISK="$CADET_HOME/spaces.raw"
export CADET_VZ=1 CADET_DESKTOP_PHYSICS_MS=150 KEEL_TOOLS="$tmp/Compiler Cache" TMPDIR="$tmp/"
host_path=$PATH
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cp build/vz/sponsors.raw "$CADET_LEDGER_DISK"
cp build/vz/collection.raw "$CADET_COLLECTION_DISK"
mkfifo "$tmp/control"
boot() {
    export CADET_CPUS=$1
    : >"$tmp/frames"
    rm -f "$CADET_LIVE"
    ../MacOS/controller <"$tmp/control" >"$tmp/frames" &
    runner=$!
    exec 3>"$tmp/control"
    for i in $(jot 150); do
        if [ -s "$tmp/frames" ]; then return; fi
        sleep 0.1
    done
    exit 1
}
if [ "${2:-}" = --guest ]; then
    boot 4
    "$root/fnl" mac/check-prompt.fnl save
    finish
    boot "${3:-4}"
    "$root/fnl" mac/check-prompt.fnl restore
    finish
    exit 0
fi
if [ "${2:-}" = --warm ]; then
    export CADET_WARM_DIR="$root/build/vz/live-kernel"
    export CADET_WARM_IMAGE="$CADET_WARM_DIR/desktop.img"
    boot "${3:-4}"
    # The first desktop frames must arrive before the candidate is linked.
    for image in 5 3 4; do
        (cd "$root" && PATH=$host_path KEEL_TOOLS=$cache ./mac/warm-build.sh --desktop "$image")
    done
    ../MacOS/live-repl "$CADET_HOME" <"$root/mac/warm-session.fnl" >"$tmp/session.log" 2>&1
    cat "$tmp/session.log"
    grep -q "PASS live kernel session" "$tmp/session.log"
    if grep -Ei 'runtime error|compile error|traceback' "$tmp/session.log"; then exit 1; fi
    finish
    exit
fi
if [ "${2:-}" = --documents ]; then
    boot 4
    ../MacOS/live-repl "$CADET_HOME" "$root/mac/document-test.fnl"
    finish
    boot 4
    cat >"$tmp/reopen.fnl" <<'END'
(local c cadet)
(assert (= 63 (c.get :sample-prices :total)))
(assert (= :edited (c.get :sample-quote :memo)))
(assert (= 42 (c.get :sample-quote :total)))
(assert (not (c.get :sample-prices :rate)))
(assert (not (c.get :sample-prices :note)))
(assert (= 16 (c.get :stock :remaining)))
(assert (= 0 (. (c.formula :counts-revised :remaining) :left)))
(assert (not (pcall c.recompute :counts-revised :remaining)))
(c.fund :counts-revised :remaining :audit 5000)
(assert (= 16 (. (c.recompute :counts-revised :remaining) :last)))
(print "PASS saved Fennel ran after reboot with a new grant")
(print "PASS independent drafts and selected edits survived reboot")
(assert (= :scene (. (c.info :relit) :parent)))
(assert (string.match (. (c.document :orbit :relit) :scene) "^2_8_6_8_3_3_"))
(assert (= :moon (c.get :extra :object-moon)))
(assert (= :ice (c.get :silver :material)))
(assert (= :brass (c.get (c.get :scene :object-1) :material)))
(assert (string.match (. (c.document :orbit :extra) :scene) "^2_8_2_8_3_4_"))
(assert (string.match (. (c.document :orbit :empty) :scene) "^2_8_2_8_3_0_"))
(print "PASS persistent Orbit fork and light after desktop reboot")
(print "PASS persistent fourth sphere, material edit and empty scene")
(assert (= :ice (c.get (c.get :orrery :object-001) :material)))
(assert (= :brass (c.get (c.get :rings :object-001) :material)))
(assert (= 399 (c.get (c.get :orrery :object-217) :radius)))
(assert (string.match (. (c.document :orbit :orrery) :scene) "^2_8_10_8_217_217_"))
(print "PASS guest recovered 217 named objects and forked core")
END
    ../MacOS/live-repl "$CADET_HOME" "$tmp/reopen.fnl"
    finish
    exit
fi
cat >"$tmp/first.fnl" <<'END'
(local c cadet)
(assert (and (= nil c.network) (= nil c.udp)))
(local before (c.display))
(assert (= before.cpus 4))
(global proof-of-life {:answer 42 :boot before.boot})
(local original (c.vsock))
(assert (= original.generation 2))
(print "PASS recovered input after a stale reply during boot")
(assert (= :restarted (c.kill original)))
(assert (= :stale (c.kill original)))
(local replacement (c.vsock))
(assert (> replacement.id original.id))
(assert (= replacement.generation (+ original.generation 1)))
(assert (= :restarted (c.kill :vsock)))
(assert (= :stale (c.kill replacement)))
(local current (c.vsock))
(assert (= current.generation (+ original.generation 2)))
(assert (= proof-of-life.answer 42))
(assert (= proof-of-life.boot current.boot))
(local connected (c.display))
(assert (= connected.pid before.pid))
(assert (= connected.boot before.boot))
(assert (= connected.actors.clock.generation before.actors.clock.generation))
(assert (= connected.actors.simulation.generation before.actors.simulation.generation))
(print "PASS same REPL, VM and drawings after live vsock kills" original.id replacement.id current.id)
(assert (and (= nil c.connect) (= nil c.udp) (= nil c.disk) (= nil c.sql)))
(assert (c.get :station :simulation))
(assert (= :desktop (. (c.resolve :user :ledger) :ledger)))
(c.fork :timepiece :zulu)
(c.build :zulu "display/utc.adb")
(c.text :zulu :source (string.gsub (c.text :zulu :source) "91DDFF" "FFB650"))
(local id (c.build :zulu))
(c.fork-actor :clock :utc)
(c.surface :world)
(c.bind :utc :program :zulu)
(c.bind :utc :surface :world)
(c.bind :utc :input :unix-time)
(local run (c.start :utc))
(assert (= run.status :started))
(assert (= run.image id))
(assert (= run.pid before.pid))
(assert (= :funded (. (c.refuel :utc :time 50 :utc-test) :status)))
(c.put :desktop-boot :extra :utc)
(local old (c.display :simulation))
(assert (= :retired (c.kill :simulation)))
(assert (= :restarted (. (c.restart :simulation) :status)))
(assert (= :stale (c.kill old)))
(assert (= :funded (. (c.refuel :simulation :physics 20 :again) :status)))
(local after (c.display))
(assert (= before.boot after.boot))
(c.put :main :boot before.boot)
(c.put :main :image id)
;; A maximum-size object spans multiple RX buffers and bounded TX batches.
(local bytes (string.rep "0123456789abcdef" 4096))
(c.text :main :stream bytes)
(assert (= bytes (c.text :main :stream)))
(print "PASS 65536-byte vsock round trip")
(print "PASS single boot, actor restart, stale kill, UTC compile, launch and funding" before.boot id)
END
cat >"$tmp/second.fnl" <<'END'
(local c cadet)
(var d (c.display))
(for [i 1 30]
  (when (= 0 d.actors.utc.frame)
    (os.execute "sleep 0.1")
    (set d (c.display))))
(assert (> d.actors.utc.frame 0))
(assert (= d.cpus 6))
(assert (= :stale (c.kill {:service :vsock :boot (c.get :main :boot) :id (. (c.vsock) :id)})))
(assert (= 1 (. (c.vsock) :generation)))
(assert (= (string.rep "0123456789abcdef" 4096) (c.text :main :stream)))
(assert (not= d.boot (c.get :main :boot)))
(assert (= (c.get :main :image) (c.get :zulu :elf-aarch64)))
(assert (= :world d.actors.utc.surface))
(assert (= :active d.actors.utc.status))
(assert (= :utc (. (c.show :station) :utc :service)))
(print "PASS reboot with saved UTC program on six CPUs" d.boot d.actors.utc.frame)
END
export CADET_TEST_STALE_REPLY=1
boot 4
unset CADET_TEST_STALE_REPLY
../MacOS/live-repl "$CADET_HOME" "$tmp/first.fnl"
finish
mv "$tmp/Compiler Cache" "$tmp/unmounted"
cd "$candidate"
if [ "${2:-}" = --upgrade ]; then
    echo '(c.put :main :candidate-boot (. (c.display) :boot))' >>"$tmp/second.fnl"
fi
boot 6
../MacOS/live-repl "$CADET_HOME" "$tmp/second.fnl"
finish
test ! -e "$tmp/Compiler Cache"
# Check the actual vectors from the second guest. Each Update has three
# 712-byte tiles after the 40-byte header (see frames.h).
"$lua" - "$tmp/frames" <<'END'
local f=assert(io.open(arg[1],"rb"))
assert(f:seek("end",-2176))
local data=assert(f:read(2176))
local amber=0
for slot=0,2 do
    local name,surface,state,seq,cpu,generation,pos=string.unpack("<c48c48c16I8I8I8",data,41+712*slot)
    if name:match("^utc%z") then
        assert(surface:match("^world%z") and seq>0 and cpu<6)
        for j=0,71 do
            local v=string.unpack("<I8",data,pos+8*j)
            if (v>>36)&0xffffff==0xffb650 then amber=amber+1 end
        end
    end
end
assert(amber>=8,"missing edited UTC lettering")
print("PASS saved UTC lettering in the rebooted guest's drawing")
END
if [ "${2:-}" = --upgrade ]; then
    cd "$baseline"
    cat >"$tmp/rollback.fnl" <<'END'
(local c cadet)
(local candidate (c.get :main :candidate-boot))
(assert (and candidate (not= candidate (c.get :main :boot))))
(assert (not= candidate (. (c.display) :boot)))
(assert (= :stale (c.kill {:service :vsock :boot candidate :id (. (c.vsock) :id)})))
(print "PASS candidate write survived rollback and its execution handle is stale")
END
    boot 6
    ../MacOS/live-repl "$CADET_HOME" "$tmp/rollback.fnl"
    ../MacOS/live-repl "$CADET_HOME" "$tmp/second.fnl"
    finish
    test ! -e "$tmp/Compiler Cache"
    echo "PASS Preview 6 -> candidate -> Preview 6 on private disks"
fi
