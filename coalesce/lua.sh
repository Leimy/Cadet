#!/bin/sh
# Private host tool, no system installation. Digest from https://www.lua.org/ftp/
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/lua
cd build/lua
archive=lua-5.4.8.tar.gz
if [ ! -f "$archive" ]; then
  curl -fL -o "$archive.part" "https://www.lua.org/ftp/$archive"
  mv "$archive.part" "$archive"
fi
echo "4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae  $archive" | shasum -a 256 -c -
tar -xzf "$archive"
make -C lua-5.4.8/src -j4 posix
lua-5.4.8/src/lua -v
