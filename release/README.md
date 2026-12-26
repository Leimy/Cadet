# Install Cadet for Apple silicon

[Download Cadet-arm64.zip](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.2/Cadet-arm64.zip) · [SHA-256 checksum](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.2/Cadet-arm64.zip.sha256) · [Release notes](https://github.com/Leimy/Cadet/releases/tag/v0.1.0-alpha.2)

You need an Apple silicon Mac with macOS 15 or newer. The ZIP contains the app, Keel guest, Fennel prompt and starter programs. You can run them offline. The first time you compile an edit, Cadet downloads the pinned GNAT cross compiler.

**Developer preview 2 is signed ad hoc and has no Apple notarization.** macOS may block a downloaded copy. If that happens, [build from source](../README.md#build-the-mac-app). Use trusted code at the prompt. Fennel and the compiler run under your Mac account.

1. Save the ZIP and checksum in the same folder. Keep the original archive to verify it. In Terminal, from that folder, run `shasum -a 256 -c Cadet-arm64.zip.sha256`. Expect `Cadet-arm64.zip: OK`. Stop if verification fails.
2. Double-click the ZIP in Finder. Move `Cadet.app` to Applications and open it.
3. Look for a clock, bouncing balls and the `>>` prompt. Type each line and press Return.

```fennel
(c.display)
(c.get :station :simulation)
(c.get :outputs :simulation)
```

Try the last line again while the balls are moving. Then [fork a Space and edit a clock](../Getting%20Started.md) or [restart the console driver without losing the prompt](../mac/README.md#when-a-driver-dies).

Quit with Command-Q. Your programs, bindings and ledger live on [two private disks](../mac/README.md#what-persists) under `~/Library/Application Support/Cadet/Desktop/`. The earlier Terminal preview keeps a separate collection. There is no automatic migration.

## For maintainers

[Build and test the app](../mac/README.md#build-and-test) with `./mac/build.sh` and `./mac/check.sh` after toolchain setup. Publish `build/mac/Cadet-arm64.zip` and its adjacent `.sha256` file. The [older packaging scripts](LEGACY.md) reproduce preview 1 only.
