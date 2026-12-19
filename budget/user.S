// X1 selects a protected capability. X2 is the expected grant epoch.
// X0 is the amount or destination. X3 supplies a requested scheduling slice.
.section .text.user, "ax"
.global parent, child, grandchild, sibling, replacement, child_busy, grandchild_busy
.macro use_slot slot
    mov x1, #\slot
    svc #0
.endm
.macro allow slot
    use_slot \slot
    cbz x0, bad
.endm
.macro deny slot
    use_slot \slot
    cbnz x0, bad
.endm

parent:
    allow 5                     // counter frequency
    mov x9, #200
    udiv x19, x1, x9            // 5 ms
    mov x0, #-1
    deny 1                      // overdraw
#if TEST == 3
    mov x20, x19                // exhaustion coincides with the interrupt
#else
    lsl x20, x19, #3            // 40 ms
#endif
    mov x0, x20
    allow 1                     // split off child grant
    mov x21, x1
    mov x2, x21
    mov x0, #1                  // child
#if TEST == 4
    lsl x3, x19, #1             // a 10 ms slice leaves room for a 5 ms leaf
#else
    mov x3, x19
#endif
#if TEST == 5
    allow 7                     // auto-recall when this slice ends
#else
    allow 2                     // timer returns here with the runner stopped
paused:
#if TEST == 2
    mov x2, x21
    mov x0, #1
    mov x3, x19
    allow 2                     // resume same PC on the same grant once
resumed:
#endif
    mov x2, x21
    deny 8                      // empty slot
    add x2, x21, #1
    deny 3                      // wrong epoch
    mov x2, x21
    allow 3                     // revoke the entire branch, X1 = actual refund
#endif
revoked:
#if TEST == 3
    cbnz x1, bad
#else
    cbz x1, bad
    cmp x1, x20
    b.hs bad
#endif
    deny 3                      // duplicate cannot mint another refund
    mov x0, #1
    deny 2                      // stopped child
    mov x0, #2
    deny 2                      // stopped descendant
    lsl x0, x19, #1
    allow 1                     // 10 ms new incarnation in a fresh domain
    mov x22, x1
    cmp x22, x21
    b.ls bad
    mov x2, x21
    deny 3                      // old recall after reissue
    mov x0, #4
    deny 2                      // old epoch on fresh recipient
    mov x2, x22
    mov x0, #1
    deny 2                      // guessed new epoch cannot refresh old attachments
    mov x0, #2
    deny 2
    allow 4                     // original independent sibling
after_sibling:
    cmp x1, #0x51
    b.ne bad
    mov x0, #4
    mov x2, x22
    mov x3, x19
    allow 2
after_replacement:
    cmp x1, #0x52
    b.ne bad
    use_slot 6
bad:
    brk #0
    b bad

child:
    deny 3                      // a child cannot recall its own funding group
#if TEST == 1 || TEST == 4 || TEST == 5
    mov x9, #200
    udiv x4, x3, x9
    mov x0, #-1
    deny 1                      // no over-delegation
#if TEST == 1 || TEST == 5
    mov x9, #5
    mul x0, x4, x9              // delegate 25 ms, retain the rest
#else
    mov x0, x4                  // leaf runs to exhaustion
#endif
    use_slot 1
    b bad
#endif
child_busy:
    add x24, x24, #1
    b child_busy

grandchild:
grandchild_busy:
    add x24, x24, #1
    b grandchild_busy

sibling:
    mov x2, #2
    deny 3                      // sibling cannot revoke the replacement
    mov x0, #0x51
    use_slot 1
    b bad

replacement:
    cmp x2, #2
    b.ne bad
    mov x0, #0x52
    use_slot 1
    b bad
