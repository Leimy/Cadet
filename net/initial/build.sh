#!/bin/sh
# Both sessions use the same kernel. Drawterm also bundles the storage bootstrap.
set -eu
cd "$(dirname "$0")/../.."
exec ./display/live-build.sh
