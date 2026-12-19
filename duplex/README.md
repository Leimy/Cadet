# Two CPUs race cancellation against reply

The client runs on CPU 0. Its synchronous call blocks, so a separate EL0 continuation in the client's address space exercises cancellation. A persistent server in a different address space replies on CPU 1. Each CPU owns its own saved context, EL1 stack and scheduling state. No global kernel lock is acquired.

**One atomic update chooses the outcome. One owner settles the money.** If the reply wins, a later cancellation fails even if the caller has yet to receive the result. If cancellation wins, the result is discarded. Both paths need the server's final charge. CPU 0 waits for that report before waking the client in this experiment.

## Minimal protocol

1. CPU 0 reserves the grant in the caller's account, blocks the caller and publishes the request. The call cell is a generation and a two-bit tag. Reuse increments the 62-bit generation. Retire the cell before wrap.
2. CPU 1 admits the next generation in its local scheduler, arms its timer and resumes the server. The server returns a payload and ticket through a reply-and-receive syscall. CPU 1 stops its timer and freezes the cost before attempting the reply.
3. Both kernels may try to change exactly the same pending word. The server proposes replied and the client callback proposes canceled. The first conditional store to succeed is the decision point. A stale generation or terminal tag fails the comparison. The [AArch64 operation](entry.S#L21) uses LDAXR and STLXR with retry on lost exclusivity.
4. CPU 1 always publishes the generation, final cost and reply information in its return mailbox. CPU 0 acquire-reads the matching publication. CPU 1 never writes the caller's account or wakes the caller.
5. CPU 0 accepts a report only for the current outstanding reservation and a valid terminal decision. It adds the cost to spent, credits the difference to available, clears held credit and wakes the caller once. A canceled wake carries no result. Neither an old report during a new call nor a duplicate report after settlement can change the balance.

The accounting invariant is `available + held + spent = initial`. The wake count equals the generation when idle and trails it by one during a loan. The [SPARK contracts](receipt.ads) and [implementation](receipt.adb) express these rules independently of the machine port.

The only contested decision is the per-call word. The request and return mailboxes each have a single writer. Release stores publish fields before a peer can acquire their generation. The fixture reuses one call cell only after collection. Its two CPUs use opposite halves of the 16 KiB kernel stack and independent EL0 frames. CPU 1 runs one bound server, resumes its saved continuation on each call and validates its persistent stack and register state.

## How the race is exercised

The [client](user.S#L10) first tests activation, then issues a sequence of calls. The [server](user.S#L73) computes a generation-dependent reply. To place the contenders at precisely the reply boundary, the test port aligns their attempts after the server enters EL1. For unforced trials both CPUs aim at the same counter deadline. The deadline does not determine the winner.

| Generation modulo 8 | Test schedule |
|---|---|
| 1, 5 | CPU 0 commits cancellation before CPU 1 attempts to reply |
| 2 | CPU 1 commits the reply, then delays its report until cancellation has lost |
| 6 | CPU 1 commits and publishes the report before CPU 0 attempts cancellation |
| 0, 3, 4, 7 | Both contenders race without a prescribed winner |

The [port](entry.S#L75) checks one successful store per generation. The [dispatcher](duplex.adb) deliberately attempts collection with the previous generation and repeats the real report after settlement. The client independently checks each generation, outcome and payload. The [host checker](check.py) validates all counts, the account identity and the [eight-call exception trace](../build/duplex/trace.log).

## Results

The two stress runs used 4,096 calls per boot. Counts exclude separate eight-call smoke tests.

| Backend | Boots | Calls | Unforced cancel wins | Unforced reply wins | Exclusive retries |
|---|---:|---:|---:|---:|---:|
| [QEMU TCG](../build/duplex/tcg.log) | 8 | 32,768 | 8,123 | 8,261 | 2 |
| [Apple HVF](../build/duplex/hvf.log) | 16 | 65,536 | 13,418 | 19,350 | 32,236 |

Across 98,304 calls the guest observed one winner and one wake per generation. Every stale report and duplicate was rejected. Exclusive retries count failed conditional stores on both CPUs. The differing outcome proportions depend on the host and scheduling. They are not fairness guarantees.

[GNATprove](../build/duplex/proof.log) discharged 119 checks. It covers the SPARK state transitions and accounting, including disjoint owner and server state. The [TLA+ model](model/Duplex.tla) explores 26 states across two generations under weak fairness, including cancellation before the server stops. [Fault checks](../build/duplex/tlc.log) detect overwriting a winning outcome, premature refund, double collection and accepting an old generation. The model assumes atomic arbitration and coherent publication. Neither the model nor GNATprove proves the assembly or hardware memory ordering.

## Limits

This is a two-CPU protocol experiment. Each local dispatcher has a fixed set of continuations. There is one call in flight, one designated server and no migration. Both CPUs poll mailboxes and the test imposes a rendezvous at the decision point. A stalled peer can stall this call. The retry loop has no fixed instruction bound. A production kernel needs runnable queues, notifications and peer-failure handling. A server timer overrun fails this fixture. The [earlier remote-stop guest](../quorum/README.md) exercises interruption of a server that keeps running. This guest isolates the narrower race once the server reaches its reply syscall.

For how the server starts, see [actor activation](ACTORS.md).

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./duplex/prove.sh
./duplex/model/check.sh
python3 duplex/check.py tcg --runs 8
python3 duplex/check.py hvf --runs 16
```

For just the images, run `./duplex/build.sh`. Inspect the generated [atomic decision](../build/duplex/trace.dis#L697), [server dispatch](../build/duplex/trace.dis#L868), [server trap](../build/duplex/trace.dis#L915) and [account settlement](../build/duplex/trace.dis#L1323).
