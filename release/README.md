# Install Cadet for Apple silicon

**[Preview 7](https://github.com/Leimy/Cadet/releases/tag/v0.1.0-alpha.7)** requires an Apple silicon Mac running macOS 15 or later. Start with the desktop ZIP. It includes a copy of the worker installer and Station app.

| Download | When to use it | Verify |
| --- | --- | --- |
| [Cadet.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-arm64.zip) | Desktop, Fennel REPL, guided tour, local rendering and first pairing | [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-arm64.zip.sha256) |
| [Cadet Station.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-Station-arm64.zip) | Replace the app on a worker Mac already paired with this version | [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-Station-arm64.zip.sha256) |

1. [Verify the ZIP](#verify-a-download), double-click it in a local folder such as Downloads, then move **Cadet.app** to Applications. Synced folders can add Finder metadata that invalidates a signature check.
2. Open Cadet. Look for the clock, bouncing balls and the **Keel guest** prompt. Try `(c.help)` or [save a function and reopen it](../mac/README.md#the-guest-prompt).
3. Click **Guided tour**. Press Return for each step. Closing this temporary window discards its changes. Your regular desktop is separate.

The tour runs offline. The app bundles Keel, its starter programs and Fennel. You need no separate emulator, Python, Terminal setup or compiler for the tour. The first [program build](../Getting%20Started.md#4-make-a-clock-run-backwards) downloads GNAT. [Networking](../mac/README.md#talk-to-a-station) is optional.

**This is an early experiment.** Both apps have ad hoc signatures and no Apple notarization. macOS may block them. If blocked, [build from source](../README.md#build-the-mac-app). Use test data and trusted code. The default Fennel prompt runs in a guest actor. **Mac tools**, the guided tour and the hosted compiler run with your Mac account's privileges.

### Try the parallel renderer

Choose **Spaces → Raytrace Orbit…**, enter `fourth` and click **This Mac**. Compare the original scene with a fork that has one extra sphere. Try `orrery` to render 217 spheres in each panel. [Add your own sphere](../Getting%20Started.md#give-a-fork-its-own-sphere) or [zoom into Mandelbrot](../mac/README.md#watch-a-mandelbrot-space). Eight SPARK workers render locally without a network connection. Your Mac must support a 10-vCPU guest for rendering. The regular desktop, viewer, observer and Station use additional VMs.

### Pair a second Mac

**Both Macs** adds 32 workers on a Mac that supports a 34-vCPU guest. Use a trusted LAN. Sign in to both Macs so their VM helpers can use the login Keychain. First pairing needs noninteractive IPv4 SSH access to the worker. Quit any previous Station. If you used Preview 5, [stop its background worker](../linda/README.md#first-pairing-or-update) before pairing.

1. On the desktop Mac, run these commands in Terminal. Replace `stud1.local` with the worker hostname.

   ```sh
   cd /Applications/Cadet.app/Contents/Resources
   ../MacOS/host-fnl linda/workers.fnl install stud1.local
   ```

2. On the worker Mac, open `~/Applications/Cadet Station.app`. Allow local network access if prompted. Compare the public key in the window with the worker identity printed by the installer. Wait for **Ready** and **32 workers**.
3. On the desktop, select **Spaces → Raytrace Orbit… → Both Macs**. Use the same hostname. No SSH session is needed for the render. To check the connection from the same Terminal directory, run `../MacOS/host-fnl linda/workers.fnl status stud1.local`.

Each guest creates a [persistent identity Space](../linda/README.md#the-identity-space). The guests authenticate each other and encrypt render data. Both hosts remain trusted. Job controls and timing are visible. If either app closes, reopen both to [recover committed tiles](../linda/README.md#recover-a-paired-workers-tiles). Recovery preserves reassigned work and skips unfinished calculations.

The standalone Station ZIP contains the same worker app. On an already paired worker, quit Station, verify and unzip the archive, replace the app in `~/Applications` and reopen it. Keep the existing disks, pairing files and Keychain entry. A fresh Station download alone cannot establish a pairing.

### Try a document

Choose **Spaces → New quote example**. Select **total** to see why 42 is stale. Click **Recompute in new fork…**, review the saved Fennel and click **Run once**. Check only **total**, then **Publish selected**. [Open the parent](../mac/README.md#edit-a-space-in-a-document-window) to see 56.

### Connect to a Fennel Station

Preview 7 includes the client for this separate REPL service. Cadet Station.app handles rendering. If a Station is already running and you have key-based SSH access, quit Cadet and launch it from Terminal. Replace `stud1.local` with the Station’s hostname.

```sh
/Applications/Cadet.app/Contents/MacOS/Cadet --station stud1.local
```

Select **Mac tools** and enter `(. (c.network) :peer)` to check the connection. Then [fund the network actors and send a message](../mac/README.md#talk-to-a-station). Use a trusted LAN. UDP payloads are visible on the network.

The [receiver setup](../net/PAIR.md#keep-a-station-running) uses a separate source checkout. Preview 3 connects to the older Python receiver. Upgrade both ends together.

### Verify a download

For a checksum comparison, save the ZIP and checksum in the same folder. Keep the archive. From that folder in Terminal run `shasum -a 256 -c Cadet-arm64.zip.sha256`. For the worker archive use `shasum -a 256 -c Cadet-Station-arm64.zip.sha256`. Expect the archive name followed by `OK`. Stop if the check fails.

### Upgrading

Quit the previous version with Command-Q. Back up [both disks together](../mac/README.md#what-persists) before replacing the app. Preview 7 uses the same desktop directory as Previews 2 through 6. Saved guest functions live in `spaces.raw`. The new prompt starts with its own environment. Update both ends of a worker pairing together. The legacy Terminal environment keeps a separate collection.

[What makes this worth trying?](../WHY.md) · [Mac guide](../mac/README.md) · [Safety and proof boundaries](../VERIFICATION.md#apple-desktop)

## For maintainers

[Build and test](../mac/README.md#build-and-test) with `./mac/build.sh` and `./mac/check.sh` after toolchain setup. Publish `Cadet-arm64.zip`, `Cadet-Station-arm64.zip` and both adjacent `.sha256` files from `build/mac/`. The [legacy scripts](LEGACY.md) reproduce preview 1 only.
