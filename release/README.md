# Install Cadet for Apple silicon

**[Download Cadet-arm64.zip](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.3/Cadet-arm64.zip)** · [SHA-256 checksum](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.3/Cadet-arm64.zip.sha256) · [Preview 3 notes](https://github.com/Leimy/Cadet/releases/tag/v0.1.0-alpha.3)

You need an Apple silicon Mac running macOS 15 or later. Choose **Cadet-arm64.zip** under Assets. The automatically generated source archives are for building from source.

1. Double-click the ZIP in Finder and move **Cadet.app** to Applications.
2. Open Cadet. Look for the clock, bouncing balls and a Fennel prompt.
3. Click **Guided tour**. Press Return for each step. Closing this temporary window discards its changes. Your regular desktop is separate.

The tour runs offline. The app bundles Keel, its starter programs and Fennel. You need no separate emulator, Python, Terminal setup or compiler for the tour. The first [program build](../Getting%20Started.md#4-make-a-clock-run-backwards) downloads GNAT. [Networking](../mac/README.md#talk-to-a-station) is optional.

**This is an early experiment.** The app has an ad hoc signature and no Apple notarization. macOS may block it. If blocked, [build from source](../README.md#build-the-mac-app). Use test data and trusted code. The Fennel prompt and compiler run with your Mac account's privileges.

Preview 3 uses the older Python Station receiver for optional LAN access. If your Station runs Fennel, [build and launch the matching Mac app](../mac/README.md#talk-to-a-station). Offline use is unchanged.

### Verify a download

For a checksum comparison, save the ZIP and checksum in the same folder. Keep the archive. From that folder in Terminal run `shasum -a 256 -c Cadet-arm64.zip.sha256`. Expect `Cadet-arm64.zip: OK`. Stop if the check fails.

### Upgrading

Quit the previous version with Command-Q. Back up [both disks together](../mac/README.md#what-persists) before replacing the app. Preview 3 reuses preview 2's desktop directory. The legacy Terminal environment keeps a separate collection.

[What makes this worth trying?](../WHY.md) · [Mac guide](../mac/README.md) · [Safety and proof boundaries](../VERIFICATION.md#apple-desktop)

## For maintainers

[Build and test](../mac/README.md#build-and-test) with `./mac/build.sh` and `./mac/check.sh` after toolchain setup. Publish `build/mac/Cadet-arm64.zip` and its adjacent `.sha256` file. The [legacy scripts](LEGACY.md) reproduce preview 1 only.
