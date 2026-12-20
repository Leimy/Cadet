# Can a formula run out of time without stopping its writer?

Yes. A shop changes its rate from 6 to 8. The rate is already committed when Keel interrupts the worker calculating 7 × 8. The writer can make another edit, and an observer can see that the total is pending. A separate sponsor decides when to supply more time.

The [hosted example](../spaces/SPACES.md) saves this Fennel function in a Space.

```fennel
(fn [s] (* (s.get :units) (s.get :rate)))
```

The [export script](export.fnl) creates a disposable Space, saves the function, compacts, forks and reads back the source and two inputs. The build compiles that source into the image. A pinned EL0 [Lua worker](worker.c) executes it in the four-CPU guest. The guest has a small in-memory view of these records. Its rate version starts at 1, independently of the host journal.

## Who does what?

| CPU | Role | What the check requires |
|---|---|---|
| 0 | Scheduler and formula worker | Start with 42. On a new rate, run the worker against that input version. Park on virtual timer IRQ 27 and resume at the interrupted instruction. |
| 1 | Writer | Publish 8 and receive version 2 immediately. Continue updating a separate note counter. Complete a write while the formula is parked. In the second scenario also change the rate to 9. |
| 2 | Billing sponsor | Offer a 2 ms grant. After the writer and observer confirm progress during the pause, supply a new 100 ms grant. |
| 3 | Observer | Receive and acknowledge a pending result at zero credit, then read back the final value and version. |

The [actors](actors.c) use separate address spaces. The writer publishes a rate and version together. The formula runs independently. The test deliberately makes **refueling depend on writer progress**. If the writer had to wait for the total, this test would deadlock. The sponsor also waits for the observer to see the pending state.

### What if the price changes again?

| Scenario | Rate while parked | What happens to 56? | Observer receives |
|---|---|---|---|
| `resume` | 8 | The saved version still matches. Publish it. | 56 at version 2 |
| `stale` | 9 | Reject the old result. Run again with 9 on the remaining credit. | 63 at version 3 |

The [dispatcher](dispatch.c) compares the input version before publishing. In this fixture the writer finishes its scheduled edits before refueling. Only the rate changes. Units and the formula are fixed for a boot. A general Space would need to validate every tracked input atomically with publication.

## Who pays?

The [billing adapter](../kernel/fuel.adb) uses Keel's existing [Credit book](../budget/credit.adb). Only CPU 0 updates the book. CPU 2 supplies two fixed deposits authorized by this experiment. Each deposit opens a grant with a distinct epoch. The first grant exhausts the entire initial balance. Keel closes it, keeping the VM frame intact. The second deposit arrives only after the pause. The worker resumes without reloading the function or repeating its first read.

Keel arms the AArch64 virtual timer before dispatch. The interval ends at trap entry. The ledger charges at most the grant, and the report separates late interrupt delivery from the debit. Time parked between grants is outside both intervals. The final refund returns unused credit. VM setup, the initial 42, controller work and the writer's own operations are outside this formula account.

Multiplying two integers normally finishes too quickly to force an interrupt. **For this test only**, the first recomputation spends 20 ms of virtual-counter time inside the rate lookup. That interval includes any parked time. The real timer interrupts the running Lua call without an instruction hook. The [checker](check.lua) looks up the saved program counter in the guest disassembly, checks that it lies inside the lookup and equals the resume address, and checks the number of invocations, ordering and tick balances. A late reply or an unexpected second exhaustion fails the test.

## Reproduce

From Keel with the [cross toolchain](../README.md#reproduce-on-apple-silicon), QEMU, Clang and `timeout` available, run

```sh
./formula/build.sh
build/lua/lua-5.4.8/src/lua formula/check.lua tcg 3
build/lua/lua-5.4.8/src/lua formula/check.lua hvf 3
```

The last command uses Apple hardware acceleration. Each repetition boots both images. Inspect `build/formula/total.fnl`, the compiled `total.lua`, and the raw UART reports in `build/formula/*-tcg.out` or `*-hvf.out`. The build uses a fresh Space and leaves your saved collection alone.

On 19 December 2026, 30 repetitions per accelerator passed, 120 boots in total. In one HVF run at 24 MHz the first grant supplied 48,000 ticks. The interrupt arrived two ticks late. The second grant supplied 2,400,000 ticks, of which the worker spent 431,991 and returned 1,968,009. These are observations from a timing fixture, not a benchmark for multiplication.

## Boundary with the REPL

The two timer fixtures above transfer the function at build time. The [live bridge](LIVE.md) uses a third image. From the REPL, send a new function and fork inputs to the same guest across multiple requests. Collect the result into the fork's journal. Hosted `cadet.fund` still counts Lua instructions and runs synchronously. The live bridge uses one explicit timer grant per submission. Only the two timer fixtures exercise resumption at the interrupted instruction.
