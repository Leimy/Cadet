**[Download Cadet.app for Apple silicon](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.5/Cadet-arm64.zip)** · [SHA-256](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.5/Cadet-arm64.zip.sha256) · [Install and verify](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.5/release/README.md)

### Fork a scene and move the light

Choose **Spaces → Raytrace Orbit… → This Mac**. Eight native SPARK workers paint both versions side by side. In the original desktop, type `(c.put :relit :light 6)` and render again. Watch the shadows change on the right.

![Slowed replay of the two scenes from a 40-worker run](https://raw.githubusercontent.com/Leimy/Cadet/v0.1.0-alpha.5/mac/orbit.gif)

- **Show workers** identifies who computed each tile. **Worker timeline** shows measured overlap. **Replay** reads stored pixels without running the workers.
- **Paint Mandelbrot…** lets you drag a rectangle to compute a closer view in a new image Space.
- **Open saved image…** replays either kind of image offline. The live observer can leave and catch up while the workers continue.

### Add a second Mac

The app includes a [worker Station installer](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.5/linda/README.md#pair-a-worker-station). Pair once over SSH, then choose **Both Macs** for 8 local and 32 remote workers. Ordinary jobs connect directly. Use a trusted LAN because traffic is authenticated but unencrypted.

The 40-worker test matched the local render at all 307,200 pixels. Every worker contributed to both views. The privileged kernel stayed the same across desktop, worker and Station images. [Verification and limitations](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.5/VERIFICATION.md#live-image-space)

### Before upgrading

Early experiment for Apple silicon and macOS 15 or newer. Back up [both desktop disks](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.5/mac/README.md#what-persists) together. Rendering requires support for a 10-vCPU guest locally and, if paired, 34 vCPUs remotely. The regular desktop defaults to four.

The app is signed ad hoc and unnotarized. If macOS blocks it, [build locally](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.5/README.md#build-the-mac-app). Use trusted code and test data. Fennel runs as your Mac user. The guided tour and local renderers work offline without GNAT, QEMU or Python.
