@ DSB, DMB and ISB inside exception handlers (week 9), and around the
@ exception entries and returns:
@
@   1. SVC #1, with a DSB right before it and a DMB right after the return.
@      Its handler stores, DMB, loads the word back and adds to it, DSB,
@      stores that, ISB, and returns by BX LR with a DSB and an ISB right
@      before it.
@   2. IRQ0 (barriersInHandlers.irqs: when the wait loop's DMB is in
@      execute the 3rd time), taken in a loop of barriers and hints. Its
@      handler pushes LR, does an LED store, DSB, an LED load used at once,
@      ISB, and returns by POP {pc} with a DMB right before it.
@   3. A UDF #1 (a HardFault), with an ISB right after the return. Its
@      handler logs the stacked return address, steps past it with an ISB
@      between the load and the store, and returns with a DSB before BX LR.
@
@ Each handler stores what it worked out, and main checks its registers
@ and flags are back. Results, from 0x20000000: the pass word (0x600d600d)
@ if main's checks all passed, then SVC's two words (0x04, 0x08), IRQ0's
@ run count and LED value (0x0c, 0x10), the HardFault's run count and
@ stacked address (0x14, 0x18), and main's r5 (0x1c), counted by flag-
@ neutral ADDs that must each run once. barriersInHandlers.results.dmem
@ checks those words.

    .syntax unified
    .thumb

    movs  r4, #32
    lsls  r4, r4, #24       @ r4 = 0x20000000
    movs  r0, #0
    str   r0, [r4, #0]
    str   r0, [r4, #0x0c]   @ IRQ0's runs
    str   r0, [r4, #0x14]   @ HardFault's runs
    movs  r5, #0
    movs  r1, #1
    mov   r8, r1            @ r8 = 1: ADD r5, r8 counts, flags kept
    movs  r6, #0            @ main's failed checks

@ 1. SVC
    movs  r0, #0x5a         @ registers the SVC must keep
    movs  r3, #0xa5
    cmp   r0, r3            @ flags: N = 1, C = 0 (0x5a - 0xa5)
    dsb
    svc   #1
    dmb
    add   r5, r8
    bpl   bad1              @ N still 1
    bcs   bad1              @ C still 0
    cmp   r0, #0x5a
    bne   bad1
    cmp   r3, #0xa5
    beq   ok1
bad1:
    adds  r6, #1
ok1:

@ 2. IRQ0, in a loop of barriers and hints
    movs  r7, #200
loop2:
    yield
dmb_irq0:
    dmb
    isb
    wfi
    dsb
    ldr   r0, [r4, #0x0c]
    cmp   r0, #0
    bne   woke2
    subs  r7, #1
    bne   loop2
    adds  r6, #1            @ never woke
woke2:
    add   r5, r8

@ 3. A HardFault
    movs  r2, #0x77
    cmp   r2, r2            @ Z = 1, C = 1
udf_1:
    udf   #1
    isb
    add   r5, r8
    bne   bad3              @ Z still 1
    bcc   bad3              @ C still 1
    cmp   r2, #0x77
    beq   ok3
bad3:
    adds  r6, #1
ok3:

    str   r5, [r4, #0x1c]
    cmp   r6, #0
    bne   fail
    ldr   r0, =0x600d600d
    str   r0, [r4, #0]
fail:
    udf   #0                @ halt

    .global SVC_Handler
    .thumb_func
SVC_Handler:
    movs  r1, #0x31
    str   r1, [r4, #0x04]
    dmb
    ldr   r2, [r4, #0x04]   @ 0x31
    adds  r2, #0x10
    dsb
    str   r2, [r4, #0x08]   @ 0x41
    isb
    ldr   r1, [r4, #0x08]
    adds  r1, r1, r2        @ 0x82: a load after an ISB, used at once
    str   r1, [r4, #0x04]
    dsb
    isb
    bx    lr

    .global IRQ0_Handler
    .thumb_func
IRQ0_Handler:
    push  {lr}
    ldr   r0, [r4, #0x0c]
    adds  r0, #1
    str   r0, [r4, #0x0c]   @ count it
    ldr   r2, =0x40001000   @ the LEDs
    movs  r1, #0x2b
    str   r1, [r2, #0]
    dsb
    ldr   r3, [r2, #0]      @ 0x2b, after the APB wait
    adds  r3, #0x10
    isb
    str   r3, [r4, #0x10]   @ 0x3b
    movs  r1, #0
    str   r1, [r2, #0]      @ LEDs off
    dmb
    pop   {pc}

    .global HardFault_Handler
    .thumb_func
HardFault_Handler:
    ldr   r0, [r4, #0x14]
    adds  r0, #1
    str   r0, [r4, #0x14]   @ count it
    ldr   r1, [sp, #24]     @ the stacked return address: the UDF
    str   r1, [r4, #0x18]
    adds  r1, #2
    isb
    str   r1, [sp, #24]     @ return past it
    dsb
    bx    lr

    .ltorg
