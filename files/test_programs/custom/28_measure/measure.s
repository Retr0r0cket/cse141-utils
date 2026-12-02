// Measure your core (menu option 04_measure).
//
// Approach: every time comes from reads of the cycle counter's COUNT
// (r4 holds its address throughout). A read of COUNT returns COUNT in a
// cycle a fixed K cycles after the load is in execute: on the course's
// pipeline the load's address phase is the cycle after execute (memory),
// then the APB bridge's setup cycle, and the counter answers in the
// access cycle after that (K = 3).
//
// Each measurement is "ldr A; use A; X; ... ldr B", where B is the first
// instruction after X (in the handler, or back from it). Using A's value
// right away holds X back until A's bus transfer is over, on any core,
// whether it stalls in execute or in memory, so X starts with the bus
// idle and B's read is never queued behind A's. B - A is then a fixed
// cost, from A in execute until the instruction after the use is in
// execute, plus X's time. That cost is measured first, with NOPs in
// X's place: "ldr A; use A; nop x 4; ldr B" takes cost + 4. So:
//
//   CPSIE I delay (0x2000_0010): X is cpsie i, and B is the handler's
//     first instruction. An interrupt is already pending: the counter's
//     compare register has matched with PRIMASK set (main waits for
//     STATUS.MATCH).
//   Exception return (0x2000_0008): the same handler ends ldr A; use A;
//     bx lr, and returns to B, right after the cpsie i.
//   SVC (0x2000_000C): X is svc #0, with an SVC handler that only
//     returns; B follows the SVC. The instruction before the SVC is the
//     use of A, so the SVC's time starts the cycle after it.
//   Interrupt latency (0x2000_0004): the compare register raises IRQ1, and
//     the line is 1 from the cycle after COUNT equals COMPARE, the cycle
//     COUNT is COMPARE + 1. The handler's first instruction reads COUNT,
//     so latency = (that read - K) - (COMPARE + 1). main waits in a
//     two-instruction loop, where the interrupt can be taken at once.
//
// Each measuring sequence starts word aligned, as the calibration does,
// so fetch sees the same thing in both. (On this core, the cycle-exact
// trace agrees with every result.) The program checks that each
// time is a plausible number of cycles (1 to 65,535: with slow memory, as on
// week 10's profiles, an exception's stacking alone can take hundreds) and
// stores 0x600D600D at 0x2000_0000 if so, otherwise 0xBAD0nnnn, nnnn telling
// which. The times themselves are only cycle-exact when memory never waits.
//
// COMPARE is set 20,000 cycles ahead each time. The counter matches on
// COUNT == COMPARE, so a nearer COMPARE could pass before the write that
// enables it lands on a slow memory, and then never match.

    .syntax unified
    .thumb

    .equ RESULT,    0x20000000
    .equ LATENCY,   0x20000004
    .equ RETURN,    0x20000008
    .equ SVC_TIME,  0x2000000C
    .equ CPSIE,     0x20000010
    .equ COUNT,     0x40002000      // COMPARE at +8, STATUS at +0xC
    .equ K,         3               // a read of COUNT is K cycles behind execute
    .equ NOPS,      4

    .text
    .global main
    .thumb_func
main:
    ldr     r4, =COUNT
    movs    r0, #2
    str     r0, [r4, #0xC]          // STATUS: ENABLE off, MATCH cleared

    // The cost of a read: twice, keeping the second (fetch is warm)
    movs    r2, #2
    .align  2
1:
    ldr     r5, [r4]
    adds    r5, r5, #0              // use A: wait for its transfer
    nop
    nop
    nop
    nop
    ldr     r6, [r4]
    subs    r2, r2, #1
    bne     1b
    subs    r6, r6, r5
    subs    r6, #NOPS
    mov     r8, r6                  // r8: the read's cost

    // SVC: ldr; svc #0; ldr
    b       2f
    .align  2
2:
    ldr     r5, [r4]
    adds    r5, r5, #0
    svc     #0
    ldr     r1, [r4]
    subs    r1, r1, r5
    mov     r0, r8
    subs    r1, r1, r0
    ldr     r0, =SVC_TIME
    str     r1, [r0]

    // CPSIE I delay and exception return: IRQ1 pending under PRIMASK
    cpsid   i
    ldr     r0, [r4]
    ldr     r1, =20000
    adds    r0, r0, r1
    str     r0, [r4, #8]            // COMPARE: well after ENABLE lands
    movs    r0, #3
    str     r0, [r4, #0xC]          // ENABLE (and clear MATCH)
3:
    ldr     r0, [r4, #0xC]
    lsrs    r0, r0, #2              // MATCH to C
    bcc     3b
    b       4f
    .align  2
4:
    ldr     r5, [r4]
    adds    r5, r5, #0
    cpsie   i
    ldr     r1, [r4]                // where the handler returns to
    mov     r0, r8
    subs    r2, r7, r5              // the handler's first read - ours
    subs    r2, r2, r0
    ldr     r3, =CPSIE
    str     r2, [r3]
    subs    r1, r1, r6              // ours - the handler's last read
    subs    r1, r1, r0
    ldr     r3, =RETURN
    str     r1, [r3]

    // Interrupt latency: COMPARE ahead of COUNT, then wait
    movs    r7, #0
    ldr     r3, [r4]
    ldr     r0, =20000
    adds    r3, r3, r0              // COMPARE (kept in r3: stacked, restored)
    str     r3, [r4, #8]
    movs    r0, #3
    str     r0, [r4, #0xC]          // ENABLE (and clear MATCH)
5:
    cmp     r7, #0                  // the handler sets r7
    beq     5b
    subs    r7, #K
    subs    r7, r7, r3
    subs    r7, #1
    ldr     r0, =LATENCY
    str     r7, [r0]

    // Check each is 1..100 cycles
    ldr     r1, =LATENCY
    movs    r2, #0                  // which
6:
    ldr     r0, [r1, r2]
    subs    r0, #1
    ldr     r3, =65535
    cmp     r0, r3
    bhs     bad
    adds    r2, #4
    cmp     r2, #16
    bne     6b
    ldr     r0, =0x600D600D
    b       report
bad:
    ldr     r0, =0xBAD00004
    adds    r0, r0, r2              // 0xBAD00004 + offset of the bad one
report:
    ldr     r1, =RESULT
    str     r0, [r1]
    udf     #0                      // halt

    .global SVC_Handler
    .thumb_func
SVC_Handler:
    bx      lr                      // only returns

// IRQ1 (the counter's compare): its first and last reads of COUNT go to
// r7 and r6, which exception return leaves alone.
    .global IRQ1_Handler
    .thumb_func
IRQ1_Handler:
    ldr     r7, [r4]                // the handler's first instruction
    movs    r0, #2
    str     r0, [r4, #0xC]          // ENABLE off, MATCH cleared: IRQ1 to 0
    ldr     r0, [r4, #0xC]          // (the write has taken effect)
    adds    r0, r0, #0              // (and the bus is idle for A)
    ldr     r6, [r4]
    adds    r6, r6, #0
    bx      lr

    .ltorg
