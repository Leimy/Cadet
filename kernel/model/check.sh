#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/kernel/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp kernel/model/*.tla kernel/model/*.cfg "$out/"
cd "$out"
check() {
    name=$1
    if [ "$name" != "$model" ]; then
        sed "s/$name = FALSE/$name = TRUE/" "$model.cfg" >"$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" "$model.tla" >"$name.log" 2>&1 || status=$?
    if [ "$name" = "$model" ]; then
        [ "$status" = 0 ] || { tail -30 "$name.log"; exit 1; }
        grep 'distinct states found' "$name.log" | tail -1
    else
        [ "$status" != 0 ] && grep -Fq "Invariant $2 is violated" "$name.log" ||
            { tail -30 "$name.log"; exit 1; }
        echo "$name violated $2 as expected"
        grep '^State ' "$name.log"
    fi
}
model=Handoff
check Handoff
check IgnoreBoot Current
check SkipReset Quiescent
check SkipPark Quiescent
check PromoteEarly LastGood
check RetryAgain Once
check OverwriteGood Preserved
model=Seal
check Seal
check OnlyHere Immutable
check SkipDrain Immutable
check WritableReader Immutable
check EditParent Immutable
check Reopen Immutable
model=Tree
check Tree
check IgnorePin Preserved
check PublishEarly Retired
check AcceptLate Current
model=Merge
check Merge
check InPlace Originals
check PreferRight Atomic
check WrongBit Agreement
check ForgetAlternate Agreement
model=Compact
check Compact
check EarlyBuy Priced
check FlipSource Stable
check RewriteLive Spare
check ForgetLease Pinned
check PublishHalf Stable
model=Buffer
check Buffer
check LocalFlush Exclusive
check LeaveWrites Exclusive
check EarlyGrant Exclusive
check IgnoreVersion Current
model=Translation
check Translation
check LocalOnly Fresh
check LateDetach Detached
check SkipClose Fresh
model=Claim
check Claim
check IgnoreActor Exclusive
check IgnoreCPU NoDisplacement
model=Service
check Service
check EarlyRetry Eligible
check ChargeOther Independent
check ReplayByte Prefix
check DropSignal NoLostWake
model=Queue
check Queue
check IgnoreHeld Exclusive
check DropRecheck Drained
check BillMiss Accounted
check RequireHome Progress
model=Device
check Device
check IgnoreGrant Offline
check LeaveSetup Sealed
check Reassign Pinned
check SlotOnly Authorized
check DropIRQ Latched
check MintCredit Conserved
model=Station
check Station
check AliasSlot Separate
check CrossReply Tagged
check BorrowCredit OwnCredit
check CoupleWait Independent
