#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/nested/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp nested/model/Donation.* "$out/"
cd "$out"
sed 's/CheckTicket = TRUE/CheckTicket = FALSE/' Donation.cfg >stale.cfg
sed 's/RefundOnCancel = FALSE/RefundOnCancel = TRUE/' Donation.cfg >refund.cfg
for run in Donation stale refund; do
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$run.cfg" Donation.tla >"$run.log" 2>&1 || status=$?
  case "$run" in
    Donation)
      [ "$status" = 0 ] || { tail -32 "$run.log"; exit 1; }
      grep 'distinct states found' "$run.log"
      continue ;;
    stale) invariant=NoStale ;;
    refund) invariant=Conserved ;;
  esac
  [ "$status" != 0 ] && grep "Invariant $invariant is violated" "$run.log" || exit 1
  grep '^State ' "$run.log"
done
