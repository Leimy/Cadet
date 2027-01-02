# Upgrade Keel inside a running VM

The kernel lab is a local, source-only version of the Mac desktop. It boots one kernel. You can compile its replacement while the desktop is running, put it in a guest Space and switch kernels at the same Fennel prompt.

**Use trusted builds and test data.** The lab has two temporary disks and no network interface. It leaves the regular desktop alone. Closing the window discards the lab disks.

## Try it

After [building the Mac app](../README.md#build-the-mac-app), run `./mac/kernel-lab.sh` in Terminal. For ten CPUs use `CADET_CPUS=10 ./mac/kernel-lab.sh`. Wait for the clock and simulation.

In a second Terminal in the same checkout, build the replacement. Use a fresh build number from 5 through 255 for each revision you want to keep.

```sh
./mac/warm-build.sh --desktop 5
```

At the desktop prompt, save a clock handle and a Fennel global. Fork the kernel Space and import the checked build into your copy.

```fennel
(global old (c.display :clock))
(global before (c.display))
(c.fork :keel :mine)
(c.kernel :mine 5)
(c.diff :mine)
(c.upgrade :mine)
```

Look for `:status "accepted"`, `:image 5` and `:epoch 1`. The number identifies the local build. The clock and simulation start again.

```fennel
(= before.pid (. (c.display) :pid))
(= before.boot (. (c.display) :boot))
(c.kill old)
```

Expect `true`, `false` and `"stale"`. The same VM and Fennel process are running. Each new desktop boot has its own identity. The old clock handle cannot kill its successor.

## Try a failed boot

Build the two test kernels from Terminal.

```sh
./mac/warm-build.sh --desktop 3
./mac/warm-build.sh --desktop 4
```

Back at the same prompt, change the image in the fork twice.

```fennel
(c.kernel :mine 3)
(c.upgrade :mine)
(c.kernel :mine 4)
(c.upgrade :mine)
(c.rollback)
```

The stuck build reports `"timeout"` and the faulting build reports `"fault"`. Both receipts should still identify image 5. The fork now points at 4, but the last good image is already safe in guest memory. The explicit rollback returns to image 1. A second rollback selects the saved object for 5. Keep the matching local build files for manual switches.

## How the switch works

1. The owner imports an ELF into the guest SQLite collection. The [Mac controller](live.lua) compares the immutable object byte for byte with the local build before requesting retirement. The [SPARK loader](../display/initial/space_loader.adb) reads that same object from the guest collection, checks the three segments and fills a fixed 64 KiB staging area.
2. The [desktop coordinator](../display/initial/desktop.adb) settles CPU grants, stops schedulers, and waits for both block devices and vsock to acknowledge reset. Init requests the switch. Space names, files, SQLite and device protocols stay in user space.
3. The [handoff code](../kernel/initial/warm.inc) parks every secondary CPU before copying the candidate to the spare bank. The previous bank remains intact. The fixed recovery page probes the new kernel through its first user-mode entry. A fault or a missed 250 ms deadline triggers [one retry](board/warm_policy.adb) with the accepted bank.
4. The desktop reopens the two disks and resumes the console sequence on a fresh vsock port. The Mac controller checks the new epoch and VM identity. AppKit clears old frames. Fennel globals and history stay in the original process.

**Limits.** This is a warm restart. Guest stacks, in-flight work and actor handles do not migrate. Saved Spaces and account balances survive. Normal boot funding applies again. The health check ends before the desktop relaunches. A later failure, a device that never drains, a CPU that cannot park, or a kernel that damages the recovery page or disables the timer can still require a VM restart. The experiment trusts the host, local build directory and guest supervisor.

## Reproduce the checks

```sh
./mac/kernel-lab.sh --check 4
./mac/kernel-lab.sh --check 10
./mac/kernel-lab.sh --smoke
```

The [session test](warm-session.fnl) builds the candidates after the first frames arrive. It checks five switches, stale handles, a console restart, owner-only upgrade, a surviving deposit and a Space edit. The AppKit smoke test checks that both pictures advance after the switch. See [verification and assumptions](../VERIFICATION.md#warm-kernel-handoff).

## Original staged test

The smaller [test board](board/warm_trial.adb) has a single device owner. Its [runner](warm.fnl) places four images in the VM at launch and keeps its own hosted kernel Spaces under `build/vz/warm/spaces`. Use it to measure the handoff without desktop shutdown or disk recovery.

```sh
./mac/warm-build.sh
./fnl mac/warm.fnl 4
./fnl mac/warm.fnl 10
```

Add `--interactive` to try `(c.upgrade :next)`, `(c.upgrade :stuck)` and `(c.rollback)`. On the M5 laptop, four-CPU switches took 0.40–0.45 ms, timeout recovery 250.54 ms and fault recovery 0.45 ms. The ten-CPU run took 1.03–1.53 ms, 253.26 ms and 3.40 ms respectively. These are individual staged-test runs, excluding build, Space lookup and VM startup.
