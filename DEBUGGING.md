# Keel debugging design notes

18 December 2026 · Proposal for Cadet

Today an EL0 BRK causes a synchronous exception. The trusted probe saves the frame and parks the CPU on an unexpected syndrome. QEMU's host trace can explain where that happened. There is no in-kernel debugger. A process that can trigger BRK must gain no authority by doing so.

## First make failures observable

1. Start in a disposable VM with host-side exception tracing. Treat anyone controlling the VM as fully trusted with guest memory.
2. After memory isolation, add a bounded kernel-owned fault record per stopped context. Include the context identity and generation, stop sequence, exception class, PC and the outstanding call identity. Keep payloads and unrelated registers private. Avoid heap allocation, blocking output and calls into a failed service on the exception path.
3. Issue a revocable capability for a specific target lifetime. Separate rights to observe stop events, read registers, read memory, suspend, resume and modify state. A Space subscriber gets no implicit debug authority. Use a private authorized endpoint for notifications. A user service can symbolize addresses and render a backtrace.

## The difficult case is a server holding someone else's budget

A trapped server could otherwise strand a client indefinitely. Settle elapsed time at the stop, cancel the pending call exactly once, return the remaining balance to its caller and deliver a failure. Keep the stopped server unschedulable. A debugger uses its own budget. A resumed server must reacquire work through a fresh rendezvous. A stale reply must leave the new call untouched.

First model the race between reply, timeout, stop and debugger disconnect in TLA+. Check single ownership, no budget creation, at most one completion and rejection of stale resume tokens after slot reuse. Specify a supervisor fallback when the debugger disappears.

## Resume is a separate operation

Require the matching target generation and stop sequence. Begin with read-only inspection and termination. Later add validated EL0 resumes with kernel-constructed status bits and validated user PC and stack mappings. Define explicitly whether to retry or step past a deliberate breakpoint. Never accept a raw privileged exception frame from a debugger.

Treat an EL1 fault as a kernel failure. Capture a minimal preallocated crash record if possible, then stop for external inspection. Keep arbitrary kernel memory writes and interactive kernel control out of the production interface.
