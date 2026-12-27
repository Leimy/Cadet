**[Download Cadet.app for Apple silicon](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.4/Cadet-arm64.zip)** · [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.4/Cadet-arm64.zip.sha256) · [Install and verify](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.4/release/README.md)

Preview 4 connects to a **Fennel Station** and lets you edit a Space in a document window. The 15-step guided tour works offline. Open Cadet, click **Guided tour** and press Return to run each step on a temporary desktop.

### Talk to another Keel guest

If you already have a Fennel Station and key-based SSH access, quit Cadet and run this in Terminal. Replace `stud1.local` with your Station’s hostname.

```sh
/Applications/Cadet.app/Contents/MacOS/Cadet --station stud1.local
```

Type `(. (c.network) :peer)` at the prompt. Then [fund the network actors and send a message](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.4/mac/README.md#talk-to-a-station). The app supports UDP echo and uppercase. Use a trusted LAN because packet contents are visible.

The ZIP includes the client. [Setting up the receiver](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.4/net/PAIR.md#keep-a-station-running) requires a separate checkout. Upgrade both ends together if you used Preview 3’s Python receiver.

### Try an edit offline

Choose **Spaces → New quote example** and select **total**. See why 42 became stale, run the saved Fennel function with a limited instruction grant, and publish only the revised total of 56. [Walk through the document](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.4/mac/README.md#edit-a-space-in-a-document-window).

### Tested in this build

Four- and ten-CPU Mac guests connected to the same 36-CPU Station. Both refused an unfunded send and returned all three replies, including a 1,472-byte binary echo after restarting the console driver. The desktop tests also verified saved edits and a compiled clock across guest reboots.

**Early developer preview for macOS 15 or later on Apple silicon.** Back up both desktop disks before upgrading. The app is signed ad hoc and has no Apple notarization. If macOS blocks it, [build locally](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.4/README.md#build-the-mac-app). The hosted prompt and optional compiler run with your Mac account’s privileges. Use trusted code and test data.
