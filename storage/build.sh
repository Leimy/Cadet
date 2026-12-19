#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./formula/build.sh
./native/build.sh
