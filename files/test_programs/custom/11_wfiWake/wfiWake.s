@ WFI and WFE in wait loops that an interrupt ends (week 9). This core
@ has no sleep and no event register, so WFI and WFE do nothing (ARMv6-M
@ allows that: B1.5.18-19), and a wait loop spins until the handler sets
@ its flag. Four loops, each with a timeout so a missed interrupt still
@ ends the run (and fails it):
@
@   1. WFI until IRQ0, a pulse (wfiWake.irqs) when wfi_irq0 is in execute
@      the 4th time.
@   2. SEV, then WFE until IRQ2, raised 10 cycles after wfe_irq2 is in
@      execute the 2nd time, and held until its handler starts.
@   3. WFI and YIELD until SysTick (reload 255, TICKINT): its handler
@      turns SysTick off.
@   4. WFE until the counter's IRQ1 (COMPARE = COUNT + 60, ENABLE): its
@      handler clears MATCH and ENABLE, then a DSB, so the write is done
@      before the return (ARM AN321, 4.9) and the line doesn't take it
@      again.
@
@ Every wait is generous, so a slow memory (week 10's profiles, random waits) can't make a
@ handler run twice or a timeout come first: SysTick's reload and the counter's COMPARE are
@ 20,000 cycles away, longer than any handler takes to turn its source off, and each loop
@ waits up to 65,536 times around.
@
@ Each handler sets its bit in a flag word (0x20000004: IRQ0 1, IRQ2 2,
@ SysTick 4, IRQ1 8) and counts its runs (0x20000008, 0x0c, 0x10, 0x14).
@ Main sets a bit in r7 for each loop that saw its flag before its
@ timeout, stores r7 at 0x20000018, and stores 0x600d600d at 0x20000000
@ if all four woke and each handler ran exactly once. None of it depends
@ on timing: wfiWake.results.dmem checks those words.

    .syntax unified
    .thumb

    movs  r4, #32
    lsls  r4, r4, #24       @ r4 = 0x20000000
    movs  r0, #0
    str   r0, [r4, #0]
    str   r0, [r4, #4]      @ the flags
    str   r0, [r4, #8]      @ the runs of each handler
    str   r0, [r4, #12]
    str   r0, [r4, #16]
    str   r0, [r4, #20]
    movs  r7, #0            @ the loops that woke

@ 1. WFI until IRQ0
    ldr   r6, =65536
loop1:
wfi_irq0:
    wfi
    ldr   r0, [r4, #4]
    lsrs  r0, r0, #1        @ C = IRQ0's bit
    bcs   woke1
    subs  r6, #1
    bne   loop1
    b     done1
woke1:
    adds  r7, #1
done1:

@ 2. SEV, then WFE until IRQ2
    sev
    ldr   r6, =65536
loop2:
wfe_irq2:
    wfe
    ldr   r0, [r4, #4]
    lsrs  r0, r0, #2        @ C = IRQ2's bit
    bcs   woke2
    subs  r6, #1
    bne   loop2
    b     done2
woke2:
    adds  r7, #2
done2:

@ 3. WFI until SysTick
    ldr   r3, =0xe000e010   @ SYST_CSR, then RVR at +4, CVR at +8
    ldr   r0, =19999        @ long enough that the handler turns SysTick off
    str   r0, [r3, #4]      @ RVR: the next tick is 20,000 cycles on, even with slow memory
    str   r0, [r3, #8]      @ any write clears CVR
    movs  r0, #3
    str   r0, [r3, #0]      @ ENABLE, TICKINT
    ldr   r6, =65536
loop3:
    wfi
    yield
    ldr   r0, [r4, #4]
    lsrs  r0, r0, #3        @ C = SysTick's bit
    bcs   woke3
    subs  r6, #1
    bne   loop3
    b     done3
woke3:
    adds  r7, #4
done3:

@ 4. WFE until the counter's IRQ1
    ldr   r3, =0x40002000   @ COUNT, then COMPARE at +8, STATUS at +0xc
    ldr   r0, [r3, #0]
    ldr   r1, =20000
    adds  r0, r0, r1
    str   r0, [r3, #8]      @ COMPARE = COUNT + 20,000: after ENABLE is written, even with slow memory
    movs  r0, #1
    str   r0, [r3, #12]     @ STATUS.ENABLE
    ldr   r6, =65536
loop4:
    wfe
    ldr   r0, [r4, #4]
    lsrs  r0, r0, #4        @ C = IRQ1's bit
    bcs   woke4
    subs  r6, #1
    bne   loop4
    b     done4
woke4:
    adds  r7, #8
done4:

@ Every loop woke, and every handler ran once: the pass word
    str   r7, [r4, #0x18]
    cmp   r7, #15
    bne   fail
    movs  r1, #8
check:
    ldr   r0, [r4, r1]
    cmp   r0, #1
    bne   fail
    adds  r1, #4
    cmp   r1, #0x18
    bne   check
    ldr   r0, =0x600d600d
    str   r0, [r4, #0]
fail:
    udf   #0                @ halt

@ The handlers: r0 = its bit, r1 = its run counter's offset, then note
    .global IRQ0_Handler
    .thumb_func
IRQ0_Handler:
    movs  r0, #1
    movs  r1, #8
    b     note

    .global IRQ2_Handler
    .thumb_func
IRQ2_Handler:
    movs  r0, #2
    movs  r1, #12
    b     note

    .global SysTick_Handler
    .thumb_func
SysTick_Handler:
    ldr   r2, =0xe000e010
    movs  r3, #0
    str   r3, [r2, #0]      @ SysTick off
    movs  r0, #4
    movs  r1, #16
    b     note

    .global IRQ1_Handler
    .thumb_func
IRQ1_Handler:
    ldr   r2, =0x40002000
    movs  r3, #2
    str   r3, [r2, #12]     @ clear MATCH (and ENABLE)
    dsb                     @ the write is done before the return
    movs  r0, #8
    movs  r1, #20
    b     note

note:                       @ flags |= r0; runs[r1] += 1; return (LR is EXC_RETURN)
    ldr   r2, [r4, #4]
    orrs  r2, r0
    str   r2, [r4, #4]
    ldr   r2, [r4, r1]
    adds  r2, #1
    str   r2, [r4, r1]
    bx    lr

    .ltorg
