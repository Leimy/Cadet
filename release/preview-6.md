**[Download Cadet.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-arm64.zip)** · [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-arm64.zip.sha256) · [Install and verify](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/release/README.md)

**[Download Cadet Station.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-Station-arm64.zip)** · [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-Station-arm64.zip.sha256) · [Pair a second Mac](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/release/README.md#pair-a-second-mac)

Start with **Cadet.app**. The desktop includes the Fennel REPL, an offline guided tour and the matching Station installer. The separate Station ZIP is for an already paired worker Mac.

### Give a fork its own sphere

Choose **Spaces → Raytrace Orbit…**, enter `fourth` and click **This Mac**. The left scene stays put. On the right, a new sphere changes the reflections. Each sphere is now a Space. [Edit one in Fennel](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/Getting%20Started.md#give-a-fork-its-own-sphere) and render again without rebuilding the program. Try `orrery` for 217 spheres per panel.

The SPARK raytracer uses a bounding volume hierarchy and 256 samples per pixel. Workers take another tile as soon as they finish. **Show workers** reveals who painted each tile. **Replay** uses the stored pixels.

### Bring a second Mac back online

The new **Cadet Station.app** runs a Keel guest with 32 remote workers alongside the desktop’s eight local workers. Pair once using SSH. Ordinary jobs run with both apps open, without an SSH session or login service.

Each guest saves completed tiles in its own child Space. Reopen both apps after a disconnect to [reconcile saved tiles](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/linda/README.md#recover-a-paired-workers-tiles). The parent rejects results for reassigned tickets. Recovery does not restart unfinished calculations. In a two-Mac reboot test, the parent recognized all 200 previously published remote tiles, stayed at revision 722 and needed zero rerenders.

### Before upgrading

- Apple silicon and macOS 15 or later. Rendering requires support for a 10-vCPU guest locally and 34 vCPUs on the optional worker.
- Back up [both desktop disks together](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/mac/README.md#what-persists). If you used the Preview 5 worker, [stop it before pairing](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/linda/README.md#first-pairing-or-update). Use matching apps.
- Use trusted Macs and a trusted LAN. The guests authenticate each other and encrypt render data. Job control and timing remain visible. Each guest stores an [encrypted identity Space](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/linda/README.md#the-identity-space) with a separate unlock value in the Mac login Keychain. The VM host remains trusted.
- This is an early experiment. Both apps are signed ad hoc and unnotarized. If macOS blocks them, [build locally](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/README.md#build-the-mac-app). Fennel runs as your Mac user. Use test data and trusted code.

[Getting started](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/Getting%20Started.md) · [How Keel works](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/ARCHITECTURE.md) · [Tests and proof boundaries](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.6/VERIFICATION.md#live-image-space)
