@ MULS's hazards (week 9). MUL runs on the left shifter's DSP, with Rn as
@ its factor (made in decode) and Rdm as the shifter's A (taken from ID/EX
@ with no forwarding mux), so it must wait like a register shift: when
@ either is written just ahead, or loaded one to three ahead. Each case
@ stores its result at 0x2000_0000 + 4k:
@
@   Rn, then Rdm, written by the instruction just ahead, two ahead, three
@   ahead; loaded just ahead (literal and SRAM), two and three ahead; Rn =
@   Rdm just ahead (ALU and load); MUL after MUL; a MUL's result into an
@   ADD, a store's data, a store's address, a shift's A and a shift's
@   amount; MUL right after an LSL and right before one (one DSP), and
@   their C; a MUL's N and Z into B<cond>, and C kept into BCS; a MUL
@   behind a taken branch, which must not run.

    .syntax unified
    .thumb

    movs    r7, #1
    lsls    r7, r7, #29         @ r7 = 0x2000_0000, the results
    movs    r2, #9

    @ 0: Rn just ahead
    movs    r0, #7
    adds    r1, r2, #3          @ 12
    muls    r0, r1, r0          @ 84
    str     r0, [r7, #0]

    @ 4: Rdm just ahead
    movs    r1, #11
    adds    r0, r2, #4          @ 13
    muls    r0, r1, r0          @ 143
    str     r0, [r7, #4]

    @ 8: Rn two ahead
    movs    r0, #5
    adds    r1, r2, #6          @ 15
    movs    r3, #0
    muls    r0, r1, r0          @ 75
    str     r0, [r7, #8]

    @ 12: Rdm two ahead
    movs    r1, #6
    adds    r0, r2, #7          @ 16
    movs    r3, #1
    muls    r0, r1, r0          @ 96
    str     r0, [r7, #12]

    @ 16: Rn three ahead, Rdm four
    movs    r0, #3
    adds    r1, r2, #1          @ 10
    movs    r3, #2
    movs    r4, #3
    muls    r0, r1, r0          @ 30
    str     r0, [r7, #16]

    @ 20: Rn loaded just ahead (a literal)
    movs    r0, #3
    ldr     r1, =0x11111111
    muls    r0, r1, r0          @ 0x33333333
    str     r0, [r7, #20]

    @ 24: Rdm loaded just ahead, Rn two ahead
    ldr     r1, =0x00010003
    ldr     r0, =0x00020005
    muls    r0, r1, r0
    str     r0, [r7, #24]

    @ 28: Rn loaded from SRAM just ahead (-2, stored at 124)
    ldr     r3, =0xFFFFFFFE
    str     r3, [r7, #124]
    movs    r0, #9
    ldr     r1, [r7, #124]
    muls    r0, r1, r0          @ -18
    str     r0, [r7, #28]

    @ 32: Rn loaded two ahead
    movs    r0, #13
    ldr     r1, [r7, #124]
    movs    r3, #0
    muls    r0, r1, r0          @ -26
    str     r0, [r7, #32]

    @ 36: Rn loaded three ahead
    movs    r0, #17
    ldr     r1, [r7, #124]
    movs    r3, #0
    movs    r4, #0
    muls    r0, r1, r0          @ -34
    str     r0, [r7, #36]

    @ 40: Rdm loaded from SRAM just ahead
    movs    r1, #19
    ldr     r0, [r7, #124]
    muls    r0, r1, r0          @ -38
    str     r0, [r7, #40]

    @ 44, 48: Rn = Rdm, written just ahead, then loaded just ahead
    adds    r0, r2, #0          @ 9
    muls    r0, r0, r0          @ 81
    str     r0, [r7, #44]
    ldr     r0, =0x00012345
    muls    r0, r0, r0
    str     r0, [r7, #48]

    @ 52, 56: MUL after MUL: Rdm, then Rn, the MUL just ahead
    movs    r0, #3
    movs    r1, #5
    muls    r0, r1, r0          @ 15
    muls    r0, r1, r0          @ 75
    muls    r1, r0, r1          @ 375
    str     r0, [r7, #52]
    str     r1, [r7, #56]

    @ 60, 64, 68: a MUL's result into an ADD's A, a store's data, a store's
    @ address (r7 + 72 gets 2)
    movs    r0, #6
    movs    r1, #7
    muls    r0, r1, r0          @ 42
    adds    r2, r0, r1          @ 49
    str     r2, [r7, #60]
    muls    r0, r1, r0          @ 294
    str     r0, [r7, #64]
    movs    r3, #0x5A
    str     r3, [r7, #68]
    movs    r0, #2
    movs    r1, #36
    muls    r1, r0, r1          @ 72
    str     r0, [r7, r1]

    @ 76, 80: a MUL's result as a shift's A, then as a shift's amount
    movs    r0, #3
    movs    r1, #17
    muls    r0, r1, r0          @ 51
    lsls    r2, r0, #2          @ 204
    str     r2, [r7, #76]
    movs    r0, #2
    movs    r1, #3
    movs    r3, #5
    muls    r0, r1, r0          @ 6
    lsls    r3, r3, r0          @ 320
    str     r3, [r7, #80]

    @ 84-104: MUL between two LSLs (no dependences), then an LSL's result
    @ as MUL's Rn, and a MUL's as the next LSL's A
    movs    r0, #0x55
    movs    r1, #0x33
    movs    r4, #1
    lsls    r5, r4, #31         @ 0x8000_0000
    muls    r0, r1, r0          @ 0x10EF
    lsls    r6, r4, #4          @ 16
    str     r5, [r7, #84]
    str     r0, [r7, #88]
    str     r6, [r7, #92]
    lsls    r1, r4, #3          @ 8
    muls    r0, r1, r0          @ 0x8778
    lsls    r6, r0, #4          @ 0x87780
    str     r0, [r7, #96]
    str     r6, [r7, #100]
    @ An LSL's C just ahead of a MUL (V = 1 from the MSR), then an LSL by
    @ 0 just after one (C kept again): NZCV 0011
    ldr     r6, =0x10000000
    msr     APSR_nzcvq, r6
    movs    r4, #3
    lsls    r5, r4, #31         @ C = 1 (bit 1 of 3)
    muls    r0, r1, r0          @ 0x43BC0: N = 0, Z = 0
    movs    r3, #0
    lsls    r5, r5, r3          @ by 0: N = 1, C kept
    muls    r1, r0, r1          @ 0x21DE00: N = 0
    mrs     r6, apsr
    str     r6, [r7, #104]

    adds    r7, r7, #128

    @ 0+128, 4+128, 8+128: a MUL's Z into BEQ, its N into BMI, its !Z into BNE
    movs    r0, #0
    movs    r1, #9
    muls    r0, r1, r0          @ 0
    beq     1f
    movs    r2, #0xBA
    b       2f
1:  movs    r2, #0x60
2:  str     r2, [r7, #0]
    ldr     r0, =0x40000000
    movs    r1, #2
    muls    r0, r1, r0          @ 0x8000_0000
    bmi     1f
    movs    r2, #0xBA
    b       2f
1:  movs    r2, #0x61
2:  str     r2, [r7, #4]
    movs    r0, #3
    movs    r1, #5
    muls    r0, r1, r0          @ 15
    bne     1f
    movs    r2, #0xBA
    b       2f
1:  movs    r2, #0x62
2:  str     r2, [r7, #8]

    @ 12+128: C = 1 kept through a MUL whose product's bit 32 is 0, into BCS
    ldr     r6, =0x20000000
    msr     APSR_nzcvq, r6
    movs    r0, #1
    ldr     r1, =0xFFFFFFFF
    muls    r0, r1, r0
    bcs     1f
    movs    r2, #0xBA
    b       2f
1:  movs    r2, #0x63
2:  str     r2, [r7, #12]

    @ 16+128: C = 0 kept through a MUL whose product's bit 32 is 1, into BCC
    ldr     r6, =0x00000000
    msr     APSR_nzcvq, r6
    ldr     r0, =0x80000000
    movs    r1, #2
    muls    r0, r1, r0
    bcc     1f
    movs    r2, #0xBA
    b       2f
1:  movs    r2, #0x64
2:  str     r2, [r7, #16]

    @ 20+128: a MUL behind a taken branch is flushed (r0 stays 7)
    movs    r0, #7
    movs    r1, #3
    b       1f
    muls    r0, r1, r0
    muls    r0, r1, r0
1:  str     r0, [r7, #20]

    udf     #0

    .ltorg
