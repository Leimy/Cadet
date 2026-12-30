# Keel IPC before and after TLB retention

On the ten-core Apple M5 laptop, one busy client/server pair now completes **3.33 million round trips/s** on a four-vCPU guest. Ten pairs together deliver **1.44 million/s**. The global trap lock still serializes dispatch. Renderers spend much more time computing between traps.

## What changed

Both versions use separate address spaces and the same IPC protocol. Each active vCPU runs one client/server pair. The client publishes a sequence number, invokes the server with its run right, waits for a yield and checks the complemented word. Each direction has one writer and one read-only peer. Each trip includes two traps, two resumes and the normal grant checks.

Preview 6 discarded the local TLB at every resume. [Keel now retains ASID-tagged translations](../kernel/initial/README.md#translation-lifetime), switches roots before unlocking and invalidates across CPUs when mappings are withdrawn. No new system call or kernel service was added.

| vCPUs | Pairs | Preview 6 p50 ns | New p50 ns | New p95 ns | New p99 ns | Preview 6 million/s | New million/s | New range over 9 boots |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 4 | 1 | 875 | 292 | 292 | 292 | 1.07 | 3.33 | 3.24–3.37 |
| 4 | 2 | 1,292 | 708 | 833 | 875 | 1.49 | 2.80 | 2.64–2.85 |
| 4 | 4 | 1,958 | 1,167 | 4,000 | 6,417 | 1.95 | 2.51 | 1.55–2.69 |
| 8 | 8 | 2,875 | 1,667 | 8,083 | 14,625 | 1.39 | 1.54 | 1.48–1.59 |
| 10 | 10 | 3,167 | 1,792 | 8,042 | 13,292 | 1.33 | 1.44 | 1.15–1.50 |
| 1* | 1 | 750 | 292 | 292 | 292 | 1.11 | 3.36 | 3.17–3.37 |
| 2* | 2 | 1,250 | 708 | 833 | 875 | 1.48 | 2.78 | 2.72–2.87 |

The first five rows use the unmodified privileged prefixes for each build. The desktop requires four or more CPUs. Starred configurations lower the launcher minimum and replace five early boot instructions in the test image, leaving the measured paths unchanged. All results use macOS 27.2.1 and Virtualization.framework. The two campaigns ran at different times. Throughput sums all clients.

**Tail latency was mixed.** Four busy pairs regressed at p99 from 3.67 to 6.42 µs. At ten pairs p99 improved from 59.29 to 13.29 µs. The ten-pair mean changed less, from 7.30 to 6.94 µs. The virtual CPUs share the laptop with macOS. The latest ten-pair start missed the target by 3.55 ms in one new run. Small throughput differences should be interpreted with the run ranges in mind.

## Two controls on the new code

| Pairs | Mean ns | With resume flush ns | Paired saving ns | Lock acquisition ns per trip | Whole trip with lock probe ns |
|---:|---:|---:|---:|---:|---:|
| 1* | 288 | 835 | 548 | 19 | 317 |
| 2* | 709 | 1,373 | 673 | 293 | 901 |
| 4 | 1,583 | 2,306 | 727 | 1,326 | 1,963 |
| 8 | 5,168 | 5,976 | 743 | 5,310 | 6,099 |
| 10 | 6,938 | 8,919 | 2,099 | 7,083 | 7,897 |

- The [flush control](ipc-variants.fnl) adds local invalidation and its barriers back on every resume. It keeps the new root handoff and all retirement checks. Savings are medians of paired differences in boot means, including refill and contention effects.
- A separate build times both lock acquisitions with the guest counter, checks trap counts and accumulates ticks per CPU. It includes lock instructions, wait time, timer barriers, two extra control traps per window on CPU 0 and any host descheduling during acquisition. At ten CPUs the ratio is about 90% **in this instrumented build**. Instrumentation changes contention. These costs overlap and cannot be added to predict a speedup.

## Other paths

With one busy pair on the standard four-vCPU guest, the counter-only mean was 8.8 ns. An out-of-range notification averaged 137 ns, a valid already-pending notification 139 ns, and run/yield without updating the payload 282 ns. The two notification paths differ by less than one counter tick on average. This does not establish a standalone cost for a capability check.

A separate trial times CPU 0 publishing a sequence and signaling CPU 1 until the receiver observes it. Only this pair is active. It can observe the word before the notification arrives. A 50 µs pause before timing lets the receiver park, with no guarantee it slept. Each test takes 400 samples after 20 warm-ups.

| vCPUs | Back-to-back p50 / p95 / p99 µs | After pause p50 / p95 / p99 µs |
|---:|---:|---:|
| 2* | 3.08 / 3.42 / 5.29 | 6.13 / 8.71 / 10.25 |
| 4 | 3.08 / 3.33 / 4.54 | 6.13 / 8.00 / 10.17 |
| 8 | 3.08 / 3.58 / 5.54 | 6.13 / 8.75 / 10.38 |
| 10 | 3.17 / 4.17 / 4.63 | 6.50 / 8.75 / 10.46 |

The [trial](board/ipc_trial.adb) links the kernel's [grant accounting](../kernel/initial/grants.adb) object into user space. A million calls averaged 1.15 ns per finite debit, 1.39 ns within a periodic window and 3.53 ns with renewal every call on the four-vCPU guest with one active pair. These hot loops include accumulation. They exclude timer programming, interrupts, scheduling and sponsor bookkeeping.

## Reproduce locally

Use the [source build](README.md) on a ten-core or larger Apple silicon Mac. The runner uses disposable disks, no network and a SPARK user program in place of the desktop. It checks the rebuilt privileged image against the desktop prefix before running.

```sh
./mac/build.sh
./mac/ipc-build.sh
./fnl mac/ipc.fnl 9
./fnl mac/ipc.fnl 9 --report
```

The last command rereads the recorded boots under `build/vz/ipc`. A fresh run overwrites matching samples. Two untimed [mapping tests](../VERIFICATION.md#translation-retirement) precede nine sweeps rotating the order of sizes and variants for 153 measurement boots. Each phase warms up 128 times per pair and targets a shared 20 ms window. The rate includes histogram and loop work through the last finish. Latency brackets individual operations without subtracting counter overhead.

The 24 MHz counter resolves about 41.7 ns. Histogram upper bounds advance in steps of 1 tick through 255, 16 through 1,791 and 256 through 13,823, then overflow. Each statistic is the median across boots after pooling pairs within each boot. The historical Preview 6 measurements used the earlier harness and kernel at `3cdaab0`. The new runner compares the current build with its controls.

The first 128 KiB of `desktop.img` had the following SHA-256 digests on this machine.

| Image | Digest |
|---|---|
| Preview 6 | `2a576a777553be0c46fba439639d0f348b6e975c7da5b46bf526597aee4c250b` |
| Retaining translations | `b03d78b68bb7208c840fd4b8cebf5b6b770ba378f587e7010f08a7600afd43b0` |
