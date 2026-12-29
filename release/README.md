# Install Cadet for Apple silicon

**[Download Cadet-arm64.zip](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.5/Cadet-arm64.zip)** · [SHA-256 checksum](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.5/Cadet-arm64.zip.sha256) · [Preview 5 notes](https://github.com/Leimy/Cadet/releases/tag/v0.1.0-alpha.5)

You need an Apple silicon Mac running macOS 15 or later. Choose **Cadet-arm64.zip** under Assets. The automatically generated source archives are for building from source.

1. [Verify the ZIP](#verify-a-download), double-click it in a local folder such as Downloads, then move **Cadet.app** to Applications. Synced folders can add Finder metadata that invalidates a signature check.
2. Open Cadet. Look for the clock, bouncing balls and a Fennel prompt.
3. Click **Guided tour**. Press Return for each step. Closing this temporary window discards its changes. Your regular desktop is separate.

The tour runs offline. The app bundles Keel, its starter programs and Fennel. You need no separate emulator, Python, Terminal setup or compiler for the tour. The first [program build](../Getting%20Started.md#4-make-a-clock-run-backwards) downloads GNAT. [Networking](../mac/README.md#talk-to-a-station) is optional.

**This is an early experiment.** The app has an ad hoc signature and no Apple notarization. macOS may block it. If blocked, [build from source](../README.md#build-the-mac-app). Use test data and trusted code. The Fennel prompt and compiler run with your Mac account's privileges.

### Try the parallel renderer

Choose **Spaces → Raytrace Orbit… → This Mac**. Eight SPARK workers paint the saved scene and a fork with a different light. In the original desktop, try `(c.put :relit :light 6)` and render again. [Explore Orbit](../mac/README.md#raytrace-orbit) or [zoom into Mandelbrot](../mac/README.md#watch-a-mandelbrot-space). Local rendering works offline and needs enough CPUs for a 10-vCPU guest. The regular desktop, image viewer, observer and Station use additional VMs.

**Both Macs in Preview 5** adds a 34-vCPU guest with 32 workers. Follow the [Preview 5 pairing instructions](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.5/linda/README.md#pair-a-worker-station) using the installer bundled with the download. Setup uses SSH once. Normal renders use authenticated, unencrypted TCP on a trusted LAN. This service is separate from the Fennel Station below.

**Building from source?** Use [matching builds of Cadet and Cadet Station](../linda/README.md#pair-a-worker-station) for encrypted guest traffic and [automatic recovery of saved tiles](../linda/README.md#recover-a-paired-workers-tiles). Preview 5 and the standalone Station use different pairing protocols.

### Try a document

Choose **Spaces → New quote example**. Select **total** to see why 42 is stale. Click **Recompute in new fork…**, review the saved Fennel and click **Run once**. Check only **total**, then **Publish selected**. [Open the parent](../mac/README.md#edit-a-space-in-a-document-window) to see 56.

### Connect to a Fennel Station

Preview 5 includes the client. If a Station is already running and you have key-based SSH access, quit Cadet and launch it from Terminal. Replace `stud1.local` with the Station’s hostname.

```sh
/Applications/Cadet.app/Contents/MacOS/Cadet --station stud1.local
```

At the Fennel prompt, enter `(. (c.network) :peer)` to check the connection. Then [fund the network actors and send a message](../mac/README.md#talk-to-a-station). Use a trusted LAN. UDP payloads are visible on the network.

The [receiver setup](../net/PAIR.md#keep-a-station-running) uses a separate source checkout. Preview 3 connects to the older Python receiver. Upgrade both ends together.

### Verify a download

For a checksum comparison, save the ZIP and checksum in the same folder. Keep the archive. From that folder in Terminal run `shasum -a 256 -c Cadet-arm64.zip.sha256`. Expect `Cadet-arm64.zip: OK`. Stop if the check fails.

### Upgrading

Quit the previous version with Command-Q. Back up [both disks together](../mac/README.md#what-persists) before replacing the app. Preview 5 uses the same desktop directory as Previews 2 through 4. The legacy Terminal environment keeps a separate collection.

[What makes this worth trying?](../WHY.md) · [Mac guide](../mac/README.md) · [Safety and proof boundaries](../VERIFICATION.md#apple-desktop)

## For maintainers

[Build and test](../mac/README.md#build-and-test) with `./mac/build.sh` and `./mac/check.sh` after toolchain setup. Publish `build/mac/Cadet-arm64.zip` and its adjacent `.sha256` file. The [legacy scripts](LEGACY.md) reproduce preview 1 only.
