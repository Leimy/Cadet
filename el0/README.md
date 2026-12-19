# Keel's first EL0 system call

18 December 2026 · AArch64, one CPU, one caller

The [boot code](entry.S) installs a vector table, selects a 16 KiB kernel stack and a separate 4 KiB user stack, then enters [the caller](user.S) with ERET. On a synchronous exception from AArch64 EL0, vector slot 8 saves X0 through X30 and initializes a kernel action word. SPARK receives the exception syndrome and a pointer to that 256-byte frame.

## Read the round trip

1. The caller puts the quiet NaN bit pattern `0x7ff800000000cafe` in X0, selects Echo with X8 = 0 and executes `svc #0`. No FP or SIMD instructions are required.
2. [Dispatch](traps.adb) checks the syndrome and the entire 64-bit syscall number. Echo leaves X0 alone and sets X1 to zero. An unknown operation clears X0 and sets X1 to one. The negative test uses X8 = 2^32 so accidental truncation would select Echo.
3. Assembly restores the frame and executes ERET. The hardware has already set ELR_EL1 to the instruction following SVC. The caller checks both results, register sentinels and its stack.
4. Only the test harness uses `svc #1` with X0 = 0xcafe to request PSCI power-off. This is a trusted test exit, available to the sole caller. An unexpected exception or a bad exit cookie parks the CPU. In a disposable build we cleared X2 after register restore. The caller caught it and executed BRK, and the VM never requested power-off.

The [contracts](traps.ads) cover every syndrome and frame. GNATprove discharged seven checks, including preservation of X2 through X30 and the return action for every path. The proof starts with a valid frame. Assembly, the calling convention and exception return are outside it. The [TCG trace check](check.py) independently checks the three SVC syndromes and both return PCs.

## What it costs

| Part | Instructions | Bytes |
| --- | ---: | ---: |
| EL1 boot after image header | 18 | 72 |
| Common assembly path from lower_sync through ERET | 39 | 156 |
| Shutdown and failure paths | 6 | 24 |
| SPARK dispatcher, all paths | 24 | 96 |
| EL0 test caller | 42 | 168 |

The vector table separately occupies 2,048 bytes including padding. One branch from the table precedes the 39 instructions on the returning path. Of those 39, 32 are register-pair saves and restores. GNAT reports zero additional stack bytes for Dispatch. The table excludes literal pools, alignment and the image header.

## Reproduce

From the keel-spark directory with the [probe tools](../README.md#reproduce-on-apple-silicon) available, run

```sh
./el0/prove.sh
python3 -B run.py tcg --el0 --bench
python3 -B run.py hvf --el0 --bench
python3 -B run.py vz --el0 --bench
```

Use `./el0/build.sh` for just the images. Omit `--bench` for one short run. The short TCG run additionally writes [the exception trace](../build/el0/trace.log). See [the exception path](../build/el0/probe.dis#L39) and [generated dispatcher](../build/el0/probe.dis#L275) in the disassembly.

The benchmark subtracts one-echo boot time from a million-echo boot time in five pairs. Both images run the same rejection and exit tests. Median paired differences on this Mac were 18.39 ms with 9vz, 19.53 ms with QEMU HVF and 382.79 ms with QEMU TCG. Dividing by 999,999 estimates the cost per additional echo including loop and result checks. Host scheduling and launch noise limit precision.

## Boundary for the next experiment

The MMU is off. EL0 and EL1 share physical memory, so run only the built-in test caller. Interrupts are masked. The handler relies on ELR_EL1 and SPSR_EL1 remaining live and SP_EL0 staying attached to the same caller. Before switching to a passive server, save all three per context and check endpoint authority. This probe has no scheduler state or IPC yet.
