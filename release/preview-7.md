**[Download Cadet.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-arm64.zip)** · [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-arm64.zip.sha256) · [Install and verify](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/release/README.md)

**[Download Cadet Station.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-Station-arm64.zip)** · [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-Station-arm64.zip.sha256) · [Pair a second Mac](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/release/README.md#pair-a-second-mac)

Start with **Cadet.app**. The desktop includes the Fennel REPL, an offline guided tour and the matching Station installer. The separate Station ZIP is for an already paired worker Mac.

### Take a function through a reboot

The regular desktop now opens **Keel guest**. Fennel runs in its own actor in the same VM as the clock and simulation. Enter these lines one at a time.

```fennel
(c.display)
(fn twice [n] (* 2 n))
(twice 21)
```

Quit with Command-Q, reopen Cadet and enter `(twice 21)` again. You should get **42**. Guest SQLite saved the function source. Now [fork your environment](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/README.md#fork-a-fennel-environment-in-the-guest), change a helper and see why the guest refuses to publish the caller without its changed helper.

- **Keel guest** saves named functions and your choice of environment. Each environment holds 1,024 bytes including names and framing. You get one fork. An input that exhausts its 100 ms interpreter CPU allowance stops the prompt. Reopen Cadet to resume from saved definitions.
- **Mac tools** keeps the familiar drawing, funding, document and compiler commands. It starts on demand and has a separate history. These tools and the guided tour run as your Mac user.

### Under the hood

Keel retains address translations across actor switches. The desktop uses existing kernel operations for the new actor, with an additional image window and four shared pages. See the [IPC measurements](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/mac/IPC.md) and [proof boundaries](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/VERIFICATION.md#apple-desktop). The [live kernel upgrade lab](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/mac/WARM.md) and [guest HTTP server](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/net/web/README.md) are separate source experiments.

### Before upgrading

Use Apple silicon with macOS 15 or later. Quit Cadet and [back up both desktop disks together](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/mac/README.md#what-persists). Update both ends of a worker pairing. Keep the worker’s disks, pairing files and Keychain entry. Local rendering needs a 10-vCPU guest and the optional worker needs 34 vCPUs.

This is an early experiment. Use test data, trusted code and a trusted LAN. Both apps are signed ad hoc and unnotarized. If macOS blocks them, [build locally](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/README.md#build-the-mac-app).

[Getting started](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/Getting%20Started.md) · [Desktop guide](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/mac/README.md#the-guest-prompt) · [How Keel works](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.7/ARCHITECTURE.md)
