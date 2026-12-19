# Sourced from the project directory by build.sh and prove.sh.
KEEL_TOOLS=${KEEL_TOOLS:-"$PWD/.tools"}
PATH="$KEEL_TOOLS/gnat-aarch64-elf-darwin-aarch64-16.1.0-1/bin:$KEEL_TOOLS/gnatprove-aarch64-darwin-16.1.0-1/bin:$KEEL_TOOLS/gprbuild-aarch64-darwin-26.0.0-1/bin:$PATH"
export PATH KEEL_TOOLS
