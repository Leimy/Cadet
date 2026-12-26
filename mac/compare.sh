#!/bin/sh
# Reproduce the tour's race, with fields stored as plain files.
# No concurrent writers during publication in either example.
set -eu
dir=$(mktemp -d "${TMPDIR:-/tmp}/cadet-files.XXXXXX")
trap 'rm -rf "$dir"' EXIT
cd "$dir"
mkdir prices
echo 7 >prices/units
echo 6 >prices/rate
echo draft >prices/note
cp -R prices trial
echo $(( $(cat trial/units) * $(cat trial/rate) )) >trial/total
echo computed >trial/note
rm prices/note
echo 8 >prices/rate

# Stage selected outputs, then replace each destination by name.
for key in total note; do
    cp "trial/$key" "prices/.$key.tmp"
    mv "prices/.$key.tmp" "prices/$key"
done
expected=$(( $(cat prices/units) * $(cat prices/rate) ))
test "$expected" = 56
test "$(cat prices/total)" = 42
test "$(cat prices/note)" = computed
echo "Plain replacement accepted 42 (current product $expected) and restored the note."

# A file-based program can add its own input and deletion checks.
if ! cmp -s prices/rate trial/rate || ! cmp -s prices/units trial/units; then
    echo "An explicit input comparison detected the stale quote."
else
    exit 1
fi
