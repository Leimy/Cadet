#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/native/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp native/model/Fence.* native/model/Steal.* native/model/PerCPU.* native/model/Deadline.* native/model/Scheduler.* native/model/Migration.* "$out/"
cd "$out"
model=Migration
run_model() {
    name=$1
    if [ "$name" != "$model" ]; then
        sed "s/$name = FALSE/$name = TRUE/" "$model.cfg" > "$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" "$model.tla" >"$name.log" 2>&1 || status=$?
    if [ "$name" = "$model" ]; then
        [ "$status" = 0 ] || { tail -25 "$name.log"; exit 1; }
        grep 'distinct states found' "$name.log" | tail -1
    else
        if [ "$status" = 0 ] || ! grep -Fq "$2" "$name.log"; then
            tail -25 "$name.log"
            exit 1
        fi
        echo "$name produced $2"
        grep '^State ' "$name.log"
    fi
}
run_model Migration
run_model DoubleRun 'Invariant Exclusive is violated'
run_model StaleResume 'Invariant Fresh is violated'
run_model WrongSponsor 'Invariant Conserved is violated'
run_model ResetGrant 'Invariant Conserved is violated'
run_model BillQueue 'Invariant Conserved is violated'

model=Scheduler
run_model Scheduler
run_model SwapBusy 'Invariant Boundary is violated'
run_model BillClerk 'Invariant Separate is violated'
run_model KeepEmpty 'Invariant Funded is violated'
run_model CancelTurn 'Invariant Preserved is violated'

model=Deadline
run_model Deadline
run_model Overcharge 'Invariant Capped is violated'
run_model LateAnswer 'Invariant FreshChoice is violated'
run_model SkipStandby 'Invariant Order is violated'
run_model ChargeWait 'Invariant Separate is violated'

model=PerCPU
run_model PerCPU
run_model SharedGate 'Invariant Independent is violated'
run_model Spill 'Invariant Local is violated'
run_model PeerDebit 'Invariant Charged is violated'

model=Steal
run_model Steal
run_model Refresh 'Invariant Original is violated'
run_model Reassign 'Invariant Placement is violated'
run_model BillMiss 'Invariant Once is violated'
run_model EarlyRelease 'Invariant Pinned is violated'
run_model Restart 'Invariant Saved is violated'

model=Fence
run_model Fence
run_model StaleReply 'Invariant NoZombie is violated'
run_model DirtyCopy 'Invariant Snapshot is violated'
run_model BillLost 'Invariant Once is violated'
run_model FreshGrant 'Invariant Conserved is violated'
run_model Recycle 'Invariant Isolated is violated'
