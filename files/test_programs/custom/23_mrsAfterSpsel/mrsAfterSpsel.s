@ MRS MSP and MRS PSP right after CONTROL.SPSEL changes, with no ISB.
@
@ Which register MRS MSP/PSP reads depends on SPSEL: the one in use is r13,
@ the other is the banked copy. Since week 9, fetch decodes a 32-bit
@ instruction's second half (wide_decoder), so MRS reads SPSEL a cycle
@ sooner than decode would. That's safe only because MSR CONTROL
@ serializes and exception entry and return flush the pipeline; this
@ program puts an MRS of each SP directly after each way SPSEL changes:
@   - MSR CONTROL (0 -> 1, then 1 -> 0), in Thread mode;
@   - exception entry (SVC from Thread mode on PSP: the handler is on MSP);
@   - exception return (back to Thread mode on PSP).
@ cpu_core's simulation check (IF/ID's 32-bit controls against decode's)
@ also fires if fetch decoded with a stale SPSEL. r4 counts failed checks;
@ at the end 0x600D600D goes to 0x2000_0000 if r4 is 0, otherwise r4 does.

    .syntax unified
    .thumb

    .text
    .global main
    .thumb_func
main:
    movs    r4, #0              @ failed checks
    mov     r5, sp              @ r5 = MSP, from the vector table
    ldr     r6, =0x20000300     @ r6 = PSP
    msr     psp, r6

    @ SPSEL 0 -> 1: the very next instructions read both SPs
    movs    r0, #2
    msr     control, r0
    mrs     r1, msp             @ the banked MSP now
    mrs     r2, psp             @ the SP in use now
    mov     r3, sp
    cmp     r1, r5
    beq     1f
    adds    r4, r4, #1
1:  cmp     r2, r6
    beq     1f
    adds    r4, r4, #1
1:  cmp     r3, r6
    beq     1f
    adds    r4, r4, #1
1:
    @ Entry and return with Thread mode on PSP: the handler checks MSP is
    @ in use straight after entry, and Thread mode checks PSP is straight
    @ after return.
    svc     #0
    mrs     r2, psp             @ in use again: the frame was popped
    mrs     r1, msp
    cmp     r2, r6
    beq     1f
    adds    r4, r4, #1
1:  cmp     r1, r5
    beq     1f
    adds    r4, r4, #1
1:
    @ SPSEL 1 -> 0
    movs    r0, #0
    msr     control, r0
    mrs     r2, psp             @ banked again
    mrs     r1, msp             @ in use
    mov     r3, sp
    cmp     r2, r6
    beq     1f
    adds    r4, r4, #1
1:  cmp     r1, r5
    beq     1f
    adds    r4, r4, #1
1:  cmp     r3, r5
    beq     1f
    adds    r4, r4, #1
1:
    ldr     r0, =0x20000000
    cmp     r4, #0
    bne     2f
    ldr     r4, =0x600D600D
2:  str     r4, [r0]
    udf     #0                  @ halt

    @ SVC from Thread mode on PSP: the frame went on PSP, the handler is on
    @ MSP. Its first instructions read both SPs.
    .global SVC_Handler
    .thumb_func
SVC_Handler:
    mrs     r1, msp             @ in use
    mrs     r2, psp             @ banked: the frame's 32 bytes below r6
    mov     r3, sp
    cmp     r1, r5
    beq     1f
    adds    r4, r4, #1
1:  adds    r2, r2, #32
    cmp     r2, r6
    beq     1f
    adds    r4, r4, #1
1:  cmp     r3, r5
    beq     1f
    adds    r4, r4, #1
1:  bx      lr

    .ltorg
