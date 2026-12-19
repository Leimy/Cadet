# Keel.Step · Return a Context or update it in place?

GNAT 16.1.0, AArch64, 18 December 2026. Both builds use the same optimization flags, including `-O2 -mgeneral-regs-only -fpie`. The original function remains the reference. The [procedure](keel-in_place.adb) has a [postcondition](keel-in_place.ads) that checks the entire result against the function on entry state. GNATprove discharged 17 checks, including this equality for every well-typed input. As before, callers serialize updates to a context.

## Reading the generated code

1. Compare [the function](../build/probe.dis#L51) with [the procedure](../build/inout/probe.dis#L51). The function reads from x0 and writes two 16-byte pairs to the result at x8. The procedure starts with the CPU comparison. A wrong-CPU request now returns without storing anything.
2. Compare [the original caller](../build/probe.dis#L113) with [the new caller](../build/inout/probe.dis#L107). Between the first and second calls the original copies the 32-byte result back to the local context. The procedure reuses that local context directly.
3. The [budget charge](../build/inout/probe.dis#L68) keeps the same branchless minimum and subtraction, with the load and store now using the same base register.

| Measurement | Return value | In place |
| --- | ---: | ---: |
| Step | 176 B | 160 B |
| Exercise | 536 B | 376 B |
| Exercise stack frame | 96 B | 64 B |
| Code and read-only data | 929 B | 746 B |
| Apple Virtualization via 9vz | 259.94 ms | 73.64 ms |
| QEMU HVF | 257.45 ms | 72.53 ms |

Times are median differences between a 10,000,000-exercise boot and a one-exercise boot over six pairs per variant, alternating variant order. One exercise runs nine dependent transitions on the same record. This emphasizes copy costs. It measures no context switches, kernel entries or real IPC. Different compiler options, especially inlining, can change the result. [Ada 2022 §6.2](https://www.adaic.org/resources/add_content/standards/22aarm/html/AA-6-2.html) leaves the passing mechanism for this ordinary record up to the compiler.

## Reproduce from the parent directory

Follow the [tool setup](../README.md) first. The build derives the alternate exercise from the saved baseline in a separate build directory. The two variants share the same entry code. The procedure's proof references the pure function, but its guest image does not link the reference object.

```sh
./compare.sh --prove
python3 -B time_steps.py hvf
python3 -B time_steps.py vz
```
