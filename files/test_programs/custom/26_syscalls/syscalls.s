@ System calls through SVC (menu option 02_syscalls).
@
@ Approach: SVC_Handler is a small kernel with three services, chosen by
@ the SVC's immediate. It finds the exception frame the hardware pushed
@ (on MSP or PSP: bit 2 of EXC_RETURN in LR says which), reads the
@ arguments from the stacked r0 and r1, and returns its result by
@ overwriting the stacked r0, which the hardware pops back into r0 on
@ exception return. The immediate is the low byte of the SVC instruction,
@ which sits just before the stacked return address.
@
@   svc #1  add:   r0 = r0 + r1
@   svc #2  sub:   r0 = r0 - r1
@   svc #3  swap:  stores r1 into the kernel's word, returns its old value
@
@ main calls each service, first on MSP, then again from Thread mode on
@ PSP (CONTROL.SPSEL = 1), and checks every result, that r1 and a callee
@ register (r5) come back unchanged, and that the flags set before an SVC
@ survive it. r4 counts failed checks. At the end, 0x600D600D goes to
@ 0x2000_0000 if r4 is 0, otherwise r4 does (a nonzero failure count).

    .syntax unified
    .thumb

    .text
    .global main
    .thumb_func
main:
    movs    r4, #0              @ failed checks
    movs    r5, #77             @ must survive every SVC
    ldr     r0, =kernel_word    @ give the kernel's word a known value
    movs    r1, #0
    str     r1, [r0]
    bl      run_checks          @ on MSP

    @ Switch Thread mode to PSP, with its own stack, and run them again.
    ldr     r0, =0x20000300
    msr     psp, r0
    movs    r0, #2              @ CONTROL.SPSEL = 1
    msr     control, r0
    isb
    bl      run_checks          @ on PSP

    mrs     r0, control         @ still on PSP?
    cmp     r0, #2
    beq     1f
    adds    r4, r4, #1
1:
    cmp     r5, #77
    beq     2f
    adds    r4, r4, #1
2:
    ldr     r1, =0x20000000
    cmp     r4, #0
    bne     3f
    ldr     r0, =0x600D600D
    str     r0, [r1]
    b       done
3:
    str     r4, [r1]
done:
    udf     #0                  @ halt


@ Calls each service once and checks the results. Uses r0-r3, and r4
@ (the failure count) and r6 (saved LR). Preserves r5.
    .thumb_func
run_checks:
    mov     r6, lr

    @ svc #1: 20 + 22 = 42, and r1 comes back unchanged
    movs    r0, #20
    movs    r1, #22
    svc     #1
    cmp     r0, #42
    beq     1f
    adds    r4, r4, #1
1:
    cmp     r1, #22
    beq     2f
    adds    r4, r4, #1
2:
    @ svc #2: 100 - 58 = 42. Set Z before the SVC: it must still be set after.
    movs    r0, #100
    movs    r1, #58
    cmp     r1, r1              @ Z = 1
    svc     #2
    beq     3f                  @ flags restored from the stacked xPSR
    adds    r4, r4, #1
3:
    cmp     r0, #42
    beq     4f
    adds    r4, r4, #1
4:
    @ svc #3: swap 0x55 into the kernel's word; the first call on each
    @ stack returns what the previous one left there
    ldr     r2, =kernel_word
    ldr     r3, [r2]            @ what's there now
    movs    r1, #0x55
    svc     #3
    cmp     r0, r3              @ the old value comes back
    beq     5f
    adds    r4, r4, #1
5:
    ldr     r3, [r2]            @ the new one is stored
    cmp     r3, #0x55
    beq     6f
    adds    r4, r4, #1
6:
    movs    r1, #0x2A           @ swap again: 0x55 comes back
    svc     #3
    cmp     r0, #0x55
    beq     7f
    adds    r4, r4, #1
7:
    bx      r6


@ The kernel. Runs in Handler mode, on MSP. Uses only r0-r3, which the
@ hardware saved, so the caller's other registers are untouched.
    .global SVC_Handler
    .thumb_func
SVC_Handler:
    mov     r0, lr              @ EXC_RETURN
    movs    r1, #4
    tst     r0, r1              @ bit 2: 0 = frame on MSP, 1 = on PSP
    bne     1f
    mrs     r0, msp
    b       2f
1:
    mrs     r0, psp
2:
    @ r0 = the frame: +0 r0, +4 r1, ..., +24 the return address
    ldr     r1, [r0, #24]       @ the instruction after the SVC
    subs    r1, r1, #2
    ldrh    r1, [r1]            @ the SVC itself: 0xDFnn
    uxtb    r1, r1              @ nn, the immediate

    cmp     r1, #1
    beq     svc_add
    cmp     r1, #2
    beq     svc_sub
    cmp     r1, #3
    beq     svc_swap
    bx      lr                  @ unknown service: return r0 unchanged

svc_add:
    ldr     r2, [r0, #0]
    ldr     r3, [r0, #4]
    adds    r2, r2, r3
    str     r2, [r0, #0]        @ the result, popped into r0 on return
    bx      lr

svc_sub:
    ldr     r2, [r0, #0]
    ldr     r3, [r0, #4]
    subs    r2, r2, r3
    str     r2, [r0, #0]
    bx      lr

svc_swap:
    ldr     r1, =kernel_word
    ldr     r2, [r1]            @ the old value
    ldr     r3, [r0, #4]        @ the new one, from the caller's r1
    str     r3, [r1]
    str     r2, [r0, #0]        @ return the old value
    bx      lr

    .ltorg

@ The kernel's word lives in SRAM, past the result word at 0x2000_0000.
    .equ    kernel_word, 0x20000010
