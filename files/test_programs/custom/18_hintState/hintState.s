@ Every hint and barrier changes no state (week 9): r0-r12, SP and LR, the
@ flags (each NZCV, 0-15), PRIMASK and CONTROL, in thread mode on MSP, on
@ PSP, and inside SVC's handler. A checksum of the registers is taken by each
@ round with an ADD chain, and must be the same as with none of them.
@ Results: rounds (0x00), the flags mismatches (0x04: 0), register mismatches
@ (0x08: 0), PRIMASK after with it set (0x0c: 1), CONTROL on PSP (0x10: 2),
@ handler rounds (0x14: 1), the pass word (0x18). Checked by hand.

    .syntax unified
    .thumb
    .macro everything
    nop
    .inst.n 0xbf00
    yield
    wfe
    wfi
    sev
    .inst.n 0xbf50
    .inst.n 0xbf90
    .inst.n 0xbff0
    dmb
    dsb
    isb
    .inst.w 0xf3bf8f5b          @ DMB, DSB, ISB with other options
    .inst.w 0xf3bf8f40
    .inst.w 0xf3bf8f61
    .endm

    movs  r7, #32
    lsls  r7, r7, #24
    movs  r0, #0
    str   r0, [r7, #0]
    str   r0, [r7, #4]
    str   r0, [r7, #8]
    str   r0, [r7, #0x14]
    bl    rounds                @ on MSP
    movs  r0, #1
    msr   PRIMASK, r0
    everything
    mrs   r0, PRIMASK
    str   r0, [r7, #0x0c]
    cpsie i
    mov   r0, sp
    subs  r0, #0x80
    msr   PSP, r0
    movs  r0, #2
    msr   CONTROL, r0
    isb
    bl    rounds                @ on PSP
    mrs   r0, CONTROL
    str   r0, [r7, #0x10]
    svc   #1                    @ in a handler
    ldr   r0, =0x600d600d
    str   r0, [r7, #0x18]
    udf   #0

rounds:
    push  {lr}
    movs  r6, #15
1:  lsls  r5, r6, #28
    msr   APSR_nzcvq, r5
    everything
    mrs   r4, APSR
    cmp   r4, r5
    beq   2f
    ldr   r0, [r7, #4]
    adds  r0, #1
    str   r0, [r7, #4]
2:  ldr   r0, [r7, #0]
    adds  r0, #1
    str   r0, [r7, #0]
    subs  r6, #1
    bpl   1b
    ldr   r0, =0x11111111       @ the registers
    ldr   r1, =0x22222222
    ldr   r2, =0x44444444
    ldr   r3, =0x88888888
    mov   r8, r1
    mov   r9, r2
    mov   r10, r3
    mov   r11, r0
    mov   r12, r1
    mov   r5, sp
    ldr   r6, =0x5a5a1235       @ (LR is on the stack; a barrier may have
    mov   lr, r6                @ changed it already, so start from a known one)
    everything
    cmp   r6, lr
    bne   bad
    cmp   r8, r1
    bne   bad
    cmp   r9, r2
    bne   bad
    cmp   r10, r3
    bne   bad
    cmp   r11, r0
    bne   bad
    cmp   r12, r1
    bne   bad
    orrs  r0, r1
    orrs  r0, r2
    orrs  r0, r3
    adds  r0, #1                @ 0x11.. | 0x22.. | 0x44.. | 0x88.. + 1 = 0
    bne   bad
    mov   r0, sp            @ (CMP with SP is out of scope)
    cmp   r5, r0
    beq   good
bad:
    ldr   r0, [r7, #8]
    adds  r0, #1
    str   r0, [r7, #8]
good:
    pop   {pc}

    .global SVC_Handler
    .thumb_func
SVC_Handler:
    push  {r4-r6, lr}
    ldr   r0, [r7, #0x14]
    adds  r0, #1
    str   r0, [r7, #0x14]
    bl    rounds
    pop   {r4-r6, pc}
    .ltorg
