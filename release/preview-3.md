**[Download Cadet.app for Apple silicon](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.3/Cadet-arm64.zip)** · [Verify the ZIP](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.3/release/README.md)

Unzip, move Cadet.app to Applications and click **Guided tour**. Press Return to run each Fennel step in a temporary guest. The tour works offline on Apple silicon with macOS 15 or newer. Everything it needs is in the app.

- Change the price while a clerk works. See why 42 gets rejected and how to publish 56 without restoring a deleted note.
- Use **Spaces** to open an item, inspect its origins or prepare a fork.
- Restart the guest console driver. Try its old handle and check that your guest and edits survived.
- Run `(c.measure)` to time your own desktop queries. See [the file comparison, measurements and proof limits](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.3/WHY.md).
- Optionally [connect to a resident Station](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.3/mac/README.md#talk-to-a-station) over UDP. The network actors run in the same guest as the desktop.

**Early developer preview.** Keel is a small SPARK microkernel. Its isolation applies to guest actors. The hosted Fennel prompt and optional compiler run as your Mac user. Use trusted code and test data. Quit and back up your existing desktop disks before upgrading.

The app is signed ad hoc and has no Apple notarization. macOS may block downloaded copies. A [local build](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.3/README.md#build-the-mac-app) is available. The separate source archives below require developer tools.
