#!/bin/sh
# Both sessions boot the live image. The console selects the actor set.
set -eu
cd "$(dirname "$0")/../.."
exec ./display/live-build.sh
