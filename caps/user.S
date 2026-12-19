// This is a functional test only. Timing uses the unchanged IPC user program.
.section .text.user, "ax"
.global client, server, rounds, guessed, empty, attached, accepted, revoked, independent
.type client, %function
client:
    mov x8, #1
    mov x1, #GRANT_SLOT         // server's numeric slot has no force here
    svc #0
guessed:
    cbnz x1, failed_test
#if GRANT_SLOT == RECEIVE_SLOT
    mov x1, #0                  // the guessed selector already tested the empty slot
#else
    mov x1, #RECEIVE_SLOT
#endif
    svc #0
empty:
    cbnz x1, failed_test
    mov x1, #1                  // original grant
    mov x2, #RECEIVE_SLOT       // reserve a local empty slot
    svc #0
attached:
    cmp x1, #1
    b.ne failed_test
    cmp x0, #GRANT_SLOT         // payload is the sender's number, just data
    b.ne failed_test
    mov x1, #RECEIVE_SLOT
    svc #0
accepted:
    cmp x1, #2
    b.ne failed_test
    mov x1, #RECEIVE_SLOT       // revoked at the second reply
    svc #0
revoked:
    cbnz x1, failed_test
    cbnz x0, failed_test
    mov x1, #1                  // same endpoint, independent grant
    svc #0
independent:
    cmp x1, #3
    b.ne failed_test
    mov x0, #0xcafe
    svc #1
failed_test:
    brk #0
    b failed_test
.size client, .-client

.global replay, revoke_reply, occupied, guessed_group, wrong_right, last_reply
.type server, %function
server:
    mov x8, #2
    mov x2, #GRANT_SLOT
    mov x1, #0                  // rejected ticket must leave the destination empty
    svc #2
replay:
    cbnz x1, failed_test
    mov x1, #1
    mov x0, #GRANT_SLOT
    svc #2                      // reply with a call-only attachment
revoke_reply:
    cmp x1, #2
    b.ne failed_test
    // Try a second grant into the same occupied slot. The two-slot client
    // is now full. A rejection must leave this ticket usable for a reply.
    mov x2, #GRANT_SLOT
    svc #2
occupied:
    cbnz x1, failed_test
    mov x1, #2
    mov x2, #2                  // a group number alone carries no authority
    svc #3
guessed_group:
    cbnz x1, failed_test
    mov x1, #2
#if GRANT_SLOT == 2
    mov x2, #0                  // the group guess already tested grant rights
#else
    mov x2, #GRANT_SLOT         // delegation does not imply revocation
#endif
    svc #3
wrong_right:
    cbnz x1, failed_test
    mov x1, #2
    mov x2, #CONTROL_SLOT       // boot-granted revoker for group 2
    svc #3
last_reply:
    cmp x1, #3
    b.ne failed_test
    svc #0
    b failed_test
.size server, .-server
.balign 8
rounds:
    .quad 3
