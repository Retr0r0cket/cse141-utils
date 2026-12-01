@ MULS and exceptions (week 9):
@
@   1. An SVC whose handler multiplies the stacked r0 and r1 (each loaded
@      just ahead of its MUL), squares that with a MUL just behind, and then
@      clears r0-r3 and sets Z with a MUL of its own. The instruction the SVC
@      returns to is a MULS on r0 and r1, which the return has just restored:
@      a MUL right after an exception return. C and V (both 1 before the SVC)
@      must be kept through the SVC and the MUL, and N and Z must be the MUL's.
@   2. IRQ0 and IRQ2 raised around a chain of MULs (mulExceptions.irqs):
@        - while an independent MUL is in execute (raised at the instruction
@          before it: m1);
@        - the cycle after a MUL is in execute (m2);
@        - while a MUL waits for its Rdm, made just ahead (m3);
@        - a cycle later than that (m4);
@        - right after m5, whose result m6 squares: m6 runs right after the
@          return, on a register a MUL wrote before the exception;
@        - at a MUL in a counted loop, its 3rd time, held for 3 cycles (lm);
@        - at a MUL with a dependent MUL behind it, held for 4 cycles (m7).
@      Every MUL in main changes its Rdm, so a MUL that ran twice, or not at
@      all, or whose result the entry stacked stale, shows up in the final
@      registers. Both handlers multiply too (an accumulator in SRAM,
@      acc = (3 * acc + 1)^2, from a load just ahead), set Z and N with a MUL,
@      and clear r0-r3 and r12, which the returns must restore.
@
@ The flag-neutral ADDs in main (ADD r5, r8) must each run once. Results,
@ from 0x20000000: the pass word (0x600d600d) if main's flag checks all
@ passed, the SVC handler's (A * B)^2 (0x04), main's A * B after the SVC
@ (0x08), the ADDs' count (0x0c), IRQ0's and IRQ2's runs (0x10, 0x14), the
@ handlers' accumulator (0x18), and r0-r3 at the end of 2 (0x1c-0x28).
@ mulExceptions.results.dmem checks those words (tools/testing/generate/generate_programs.py custom
@ works them out). Where an interrupt lands depends on timing, but nothing
@ here does, so it passes with any memory waits.

    .syntax unified
    .thumb

    movs  r4, #32
    lsls  r4, r4, #24       @ r4 = 0x20000000
    movs  r0, #0
    str   r0, [r4, #0]
    str   r0, [r4, #0x10]   @ IRQ0's runs
    str   r0, [r4, #0x14]   @ IRQ2's runs
    movs  r0, #1
    str   r0, [r4, #0x18]   @ the handlers' accumulator
    movs  r5, #0
    movs  r1, #1
    mov   r8, r1            @ r8 = 1: ADD r5, r8 counts, flags kept
    movs  r6, #0            @ main's failed checks

@ 1. SVC, and a MUL right after its return
    ldr   r0, =0x12345678   @ A
    ldr   r1, =0x9abcdef1   @ B
    movs  r3, #1
    lsls  r3, r3, #31
    adds  r3, r3, r3        @ Z = 1, C = 1, V = 1, N = 0
    svc   #1
svc_ret:
    muls  r0, r1, r0        @ A * B = 0x366176f8: N = 0, Z = 0; C, V kept
    add   r5, r8
    bcc   bad1
    bvc   bad1
    bmi   bad1
    beq   bad1
    str   r0, [r4, #0x08]
    ldr   r2, =0x9abcdef1
    cmp   r1, r2            @ r1 restored by the return
    beq   ok1
bad1:
    adds  r6, #1
ok1:

@ 2. Interrupts around a chain of MULs
    ldr   r0, =0x00010001
    ldr   r1, =0x9abcdef1
    ldr   r2, =0x12345678
    movs  r3, #3
    movs  r7, #1
    lsls  r7, r7, #31
    adds  r7, r7, r7        @ C = 1, V = 1 (Z = 1, N = 0)
pre_m1:
    add   r5, r8            @ IRQ0 raised here: high while m1 is in execute
m1:
    muls  r0, r1, r0        @ r0 = 0x10001 * B
m2:
    muls  r1, r2, r1        @ r1 = A * B; IRQ2 raised here
    add   r5, r8
pre_m3:
    add   r3, r8            @ r3 = 4; IRQ0 raised here
m3:
    muls  r3, r0, r3        @ waits for r3
    add   r5, r8
pre_m4:
    add   r3, r8            @ IRQ2 raised here, a cycle late
m4:
    muls  r2, r3, r2
m5:
    muls  r0, r1, r0        @ IRQ0 raised here: taken after it
m6:
    muls  r0, r0, r0        @ m5's result, right after the return
    add   r5, r8
    bcc   bad2              @ C and V kept by every MUL and every return
    bvc   bad2
    b     ok2
bad2:
    adds  r6, #1
ok2:
    movs  r7, #4
loop2:
lm:
    muls  r1, r3, r1        @ IRQ2 raised here the 3rd time, for 3 cycles
    subs  r7, #1
    bne   loop2
    add   r5, r8
m7:
    muls  r2, r0, r2        @ IRQ0 raised here, for 4 cycles
m8:
    muls  r2, r2, r2
    add   r5, r8
    str   r0, [r4, #0x1c]
    str   r1, [r4, #0x20]
    str   r2, [r4, #0x24]
    str   r3, [r4, #0x28]

    str   r5, [r4, #0x0c]
    cmp   r6, #0
    bne   fail
    ldr   r0, =0x600d600d
    str   r0, [r4, #0]
fail:
    udf   #0                @ halt

    .global SVC_Handler
    .thumb_func
SVC_Handler:
    ldr   r0, [sp, #0]      @ the stacked r0: A
    ldr   r1, [sp, #4]      @ the stacked r1: B
    muls  r1, r0, r1        @ A * B, r1 loaded just ahead
    muls  r1, r1, r1        @ (A * B)^2, a MUL just ahead
    str   r1, [r4, #0x04]
    movs  r0, #0
    movs  r2, #0
    movs  r3, #0
    muls  r0, r1, r0        @ Z = 1 here; the return restores the flags
    movs  r1, #0
    bx    lr

    .global IRQ0_Handler
    .thumb_func
IRQ0_Handler:
    push  {lr}
    ldr   r0, [r4, #0x10]
    adds  r0, #1
    str   r0, [r4, #0x10]
    b     irq_mul

    .global IRQ2_Handler
    .thumb_func
IRQ2_Handler:
    push  {lr}
    ldr   r0, [r4, #0x14]
    adds  r0, #1
    str   r0, [r4, #0x14]
irq_mul:
    movs  r2, #3
    ldr   r1, [r4, #0x18]
    muls  r1, r2, r1        @ 3 * acc, acc loaded just ahead
    adds  r1, #1
    muls  r1, r1, r1        @ (3 * acc + 1)^2
    str   r1, [r4, #0x18]
    movs  r0, #1
    lsls  r0, r0, #31
    muls  r0, r0, r0        @ 0: Z = 1 here
    ldr   r3, =0x80000001
    muls  r3, r3, r3        @ 1: Z = 0
    movs  r2, #0
    mov   r12, r2
    movs  r0, #0
    movs  r1, #0
    movs  r3, #0
    pop   {pc}

    .ltorg
