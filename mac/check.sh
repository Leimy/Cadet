#!/bin/sh
# Run after mac/build.sh. Exercise only disposable Spaces and signed binaries.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d "${TMPDIR:-/tmp}/Cadet Studio.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
(cd build/mac && shasum -a 256 -c Cadet-arm64.zip.sha256 Cadet-Station-arm64.zip.sha256)
ditto -x -k build/mac/Cadet-arm64.zip "$tmp"
app="$tmp/Cadet.app"
codesign --verify --deep --strict "$app"
if find "$app" \( -name '*.py' -o -name 'qemu*' -o -name '*-gcc' \) | grep .; then exit 1; fi
"$root/kernel/initial/check-rejection.sh" build/vz
for binary in "$app"/Contents/MacOS/*; do
    strings "$binary" >"$tmp/strings"
    if grep -E 'qemu-system-|python3' "$tmp/strings"; then exit 1; fi
done
crypto=build/vz/monocypher-4.0.3/src
cc -std=c17 -O2 -Wall -Werror -I"$crypto" net/check-paired.c "$crypto/monocypher.c" -o "$tmp/records"
"$tmp/records"
# Keep the portable EL0 code free of Apple SDK and AArch64 dependencies.
for src in net/identity.c net/paired.c "$crypto/monocypher.c"; do
    clang -target x86_64-unknown-linux-gnu -ffreestanding -std=c17 -O2 -Wall -Werror \
        -I"$crypto" -c "$src" -o "$tmp/$(basename "$src").amd64.o"
done
echo "PASS freestanding Linux AMD64 object build for identity, paired transport and Monocypher"
cd "$app/Contents/Resources"
test -s build/vz/reconcile.elf
test -x build/vz/identity-machine
if find "$app" \( -name identity -o -name identity.raw -o -name '*.pub' -o -name pair \) | grep .; then exit 1; fi
test ! -e linda/station-service.fnl
if grep -E 'launchctl|LaunchAgents|nohup' linda/*.fnl; then exit 1; fi
cmp build/mac/Cadet-Station-arm64.zip "$root/build/mac/Cadet-Station-arm64.zip"
ditto -x -k "$root/build/mac/Cadet-Station-arm64.zip" "$tmp"
station="$tmp/Cadet Station.app"
codesign --verify --deep --strict "$station"
for bundle in "$app" "$station"; do
    for field in CFBundleVersion CFBundleShortVersionString; do
        expected=$(plutil -extract "$field" raw "$root/mac/Info.plist")
        test "$(plutil -extract "$field" raw "$bundle/Contents/Info.plist")" = "$expected"
    done
done
echo "PASS published Station matches desktop installer and both bundle versions match the build"
if find "$station" \( -name '*.fnl' -o -name host-fnl -o -name pair -o -name identity -o -name '*.pub' -o -name '*.raw' \) | grep .; then exit 1; fi
for executable in "$station"/Contents/MacOS/*; do
    if strings "$executable" | grep -E 'host-fnl|/usr/bin/ssh|launchctl'; then exit 1; fi
done
cmp "$root/build/vz/paired-udp.elf" "$station/Contents/Resources/client-udp.elf"
cmp "$root/build/vz/udp.elf" build/vz/udp.elf
"$station/Contents/MacOS/Cadet Station" --check
head -c 131072 "$station/Contents/Resources/paired.img" > "$tmp/paired.kernel"
# Only the user-mode boot profiles differ after the privileged prefix.
for role in desktop station farm; do
    head -c 131072 "build/vz/$role.img" > "$tmp/$role.kernel"
    cmp "$tmp/desktop.kernel" "$tmp/$role.kernel"
    cmp "$tmp/desktop.kernel" "$tmp/paired.kernel"
done
mkdir "$tmp/session"
run() {
    env -i HOME="$tmp" TMPDIR="$tmp/" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
        CADET_STUDIO="$tmp/session" KEEL_TOOLS="$tmp/tools" \
        ../MacOS/cadet-repl "$tmp/Spaces" "$tmp/$1.fnl"
}
cat >"$tmp/first.fnl" <<'END'
(local c cadet)
(assert (= nil c.connect))
(assert (= "painter" (. (c.bindings :artist) :program)))
(assert (= 92160 (. (c.draw :artist :dusk) :pixels)))
(c.fork :painter :coral)
(c.text :coral :source (string.gsub (c.text :coral :source) "FF805C" "FC4779"))
END
run first
test ! -e "$tmp/tools"
mv "$tmp/session/sky.bgra" "$tmp/original"
test "$(stat -f %z "$tmp/original")" = 368640
# Exercise the verified first-install path using the local download cache.
mkdir "$tmp/tools"
cache=${KEEL_TOOLS:-"$root/.tools"}
cp "$cache"/gnat-aarch64-elf-*.tar.gz "$cache/system.ads" "$tmp/tools/"
cat >"$tmp/edit.fnl" <<'END'
(local c cadet)
(local elf (c.build :coral))
(assert (. (c.reads :coral :elf-aarch64) :source))
(c.bind :artist :program :coral)
(c.draw :artist :dusk)
(local good (c.text :coral :source))
(c.text :coral :source "bad Ada")
(assert (not (pcall c.build :coral)))
(assert (= elf (c.get :coral :elf-aarch64)))
(c.text :coral :source good)
END
run edit
mv "$tmp/session/sky.bgra" "$tmp/edited"
if cmp -s "$tmp/edited" "$tmp/original"; then echo 'No color change' >&2; exit 1; fi
mv "$tmp/tools" "$tmp/unmounted"
cat >"$tmp/resume.fnl" <<'END'
(local c cadet)
(assert (= "coral" (. (c.bindings :artist) :program)))
(c.draw :artist :dusk)
(c.remove :ns_artist :surface)
END
run resume
cmp "$tmp/session/sky.bgra" "$tmp/edited"
test ! -e "$tmp/tools"
cat >"$tmp/revoked.fnl" <<'END'
(local c cadet)
(assert (not (pcall c.draw :artist :night)))
END
run revoked
cmp "$tmp/session/sky.bgra" "$tmp/edited"
if ../MacOS/paint dusk "$tmp/session/bad.bgra" "$tmp/session" < /dev/null 2>/dev/null; then exit 1; fi
test ! -e "$tmp/session/bad.bgra"
echo "PASS edit, guest draw, failed build, reopen without compiler, revocation and ELF rejection"
../MacOS/Cadet --studio --smoke >"$tmp/gui.log"
grep 'PASS AppKit' "$tmp/gui.log"
../MacOS/Cadet --smoke >"$tmp/desktop.log"
grep 'PASS AppKit guest Fennel' "$tmp/desktop.log"
grep 'PASS AppKit guest function survived' "$tmp/desktop.log"
"$root/mac/reopen.sh" "$app" --guest
grep 'PASS AppKit REPL global' "$tmp/desktop.log"
grep 'PASS persistent Keel' "$tmp/desktop.log"
grep 'PASS guest retirement' "$tmp/desktop.log"
../MacOS/Cadet --tour --smoke >"$tmp/tour.log"
grep 'PASS Spaces menu' "$tmp/tour.log"
grep 'PASS AppKit guided tour' "$tmp/tour.log"
grep -E '^\{:charged [1-9][0-9]*' "$tmp/tour.log"
grep -F ':_calc-total' "$tmp/tour.log"
grep -F ':note "deleted" :total "stale"' "$tmp/tour.log"
grep -F ':published {:rate 8 :total 56 :units 7}' "$tmp/tour.log"
grep -F ':retry "stale" :same-boot true :total 56' "$tmp/tour.log"
grep ':median_us .*:p95_us' "$tmp/tour.log"
grep 'PASS guest retirement' "$tmp/tour.log"
../MacOS/Cadet --documents --smoke >"$tmp/documents.log"
grep 'PASS AppKit document' "$tmp/documents.log"
grep 'PASS guest retirement' "$tmp/documents.log"
"$root/mac/reopen.sh" "$app" --documents
"$root/mac/compare.sh"
"$root/mac/reopen.sh" "$app"
"$root/mac/dma-check.sh"
# Exercise the menu handler from the extracted app without checkout tools.
env -u CADET_TEST_PEER CADET_IMAGE_DIR="$tmp" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    ../MacOS/Cadet --farm-test >"$tmp/farm.log" || { cat "$tmp/farm.log"; exit 1; }
grep 'Station, workers and export observer use Apple Virtualization' "$tmp/farm.log"
grep 'PASS worker timeline' "$tmp/farm.log"
grep 'PASS drag to 8x viewport' "$tmp/farm.log"
awk '/^local published 240 rectangles in / && $6 > 0 && $6 < 240 { ok=1 } END { exit !ok }' "$tmp/farm.log"
grep 'PASS native desktop matches independent observer' "$tmp/farm.log"
grep 'PASS Cadet desktop farm launcher' "$tmp/farm.log" || { cat "$tmp/farm.log"; exit 1; }
env -u CADET_TEST_PEER CADET_IMAGE_DIR="$tmp" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    ../MacOS/Cadet --farm-test --orbit >"$tmp/orbit.log" || { cat "$tmp/orbit.log"; exit 1; }
grep 'PASS Cadet desktop farm launcher' "$tmp/orbit.log"
grep 'PASS native desktop matches independent observer' "$tmp/orbit.log"
orbit=$(sed -n 's/^Image directory //p' "$tmp/orbit.log")
env -u CADET_TEST_PEER CADET_IMAGE_DIR="$tmp" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    ../MacOS/Cadet --farm-test --orbit --fourth >"$tmp/fourth.log" || { cat "$tmp/fourth.log"; exit 1; }
grep 'PASS Cadet desktop farm launcher' "$tmp/fourth.log" || { cat "$tmp/fourth.log"; exit 1; }
grep 'PASS native desktop matches independent observer' "$tmp/fourth.log"
fourth=$(sed -n 's/^Image directory //p' "$tmp/fourth.log")
env -u CADET_TEST_PEER CADET_IMAGE_DIR="$tmp" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    ../MacOS/Cadet --farm-test --orbit --orrery >"$tmp/orrery.log" || { cat "$tmp/orrery.log"; exit 1; }
grep 'PASS Cadet desktop farm launcher' "$tmp/orrery.log" || { cat "$tmp/orrery.log"; exit 1; }
grep 'PASS native desktop matches independent observer' "$tmp/orrery.log"
orrery=$(sed -n 's/^Image directory //p' "$tmp/orrery.log")
../MacOS/host-fnl linda/projection.fnl --list "$orrery" >"$tmp/children"
child=$(awk '$1=="local" {print $2}' "$tmp/children")
test -n "$child"
../MacOS/host-fnl linda/projection.fnl "$orrery/projections/$child" --merge "$orrery" >"$tmp/replay"
grep 'SPARK guest, .*parent revision 755 -> 755, 0 tiles rendered' "$tmp/replay"
grep '0 stored, 240 duplicates, 0 superseded' "$tmp/replay"
cd "$root"
./fnl linda/check-orbit.fnl --orrery "$orrery"
./fnl linda/check-orbit.fnl "$orbit" --objects "$fourth"
