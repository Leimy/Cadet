#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/inversion/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp inversion/model/*.tla inversion/model/*.cfg "$out/"
cd "$out"
for model in Inversion Withdrawal Epoch; do
  case "$model" in
    Inversion) faults="NoBoost Steal Sticky Rebind" ;;
    Epoch) faults="IgnoreTag Wrap KillTimer LoseLive" ;;
    Withdrawal) faults="Stale BlindDrop LateBind DoubleRefund" ;;
  esac
  echo "$model"
  for mode in "$model" $faults; do
    case "$mode" in
      "$model") invariant= ;;
      IgnoreTag|Wrap|KillTimer|LoseLive) invariant=CorrectDelivery ;;
      Stale) invariant=Recompute ;;
      BlindDrop) invariant=KeepBoost ;;
      LateBind) invariant=Exclusive ;;
      DoubleRefund) invariant=Once ;;
      NoBoost) invariant=Inheritance ;;
      Steal) invariant=Attribution ;;
      Sticky) invariant=DropBoost ;;
      Rebind) invariant=Binding ;;
    esac
    if [ "$mode" != "$model" ]; then
      sed "s/$mode = FALSE/$mode = TRUE/" "$model.cfg" >"$mode.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
      -config "$mode.cfg" "$model.tla" >"$mode.log" 2>&1 || status=$?
    if [ "$mode" = "$model" ]; then
      [ "$status" = 0 ] || { tail -32 "$mode.log"; exit 1; }
      grep 'distinct states found' "$mode.log" | tail -1
    else
      if [ "$status" = 0 ] || ! grep -q "Invariant $invariant is violated" "$mode.log"; then
        tail -32 "$mode.log"
        exit 1
      fi
      echo "Enabling $mode violated $invariant"
      grep '^State ' "$mode.log"
    fi
  done
done
