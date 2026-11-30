@ Interrupts raised right at a hint or a barrier (week 9). irqAtHints.irqs
@ raises IRQ0 or IRQ2 the cycle after each of these is in execute (or 1 or
@ 2 cycles later, as the instructions after it arrive):
@
@    1-4  WFI (at it, and 1 and 2 cycles after; and at the instruction
@         just before it)
@    5-9  WFE, SEV, YIELD, NOP, an unallocated hint (0xbf70)
@  10-14  DMB, DSB, and ISB (at it, and 1 and 2 cycles after)
@     15  a WFI that's the target of a taken branch
@     16  IRQ0 and IRQ2 at once, at a WFI: both handlers run, IRQ0 first
@     17  CPSID I; WFI; ...: IRQ0 at the WFI stays pending (no handler
@         runs while PRIMASK is set: checked), and is taken after CPSIE I
@         and an ISB (the usual way to sleep with interrupts masked)
@
@ Each case is ADD; the hint or barrier; ADD; then a wait for the
@ handler. The ADDs (flag-neutral, into r5) must each run once, wherever
@ the interrupt lands and whichever instruction it returns to. The
@ handlers count their runs: all of them at 0x20000004, IRQ0's at 0x08,
@ IRQ2's at 0x0c (18 in all, 9 each). Main stores r5 (0x10: 34), the
@ runs it saw in case 17 while masked (0x14: 17, so none new), and the
@ waits that timed out (0x18: 0), then the pass word 0x600d600d at
@ 0x20000000 if all are right.
@ None of it depends on timing: irqAtHints.results.dmem checks them.

    .syntax unified
    .thumb

    movs  r4, #32
    lsls  r4, r4, #24       @ r4 = 0x20000000
    movs  r0, #0
    str   r0, [r4, #0]
    str   r0, [r4, #4]      @ every run
    str   r0, [r4, #8]      @ IRQ0's
    str   r0, [r4, #12]     @ IRQ2's
    movs  r5, #0
    movs  r6, #0            @ waits that timed out
    movs  r1, #1
    mov   r8, r1            @ r8 = 1: ADD r5, r8 counts, flags kept

    add   r5, r8
h01: wfi                    @ 1: at the WFI
    add   r5, r8
    movs  r0, #1
    bl    wait
before02:
    add   r5, r8            @ 2: at the instruction before the WFI
    wfi
    add   r5, r8
    movs  r0, #2
    bl    wait
    add   r5, r8
h03: wfi                    @ 3: one cycle after the WFI
    add   r5, r8
    movs  r0, #3
    bl    wait
    add   r5, r8
h04: wfi                    @ 4: two cycles after
    add   r5, r8
    movs  r0, #4
    bl    wait
    add   r5, r8
h05: wfe                    @ 5
    add   r5, r8
    movs  r0, #5
    bl    wait
    add   r5, r8
h06: sev                    @ 6
    add   r5, r8
    movs  r0, #6
    bl    wait
    add   r5, r8
h07: yield                  @ 7
    add   r5, r8
    movs  r0, #7
    bl    wait
    add   r5, r8
h08: .inst.n 0xbf00         @ 8: NOP (the hint; `nop` here would be MOV r8, r8)
    add   r5, r8
    movs  r0, #8
    bl    wait
    add   r5, r8
h09: .inst.n 0xbf70         @ 9: an unallocated hint
    add   r5, r8
    movs  r0, #9
    bl    wait
    add   r5, r8
h10: dmb                    @ 10
    add   r5, r8
    movs  r0, #10
    bl    wait
    add   r5, r8
h11: dsb                    @ 11
    add   r5, r8
    movs  r0, #11
    bl    wait
    add   r5, r8
h12: isb                    @ 12: at the ISB
    add   r5, r8
    movs  r0, #12
    bl    wait
    add   r5, r8
h13: isb                    @ 13: one cycle after
    add   r5, r8
    movs  r0, #13
    bl    wait
    add   r5, r8
h14: isb                    @ 14: two cycles after
    add   r5, r8
    movs  r0, #14
    bl    wait
    add   r5, r8
    b     h15
    wfi                     @ (never runs)
    udf   #1
h15: wfi                    @ 15: a branch target
    add   r5, r8
    movs  r0, #15
    bl    wait
    add   r5, r8
h16: wfi                    @ 16: IRQ0 and IRQ2 at once
    add   r5, r8
    movs  r0, #17
    bl    wait
    cpsid i                 @ 17: masked
    add   r5, r8
h17: wfi
    add   r5, r8
    movs  r7, #20
spin17:                     @ (a while, so the interrupt is pending)
    subs  r7, #1
    bne   spin17
    ldr   r0, [r4, #4]
    str   r0, [r4, #0x14]   @ no new run while masked: still 17
    cpsie i
    isb
    movs  r0, #18
    bl    wait

    str   r5, [r4, #0x10]
    str   r6, [r4, #0x18]
    cmp   r5, #34
    bne   fail
    cmp   r6, #0
    bne   fail
    ldr   r0, [r4, #0x14]
    cmp   r0, #17
    bne   fail
    ldr   r0, [r4, #4]
    cmp   r0, #18
    bne   fail
    ldr   r0, =0x600d600d
    str   r0, [r4, #0]
fail:
    udf   #0                @ halt

wait:                       @ until the runs reach r0, or 200 tries (r6 += 1)
    movs  r2, #200
1:  ldr   r1, [r4, #4]
    cmp   r1, r0
    bhs   2f
    subs  r2, #1
    bne   1b
    adds  r6, #1
2:  bx    lr

    .global IRQ0_Handler
    .thumb_func
IRQ0_Handler:
    movs  r1, #8
    b     note

    .global IRQ2_Handler
    .thumb_func
IRQ2_Handler:
    movs  r1, #12

note:                       @ runs += 1, this line's runs += 1, return
    ldr   r0, [r4, #4]
    adds  r0, #1
    str   r0, [r4, #4]
    ldr   r0, [r4, r1]
    adds  r0, #1
    str   r0, [r4, r1]
    bx    lr

    .ltorg
