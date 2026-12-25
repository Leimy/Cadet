#!/bin/sh
# Apple silicon host. Cache toolchains locally and check every download.
set -eu
case "${1:-}" in
    ""|--compiler) ;;
    *) echo "usage: ./tools.sh [--compiler]" >&2; exit 2 ;;
esac
cd "$(dirname "$0")"
mkdir -p "${KEEL_TOOLS:-.tools}"
cd "${KEEL_TOOLS:-.tools}"
fetch() {
    if [ ! -f "$2" ]; then
        curl -fL --retry 2 "$3" -o "$2.part"
        printf '%s  %s\n' "$1" "$2.part" | shasum -a 256 -c -
        mv "$2.part" "$2"
    fi
    printf '%s  %s\n' "$1" "$2" | shasum -a 256 -c -
}
while read -r digest file release; do
    if [ "${1:-}" = --compiler ]; then
        case "$file" in gnat-aarch64-elf-*) ;; *) continue ;; esac
    fi
    fetch "$digest" "$file" "https://github.com/alire-project/GNAT-FSF-builds/releases/download/$release/$file"
    tar -xzf "$file"
done <<'PACKAGES'
24772f112dd7a0baf40333e9142922b30ccdd19b8f70441eac8006b78cdfd90d gnatprove-aarch64-darwin-16.1.0-1.tar.gz gnatprove-16.1.0-1
657cf254323eb91f79768918e8bd8887d6da7ac6056732a38f21e2848267da18 gnat-aarch64-darwin-16.1.0-1.tar.gz gnat-16.1.0-1
0fd804a9dcdf58f1382648dbfe76b4c2a4c348554ac3967f66de95c824fff090 gnat-aarch64-elf-darwin-aarch64-16.1.0-1.tar.gz gnat-16.1.0-1
6bf7d80c8a9702d851c5b992d7c72a07a9dbf13e8de9947b80927ea2667b6be8 gprbuild-aarch64-darwin-26.0.0-1.tar.gz gprbuild-26.0.0-1
PACKAGES
fetch 19b5065f28bbbac2557d0056b339fe0f506323b784384359622b576925f2fac6 system.ads \
    https://raw.githubusercontent.com/AdaCore/bb-runtimes/854b50ec30e7abb1874e56e0a1c5b32b76d40137/src/system/system-xi-arm.ads
