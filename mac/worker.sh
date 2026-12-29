#!/bin/sh
# Run after mac/board.sh. Only the dedicated VZ helper has the entitlement.
set -eu
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=15.0
mkdir -p build/mac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/cadet-station.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Cadet Station.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res"
sed -e 's/com.leimy.cadet.studio/com.leimy.cadet.station/' -e 's/>Cadet</>Cadet Station</g' \
    -e '/<key>NSHighResolutionCapable/i\
<key>NSLocalNetworkUsageDescription</key><string>Accept authenticated jobs and return guest results to your paired Cadet desktop.</string>
' mac/Info.plist > "$app/Contents/Info.plist"
cc -O2 -Wall -Werror -fobjc-arc -fobjc-arc-exceptions -framework Cocoa -framework Virtualization \
    mac/worker.m -o "$bin/Cadet Station"
cc -O2 -Wall -Werror -fobjc-arc -DCADET_ONLY_WORKER -framework Security -framework Foundation -framework Virtualization \
    mac/machine.m -o "$bin/machine"
cp build/vz/paired.img build/vz/client-nic.elf build/vz/client-ipv4.elf \
    build/vz/client-service.elf build/vz/reconcile.elf build/vz/policy-entry.elf \
    build/vz/sql/projection-entry.elf "$res/"
cp build/vz/paired-udp.elf "$res/client-udp.elf"
cp build/vz/monocypher-4.0.3/LICENCE.md "$res/Monocypher.md"
codesign --force --sign - --entitlements mac/virtualization.plist "$bin/machine"
cp "$bin/machine" build/vz/identity-machine
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$tmp/Cadet-Station-arm64.zip"
mv "$tmp/Cadet-Station-arm64.zip" build/mac/
(cd build/mac && shasum -a 256 Cadet-Station-arm64.zip >Cadet-Station-arm64.zip.sha256)
if [ -d "build/mac/Cadet Station.app" ]; then mv "build/mac/Cadet Station.app" "$tmp/previous.app"; fi
mv "$app" build/mac/
echo "Open build/mac/Cadet Station.app"
