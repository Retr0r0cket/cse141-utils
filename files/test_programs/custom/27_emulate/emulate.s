@ Trap and emulate (menu option 03_emulate).
@
@ Approach: three UDF encodings get a meaning. On ARMv6-M any UDF other
@ than #0 (the halt) is a HardFault, so HardFault_Handler finds the
@ exception frame (on MSP or PSP: bit 2 of EXC_RETURN says which), reads
@ the faulting instruction at the stacked return address, and, if it is
@ one of ours, carries it out on the stacked registers and moves the
@ stacked return address past it (+2), so the program goes on with the
@ next instruction. Anything else is a real fault: the handler stores a
@ failure code at 0x2000_0000 and halts.
@
@   udf #1  mul:   r0 = r0 * r1
@   udf #2  count: r0 = the number of 1 bits in r0
@   udf #3  max:   r0 = the larger of r0 and r1 (unsigned)
@
@ main uses each one, and checks the results, that r1 and r5 come back
@ unchanged, that the flags set before a trap survive it, and that the
@ instruction right after each trap runs exactly once. r4 counts failed
@ checks. At the end, 0x600D600D goes to 0x2000_0000 if r4 is 0,
@ otherwise r4 does.

    .syntax unified
    .thumb

    .text
    .global main
    .thumb_func
main:
    movs    r4, #0              @ failed checks
    movs    r5, #77             @ must survive every trap
    movs    r6, #0              @ counts the instructions right after traps

    @ udf #1: 6 * 7 = 42, and r1 comes back unchanged
    movs    r0, #6
    movs    r1, #7
    udf     #1
    adds    r6, r6, #1          @ runs once: the handler skipped only the udf
    cmp     r0, #42
    beq     1f
    adds    r4, r4, #1
1:
    cmp     r1, #7
    beq     2f
    adds    r4, r4, #1
2:
    @ udf #2: 0xF0F0 has 8 bits set. Set Z first: it must survive the trap.
    ldr     r0, =0xF0F0
    cmp     r5, r5              @ Z = 1
    udf     #2
    beq     3f                  @ flags restored from the stacked xPSR
    adds    r4, r4, #1
3:
    adds    r6, r6, #1
    cmp     r0, #8
    beq     4f
    adds    r4, r4, #1
4:
    @ udf #3: max(5, 200) = 200, then max(200, 9) = 200
    movs    r0, #5
    movs    r1, #200
    udf     #3
    adds    r6, r6, #1
    cmp     r0, #200
    beq     5f
    adds    r4, r4, #1
5:
    movs    r1, #9
    udf     #3
    adds    r6, r6, #1
    cmp     r0, #200
    beq     6f
    adds    r4, r4, #1
6:
    cmp     r6, #4              @ each instruction after a trap ran once
    beq     7f
    adds    r4, r4, #1
7:
    cmp     r5, #77
    beq     8f
    adds    r4, r4, #1
8:
    ldr     r1, =0x20000000
    cmp     r4, #0
    bne     9f
    ldr     r0, =0x600D600D
    str     r0, [r1]
    b       done
9:
    str     r4, [r1]
done:
    udf     #0                  @ halt


@ The emulator. Runs in Handler mode, on MSP. Uses only r0-r3, which the
@ hardware saved, so the program's other registers are untouched.
    .global HardFault_Handler
    .thumb_func
HardFault_Handler:
    mov     r0, lr              @ EXC_RETURN
    movs    r1, #4
    tst     r0, r1              @ bit 2: 0 = frame on MSP, 1 = on PSP
    bne     1f
    mrs     r0, msp
    b       2f
1:
    mrs     r0, psp
2:
    @ r0 = the frame: +0 r0, +4 r1, ..., +24 the faulting instruction's address
    ldr     r1, [r0, #24]
    ldrh    r1, [r1]            @ the instruction itself
    lsrs    r2, r1, #8
    cmp     r2, #0xDE           @ a 16-bit UDF?
    bne     not_ours
    uxtb    r1, r1              @ its immediate
    cmp     r1, #1
    beq     emu_mul
    cmp     r1, #2
    beq     emu_count
    cmp     r1, #3
    beq     emu_max
not_ours:
    @ A real fault: report it and stop.
    ldr     r0, =0xBAD0FA17
    ldr     r1, =0x20000000
    str     r0, [r1]
    udf     #0                  @ halt (works in any mode)

emu_mul:
    @ Shift and add (the course's cores have no MULS): for each 1 bit of
    @ the multiplier, add the multiplicand, shifted to that bit.
    ldr     r2, [r0, #0]        @ multiplicand
    ldr     r3, [r0, #4]        @ multiplier
    movs    r1, #0              @ product
mul_loop:
    cmp     r3, #0
    beq     mul_end
    lsrs    r3, r3, #1          @ the multiplier's low bit goes to C
    bcc     mul_skip
    adds    r1, r1, r2
mul_skip:
    lsls    r2, r2, #1
    b       mul_loop
mul_end:
    mov     r2, r1
    b       emu_done

emu_count:
    ldr     r2, [r0, #0]
    movs    r3, #0
count_loop:
    cmp     r2, #0
    beq     count_end
    lsrs    r2, r2, #1          @ the bit shifted out goes to C
    bcc     count_loop
    adds    r3, r3, #1
    b       count_loop
count_end:
    mov     r2, r3
    b       emu_done

emu_max:
    ldr     r2, [r0, #0]
    ldr     r3, [r0, #4]
    cmp     r2, r3
    bhs     emu_done            @ r2 is already the larger
    mov     r2, r3

emu_done:
    str     r2, [r0, #0]        @ the result, popped into r0 on return
    ldr     r1, [r0, #24]
    adds    r1, r1, #2          @ go on after the udf
    str     r1, [r0, #24]
    bx      lr

    .ltorg
