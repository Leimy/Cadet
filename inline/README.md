# Inlining Keel.Step on AArch64

18 December 2026. GNAT 16.1, one virtual CPU. The experiment keeps the existing Keel sources unchanged. In build copies, it adds the Ada `Inline` aspect to the selected declaration and enables GNAT's [cross-unit inlining](https://gcc.gnu.org/onlinedocs/gcc-16.1.0/gnat_ugn.pdf#page=156) with `-gnatn`. Both builds use `-O2`, general registers only, and separate compilation without LTO.

## Fixed inputs

GNAT reported inlining all nine calls in [the original exercise](../src/exercise.adb) for each form. The two inlined images were byte-identical. [The complete caller](../build/inline/fixed/value-inline/probe.dis#L51) is one four-byte instruction, `ret`. The return register x0 already holds the incoming payload. The compiler eliminated the entire transition sequence and all three checks, leaving only the surrounding assembly loop, call and return to time.

| Fixed case | 9vz ms | QEMU HVF ms |
| --- | ---: | ---: |
| Return value | 245.96 | 245.64 |
| In out | 71.12 | 69.40 |
| Return value, inline | 4.42 | 4.51 |
| In out, inline | 4.22 | 4.51 |

The regular fixed images match the earlier builds byte for byte. GNATprove discharged 14 checks on the fixed inline function build and 17 on the fixed inline procedure build, including equivalence to the original source function. This proves source properties under the existing assumptions. It does not validate generated code.

## Runtime inputs

[An assembly table](events.S) supplies the same nine events to [a loop](exercise.adb) using x1. The table contents are unknown to GNAT. The same three checkpoints test the state after events 6, 7 and 9. In a negative control, changing just the first charge in the images from 125 to 126 prevented the success shutdown in all four cases under HVF. The loop and assembly are test fixtures outside the proof.

| Runtime case | 9vz ms | QEMU HVF ms | Step + Exercise code | Exercise stack |
| --- | ---: | ---: | ---: | ---: |
| [Return value](../build/inline/trace/value-plain/probe.dis#L100) | 282.78 | 283.02 | 176 + 284 B | 112 B |
| [In out](../build/inline/trace/inout-plain/probe.dis#L95) | 101.49 | 103.53 | 160 + 252 B | 80 B |
| [Return value, inline](../build/inline/trace/value-inline/probe.dis#L53) | 69.17 | 70.52 | 440 B | 32 B |
| [In out, inline](../build/inline/trace/inout-inline/probe.dis#L53) | 74.11 | 72.83 | 404 B | 0 B |

Code sizes sum symbol sizes without alignment gaps. Both inlined loops have no calls or separate Step symbol. The function build still uses the stack for part of the final comparison. The procedure keeps its state in registers. Its ticket bound is visible at 0x400800d8. See [GNAT's type layout](../build/inline/fixed/value-inline/layout.txt#L13) for the 63-bit value size and 64-bit object size.

Each timing is the median of six paired differences between 10,000,000 exercises and one exercise, after a warm-up. Variant order reverses on alternate rounds. [9vz samples](../build/inline/vz.csv) and [HVF samples](../build/inline/hvf.csv) include launch variability. Both inline timing ranges overlap on each engine. Compare within a table. The runtime loop adds decoding and control flow, and repeatedly sees the same predictable inputs. Neither test includes a syscall or context switch.

## Reproduce

From the parent directory with the [tools configured](../README.md), run the following. Inspect each variant's `probe.dis`, `layout.txt`, `exercise.su` and `optimization.txt` under `build/inline/{fixed,trace}/`.

```sh
./inline/build.sh
python3 -B inline/bench.py hvf
python3 -B inline/bench.py vz
```
