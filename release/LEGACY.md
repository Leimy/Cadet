# Legacy Terminal preview 1

[Download the preview and checksum](https://github.com/Leimy/Cadet/releases/tag/v0.1.0-alpha.1). Use the two files named `Cadet-macos-arm64.tar.gz` and `Cadet-macos-arm64.tar.gz.sha256`. The automatic GitHub source archives require a separate build.

In Terminal, from the directory containing both files, verify the checksum before extracting. Stop if it fails.

```sh
shasum -a 256 -c Cadet-macos-arm64.tar.gz.sha256
tar -xzf Cadet-macos-arm64.tar.gz
cd Cadet
./cadet --demo
```

Expect the Fennel prompt. Try `(c.get :trial :total)` to see 42. Press Ctrl-D to exit. For the live desktop, install Python 3 and QEMU if needed, then run `./cadet --desk practice`. See [the included guide](START.md) for data locations, optional compilation and limitations. Apple silicon, macOS 15 or newer. Local ad hoc signatures only. This preview has no Apple notarization.

## Build and test the archive

Maintainers need the [source build tools](../README.md#reproduce-on-apple-silicon) including the full `./tools.sh` setup. Run these commands from a clean checkout at the commit you intend to ship.

```sh
./fnl release/package.fnl
./fnl release/check.fnl
./fnl release/check.fnl --compile
```

The packager exports the Git index into an isolated directory, rebuilds the host and guest binaries and builds Drawterm from the pinned commit. It copies an explicit file list, checks the macOS architecture, deployment target and library paths, and creates the archive and checksum under `build/release/`. It never publishes a release.

The new build includes a Fennel runner in place of preview 1’s Python dependency. The checks extract into a temporary directory, run both Terminal modes and exercise the live Drawterm window. The first check skips compilation. The second downloads the optional compiler, rebuilds the saved program, and verifies all three surfaces through Drawterm. For an offline check, use `CADET_COMPILER_SEED="$PWD/.tools" ./fnl release/check.fnl --compile` with the cached downloads from `./tools.sh`. The installer verifies the same digests. Run on a logged-in graphical Mac with QEMU available. The checks do not test Gatekeeper on another Mac.
