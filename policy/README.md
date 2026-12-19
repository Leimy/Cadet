# A scheduling policy in Lua or Fennel

The [guarded supervisor experiment](GUARD.md) adds independent grants and a recovery actor to this baseline.

The four-CPU guest runs a build with two urgent waiters and a competing job. A [C supervisor](supervisor.c) owns dispatch authority in EL0. It observes the ready set and current payer, asks a separate EL0 actor to choose a job, checks whether the answer is admissible and submits it with the observed revision. Keel validates the revision at commit. The first build dispatch is part of the fixture setup.

Choose the policy in [C](service.h), [Lua](choose.lua) or [Fennel](choose.fnl). The latter two run inside the guest's [Lua 5.4.8 VM](worker.c). Fennel 1.5.3 runs on the build host and emits [ordinary Lua](../build/policy/fennel.lua). The build uses the same luac to strip and compile both chunks. Only trusted, build-time bytecode is accepted in this experiment. All six images include the same VM, including the C control.

## What it costs

Four virtual AArch64 CPUs under QEMU HVF on Apple Silicon, 18 December 2026. Each cell is a median across 31 normal boots from the [second run](../build/policy/hvf.log). [Per-boot measurements](../build/policy/hvf.csv) include separate hang scenarios.

| Policy | Local calculation | Request through reply | First initialization | Arena used |
|---|---:|---:|---:|---:|
| C | 1.58 ns | 215.21 ns | 3.92 µs | 0 B |
| Lua | 18.34 ns | 232.22 ns | 14.92 µs | 5,856 B |
| Fennel | 18.19 ns | 232.46 ns | 14.79 µs | 5,872 B |

The [first run](../build/policy/first-hvf.log) measured 216, 231 and 229 ns through reply. The VM added roughly 13–17 ns to an isolated C policy call in these runs. The small difference between Fennel and Lua changed direction. The original in-process C approach avoids this IPC entirely. The direct C loop in the supervisor averaged about 1.2 ns per decision in the second run.

Each boot times 8,192 choices within the actor and 1,024 synchronous request/reply calls across two address spaces. Both cycle through the same 64 inputs. A separate pass compares every answer with C. Each Lua choice includes the protected call and argument conversion. The IPC measurement includes timer programming, accounting and the return to the supervisor. It excludes obtaining a scheduling snapshot and dispatching the selected actor. The clock is the guest virtual counter. Sub-tick values are batch averages. These are synthetic hot-path measurements. They give no worst-case guarantee.

## Who pays and who recovers

This prototype assigns the scheduling domain a separate 250 ms reserve for the entire boot, including measurements. The [port](entry.S) sets an absolute virtual timer deadline. Live calls and IPC samples have a 2 ms ceiling, capped by the remaining reserve. Initialization and the single 8,192-choice batch each have a 100 ms ceiling. Only the trusted supervisor can request those operations. The reserve never refills. These limits exist to exercise the mechanism.

The [SPARK debit](service.adb) takes the minimum of elapsed ticks, grant and remaining reserve. The measured interval starts just before arming the timer and ends at trap entry. Interrupt lateness is recorded separately. The kernel and the trusted C supervisor, including its polling and fallback, remain outside this ledger. The [guarded images](GUARD.md) exercise a bounded supervisor grant and a separate recovery authority. The reserve here is a fixed account for one endpoint. It has no transferable budget handle or replenishment policy.

Every run forces CPU 3 to withdraw between the scheduler's observation and commit. Keel rejects the stale choice. In each hang scenario the next policy call loops forever with the build still outstanding. Timer PPI 27 interrupts the actor without a Lua hook. Keel debits the grant once, retires the endpoint and returns failure. The supervisor observes fresh state, chooses in C and completes the original build. A reply arriving at or after its deadline also fails even if the IRQ has yet to arrive. The 2 ms grant bounds the debit. Actual interrupt latency can extend the stall.

The [checker](check.lua) requires an actual timer IRQ for the hang cases. It checks the stale rejection, fallback count, debit, unchanged client grants during policy work, exact compiler intervals, final answer and both waiting clients' full refunds. Both HVF series passed 186 boots each. [TCG](../build/policy/tcg.log) passed 18 additional boots. Emulated timings are sensitive to tracing and host scheduling.

## Boundaries

- The policy receives a dependency mask and a competing-job flag. The supervisor retains the version and the only usable dispatch path. The actor can reply or fault. The test-only operation selector enables batching and deliberate hangs.
- The [sixth address space](map.ld) has private code, writable data and stack. Only the pinned policy actor can use floating-point and SIMD registers. Another FP actor or migration would require saving or isolating that state.
- Lua has a 64 KiB monotonic arena and no standard Lua libraries. A separate 64 KiB stack and linked code also consume memory. The arena high-water mark stayed fixed after initialization in these tests. A long-lived allocating policy would need reclamation. Newlib OS hooks trap.
- [GNATprove](../build/policy/proof.log) discharged 69 checks including shared page code. The service contracts cover the debit and page permissions. The assembly, C, VM, timer delivery and end-to-end recovery are tested here. The earlier TLA+ and Lean models have separate scopes.

## Reproduce

From keel-spark with the [cross toolchain](../README.md#reproduce-on-apple-silicon), Clang, QEMU and timeout available. The build caches the pinned [Fennel compiler](https://fennel-lang.org/downloads/fennel-1.5.3) and [Lua source](https://www.lua.org/ftp/) under build, verifies their digests and builds the host tools if needed.

```sh
./policy/build.sh
./policy/prove.sh
build/lua/lua-5.4.8/src/lua policy/check.lua tcg 3
build/lua/lua-5.4.8/src/lua policy/check.lua hvf 31
```

Read the generated [service entry](../build/policy/lua.dis#L1061), [timer and reply handling](../build/policy/lua.dis#L1109), [SPARK debit](../build/policy/lua.dis#L1841), [supervisor](../build/policy/lua.dis#L2132) and [worker](../build/policy/lua.dis#L3364).
