@ custom/19 with its accesses at an unmapped address: bus errors, which the
@ AHB-Lite checker forbids, so that suite leaves this out (run_test_programs.py).
@ Barriers and hints next to faults (week 9): each faulting instruction has
@ one right ahead of it and right behind it. The handler counts, logs the
@ stacked address (which must be the faulting instruction's, not the
@ barrier's) and steps past. An ADD behind each runs once, and a faulting
@ load must leave its Rt. Faults: unaligned load and store, bus errors on a
@ load and a store, undefined, SVC with PRIMASK set (escalates; its stacked
@ address is the instruction after, so the handler skips a MOVS there).
@ Expected values: tools/testing/generate/generate_programs.py custom.

    .syntax unified
    .thumb
    .macro around name, before, after, inst:vararg
    \before
\name: \inst
    \after
    add   r7, r8
    .endm

    movs  r4, #32
    lsls  r4, r4, #24
    movs  r0, #0
    str   r0, [r4, #0]
    movs  r7, #0
    movs  r0, #1
    mov   r8, r0
    adds  r5, r4, r0            @ unaligned
    ldr   r6, =0x60000000       @ unmapped
    movs  r3, #0x5a

    around g_0, dsb, dmb,   ldr r3, [r6]
    around g_1, dmb, dsb,   str r3, [r6]
    around g_2, isb, isb,   ldr r3, [r6]
    around g_3, dsb, dsb,   str r3, [r6]
    around g_4, dmb, isb,   .inst.n 0xde02
    around g_5, wfi, dsb,   ldr r3, [r6]
    around g_6, sev, wfe,   str r3, [r6]
    around g_7, isb, yield, .inst.n 0xbf01
    cpsid i
    dsb
    svc   #1
g_8: movs r3, #0                @ skipped by the handler
    dsb
    add   r7, r8
    cpsie i
    isb
    str   r3, [r4, #0x40]
    str   r7, [r4, #0x44]
    ldr   r0, =0x600d600d
    str   r0, [r4, #0x48]
    udf   #0

    .global HardFault_Handler
    .thumb_func
HardFault_Handler:
    ldr   r0, [r4, #0]
    adds  r0, #1
    str   r0, [r4, #0]
    lsls  r2, r0, #2
    ldr   r1, [sp, #24]
    str   r1, [r4, r2]
    adds  r1, #2
    str   r1, [sp, #24]
    dsb
    bx    lr
    .ltorg
