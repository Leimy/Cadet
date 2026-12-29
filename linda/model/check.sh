#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/linda/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp linda/model/Identity.* linda/model/Station.* linda/model/Admission.* linda/model/Delivery.* linda/model/Projection.* linda/model/Pipeline.* linda/model/Batches.* linda/model/Tickets.* linda/model/Shipments.* "$out/"
cd "$out"
model=Station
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
run_model Station
model=Identity
run_model Identity
run_model Replace 'Invariant Stable is violated'
model=Tickets
run_model Tickets
run_model OldRevision 'Invariant Current is violated'
run_model OldTransfer 'Invariant Current is violated'
run_model WrongWorker 'Invariant Current is violated'
run_model Reopen 'Invariant Terminal is violated'
run_model DuplicateWrite 'Invariant Once is violated'
run_model LooseReceipt 'Invariant Exact is violated'

model=Batches
run_model Batches
run_model SplitWrite 'Invariant Atomic is violated'
run_model TrustPacket 'Invariant Fenced is violated'
run_model RepeatWrite 'Invariant Once is violated'

model=Projection
run_model Projection
run_model EarlySend 'Invariant Sealed is violated'
run_model EarlyPublish 'Invariant Whole is violated'
run_model LoseChild 'Invariant Durable is violated'
run_model RestartRender 'Invariant NoRecompute is violated'

model=Admission
run_model Admission
for fault in KeepSession SkipMode SkipParent SkipChild; do
    run_model "$fault" 'Invariant Exact is violated'
done
run_model RepeatJob 'Invariant Once is violated'

model=Delivery
run_model Delivery
run_model EarlyClose 'Invariant Confirmed is violated'
run_model ForgetPending 'Invariant Outstanding is violated'
run_model OldOwner 'Invariant Owner is violated'
run_model ChargeRetry 'Invariant Once is violated'

model=Pipeline
run_model Pipeline
run_model PrematureReuse 'Invariant Intact is violated'
run_model WrongSlot 'Invariant Intact is violated'
run_model ForgetTail 'Invariant Drained is violated'

model=Shipments
run_model Shipments
run_model SplitCommit 'Invariant ShipOnce is violated'
run_model ForgetDispatch 'Invariant ShipOnce is violated'
run_model TrustSender 'Invariant AsPacked is violated'
run_model ReplayShipment 'Invariant ShipOnce is violated'
run_model NewTracking 'Invariant SameTracking is violated'
