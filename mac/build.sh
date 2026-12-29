#!/bin/sh
# Only the Mac that assembles the bundle needs the cross toolchain.
set -eu
cd "$(dirname "$0")/.."
[ "$(uname -sm)" = "Darwin arm64" ] || { echo 'Build on Apple silicon.' >&2; exit 1; }
export MACOSX_DEPLOYMENT_TARGET=15.0
./policy/host.sh
./display/build.sh
./mac/board.sh
./mac/worker.sh
./storage/host.sh --vz
mkdir -p build/mac
stage=$(mktemp -d "${TMPDIR:-/tmp}/cadet-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Cadet.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res"
cp mac/Info.plist "$app/Contents/"
cp mac/Guide.txt "$res/"
cp build/vz/monocypher-4.0.3/LICENCE.md "$res/Monocypher.md"
./fnl linda/pixels.fnl --palette > "$res/ocean62.rgb"
./fnl linda/pixels.fnl --palette orbit > "$res/orbit62.rgb"
# The developer's cached Lua objects may target a newer macOS.
archive=build/lua/lua-5.4.8.tar.gz
echo "4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$stage"
src="$stage/lua-5.4.8/src"
make -s -C "$src" -j4 posix
cc -O2 -std=c17 -Wall -Wextra -Werror -DCADET_STUDIO -I"$src" spaces/shell.c spaces/journal.c \
    "$src/liblua.a" -o "$bin/cadet-repl"
cc -O2 -Wall -Werror -Wno-unused-function -I"$src" mac/controller.c "$src/liblua.a" -o "$bin/controller"
cc -O2 -std=c17 -Wall -Wextra -Werror -Wno-unused-function -DCADET_VZ -I"$src" spaces/shell.c spaces/journal.c spaces/guest-repl.c \
    "$src/liblua.a" -o "$bin/live-repl"
cc -O2 -Wall -Wextra -Werror -fobjc-arc -DCADET_APP -framework Foundation -lz -I"$src" \
    host/runner.m "$src/liblua.a" -o "$bin/host-fnl"
cp build/vz/store "$bin/store"
cc -O2 -Wall -Werror -fobjc-arc -framework Foundation -framework Virtualization mac/machine.m -o "$bin/machine"
cc -O2 -Wall -Werror -fobjc-arc -framework Cocoa -framework QuartzCore mac/main.m -o "$bin/Cadet"
cc -O2 -Wall -Werror -fobjc-arc -framework Foundation -framework Virtualization mac/vz.m -o "$bin/paint"
for f in mac/documents.lua mac/profile.lua mac/live.lua mac/image.lua mac/viewport.lua mac/geometry.lua mac/Desktop.txt mac/Tour.fnl mac/quote.fnl mac/orbit.fnl mac/orrery.fnl spaces/collection.lua display/funding.lua \
    host/probe.fnl host/report.fnl host/stream.fnl host/temporary.fnl mac/station.fnl \
    net/client.fnl net/bundle.fnl net/frame.fnl net/carrier.fnl net/relay.fnl net/options.fnl \
    net/owner.fnl net/resident.fnl net/shared.fnl linda/image.fnl linda/image.html linda/pixels.fnl \
    linda/delivery.fnl linda/reconnect.fnl linda/workers.fnl build/mac/Cadet-Station-arm64.zip \
    linda/projections.fnl linda/projection.fnl linda/activity.fnl linda/channel.fnl linda/farm-node.fnl linda/farm-link.fnl linda/farm-guest.fnl linda/tuples.fnl \
    build/vz/policy-entry.elf build/vz/reconcile.elf build/vz/sql/projection-entry.elf build/vz/client-nic.elf build/vz/client-ipv4.elf \
    build/vz/client-udp.elf build/vz/client-service.elf build/vz/nic.elf build/vz/ipv4.elf \
    build/vz/udp.elf build/vz/sql/station.elf build/vz/sql/book-entry.elf build/vz/station.img build/vz/farm.img \
    build/vz/desktop.img build/vz/collection.raw build/vz/sponsors.raw \
    display/live-build.sh native/link.sh build/native/actor.ld build/native/crt0.o build/native/libcadet.a \
    build/display/live/canvas.o build/display/live/space_station.o display/live/canvas.ads \
    display/live/space_station.ads display/live/clock_face.ads display/live/clock_face.adb display/utc.adb display/sketch.adb \
    build/display/vz.img build/display/scene.elf build/display/client.o \
    build/policy/fennel disk/api.lua sql/api.lua \
    spaces/desk.lua spaces/space.lua spaces/records.lua spaces/inputs.lua spaces/ledgers.lua \
    spaces/formulas.lua spaces/discovery.lua spaces/live_spaces.lua spaces/guest.lua spaces/compiler.lua \
    spaces/ledger_space.lua spaces/receipt_wire.lua spaces/shared.lua spaces/supervision.lua \
    mac/studio.lua mac/compile.sh display/scene.adb display/scene.ads display/registers.ads \
    display/painter.ld tools.sh env.sh; do
    mkdir -p "$res/$(dirname "$f")"
    cp "$f" "$res/$f"
done
chmod -x "$res/build/display/scene.elf" "$res/build/policy/fennel"
lua=build/lua/lua-5.4.8/src/lua.h
sed -n '/^\* Copyright (C)/,/^\*\*\*\*\*/p' "$lua" > "$res/Lua.txt"
{
    echo 'Fennel 1.5.3 — MIT'
    echo 'Copyright Calvin Rose and contributors'
    sed -n '/Permission is hereby granted/,$p' "$res/Lua.txt"
} > "$res/Fennel.txt"
for exe in "$bin/"*; do
    lipo -verify_arch arm64 "$exe"
    if otool -L "$exe" | tail -n +2 | grep -Ev '^[[:space:]]+/(System/Library|usr/lib)/'; then
        echo "Unexpected host dependency in $exe" >&2
        exit 1
    fi
done
for f in host-fnl cadet-repl live-repl controller store; do codesign --force --sign - "$bin/$f"; done
codesign --force --sign - --entitlements mac/virtualization.plist "$bin/machine"
codesign --force --sign - --entitlements mac/virtualization.plist "$bin/paint"
cp build/vz/identity-machine "$bin/identity-machine"
ln -s ../../../MacOS/identity-machine "$res/build/vz/identity-machine"
ln -s ../../../MacOS/machine "$res/build/vz/machine"
ln -s ../../../MacOS/host-fnl "$res/build/policy/host-fnl"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
cp "$bin/machine" build/vz/machine
ditto -c -k --keepParent "$app" "$stage/Cadet-arm64.zip"
mv "$stage/Cadet-arm64.zip" build/mac/
(cd build/mac && shasum -a 256 Cadet-arm64.zip >Cadet-arm64.zip.sha256)
# Replace the generated app only after all checks succeed.
if [ -d build/mac/Cadet.app ]; then mv build/mac/Cadet.app "$stage/previous.app"; fi
if ! mv "$app" build/mac/Cadet.app; then
    if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" build/mac/Cadet.app; fi
    exit 1
fi
echo 'Open build/mac/Cadet.app'
