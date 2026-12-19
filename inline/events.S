// One control word (CPU in bits 8..15, operation in bits 0..1)
// followed by the argument. Matches src/exercise.adb with start.S's payload.
.section .rodata.events, "a"
.balign 8
.global events
events:
    .quad 0, 0x7ff800000000cafe     // Call
    .quad 1, 125                    // Charge
    .quad 3, 1                      // Cancel
    .quad 0, 0x7ff800000000cafe     // Call
    .quad 2, 1                      // Stale reply
    .quad 0x102, 2                  // Wrong CPU
    .quad 2, 2                      // Reply
    .quad 1, -1                     // Exhaust budget
    .quad 0, 0                      // Refused call
.size events, . - events
