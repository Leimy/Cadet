#!/bin/sh
# Run from a Keel checkout with cached TLC/JRE and Lean, or set JAVA,
# TLA_JAR and LEAN to their respective absolute paths.
set -eu
cd "$(dirname "$0")"
out=$PWD/build/verification
mkdir -p "$out"
lean=${LEAN:-$PWD/build/caps/tools/lean/bin/lean}
for src in */model/*.lean; do
  name=$(basename "$src" .lean)
  "$lean" "$src" >"$out/$name.log" 2>&1 || { cat "$out/$name.log"; exit 1; }
  cat "$out/$name.log"
  if grep -Eq 'sorry|error:' "$out/$name.log"; then exit 1; fi
done
for suite in */model/check.sh; do
  name=${suite%%/*}
  log="$out/$name.log"
  "$suite" >"$log" 2>&1 || { tail -40 "$log"; exit 1; }
  # Match the completed positive runs to the number of source models.
  set -- "$name"/model/*.tla
  count=$(grep -c '^[0-9].*distinct states found, 0 states left on queue' "$log")
  [ "$count" = "$#" ] || { echo "missing positive run in $name"; exit 1; }
  printf '%-12s %s models, %s expected counterexamples\n' "$name" "$count" "$(grep -c '^State 1:' "$log")"
done
