#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/net/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp net/model/Prompt.* net/model/WebMerge.* net/model/WebEnv.* net/model/WebDisk.* net/model/Web.* net/model/Book.* net/model/Shared.* net/model/Dma.* net/model/Channel.* net/model/Sleep.* net/model/Wake.* net/model/Idle.* net/model/Session.* net/model/Refuel.* net/model/Pair.* net/model/Carrier.* net/model/Routes.* net/model/Allowance.* "$out/"
cd "$out"
model=Dma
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
run_model Dma
run_model Bypass 'Invariant Confined is violated'
run_model EarlyReuse 'Invariant NoReuse is violated'
run_model KeepBar 'Invariant Withdrawn is violated'
run_model StaleIRQ 'Invariant NoStaleIRQ is violated'
run_model SkipCheck 'Invariant Provisioned is violated'

model=Web
run_model Web
run_model AppendAgain 'Invariant Ordered is violated'
run_model DispatchAgain 'Invariant Single is violated'
run_model SwapReply 'Invariant OwnReply is violated'
run_model Overrun 'Invariant Bounded is violated'
run_model UseLatest 'Invariant Pinned is violated'
run_model RewriteCache 'Invariant Pinned is violated'

model=Prompt
run_model Prompt
run_model OldReply 'Invariant Matched is violated'
run_model Refill 'Invariant Bounded is violated'

model=WebMerge
run_model WebMerge
run_model DirectOnly 'Invariant Fresh is violated'
run_model SkipDraft 'Invariant Fresh is violated'
run_model SkipParent 'Invariant Fresh is violated'

model=WebEnv
run_model WebEnv
run_model EarlyInstall 'Invariant Selected is violated'
run_model ForgetSelection 'Invariant Selected is violated'
run_model LeakEdit 'Invariant Isolated is violated'
run_model ReplayPublish 'Invariant Isolated is violated'

model=WebDisk
run_model WebDisk
run_model EarlyExpose 'Invariant Durable is violated'
run_model RestoreDraft 'Invariant Latest is violated'
run_model AckEarly 'Invariant Durable is violated'
run_model GateOnReply 'Invariant Latest is violated'

model=Channel
run_model Channel
run_model Oversubscribe 'Invariant Credits is violated'
run_model IgnoreStamp 'Invariant Fresh is violated'
run_model EarlyStamp 'Invariant Fresh is violated'
run_model SilentDrop 'Temporal property Drained was violated'

model=Sleep
run_model Sleep
run_model LoseEdge 'Temporal property Done was violated'
run_model SkipRearm 'Temporal property Done was violated'
run_model BillIdle 'Invariant Pay is violated'
run_model BillEarly 'Invariant Pay is violated'

model=Wake
run_model Wake
run_model SkipRoute 'Temporal property Progress was violated'
run_model IgnoreRescan 'Temporal property Progress was violated'
run_model SkipIPI 'Temporal property Progress was violated'
run_model RunOnIRQ 'Invariant Authorized is violated'

model=Idle
run_model Idle
run_model LoseVisit 'Temporal property Settled was violated'
run_model SkipSerialArm 'Temporal property Settled was violated'
run_model EdgeOnly 'Temporal property Settled was violated'
run_model EarlyReceipt 'Invariant Earned is violated'

model=Session
run_model Session
run_model Untagged 'Invariant Reconciled is violated'
run_model FreezeIdle 'Temporal property Progress was violated'
run_model ReuseRoot 'Invariant Separate is violated'
run_model DropOnEOF 'Invariant Reconciled is violated'

model=Refuel
run_model Refuel
run_model EarlyRun 'Invariant Backed is violated'
run_model RetryTwice 'Invariant Once is violated'
run_model SkipCall 'Temporal property Progress was violated'
run_model ReplaySignal 'Invariant Unique is violated'
run_model FreeHold 'Invariant Conserved is violated'

model=Pair
run_model Pair
run_model AssumeExhausted 'Invariant Local is violated'
run_model RepeatSend 'Invariant Single is violated'
run_model SkipRenew 'Invariant Paid is violated'
run_model LoseFrame 'Temporal property Progress was violated'
run_model AcceptLate 'Invariant Matched is violated'

model=Carrier
run_model Carrier
run_model AcceptOldPiece 'Invariant Whole is violated'
run_model CountCopy 'Invariant Whole is violated'
run_model KeepPrefix 'Invariant Whole is violated'

model=Routes
run_model Routes
run_model Recycle 'Invariant Matched is violated'
run_model KeepRoute 'Invariant Matched is violated'
run_model CrossRoute 'Invariant Matched is violated'

model=Allowance
run_model Allowance
run_model TickIdle 'Invariant Demand is violated'
run_model SpendReserve 'Invariant Independent is violated'
run_model SecondRefill 'Invariant SingleRenewal is violated'
run_model BankPeriods 'Invariant Capped is violated'
run_model NoAlarm 'Temporal property Drained was violated'

model=Book
run_model Book
run_model RunEarly 'Invariant Backed is violated'
run_model RecycleHold 'Invariant Conserved is violated'
run_model BillBook 'Invariant Independent is violated'
run_model Redirect 'Invariant Matched is violated'

model=Shared
run_model Shared
run_model IgnoreRevision 'Invariant Fresh is violated'
run_model ForgetMarker 'Invariant Fresh is violated'
