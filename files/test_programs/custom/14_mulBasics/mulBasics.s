@ MULS on edge operands (week 9): Rdm = (Rn x Rdm)[31:0], with N and Z
@ from the result and C and V unchanged.
@
@ Each case sets the flags first (MSR APSR), runs one MULS, and stores the
@ product and then the APSR (MRS) at 0x2000_0000 + 8k. The flags each case
@ starts with are chosen so that a MUL that wrote C or V would show: C = 1
@ where the product's bit 32 is 0, C = 0 where it's 1, and V both ways.
@ Some multipliers have a low byte of 0, or bits above it a shift by B's low
@ byte would drop. Then Rn = Rdm (muls r0, r0, r0), other registers, and a
@ case whose C and V come from an ADDS just ahead rather than an MSR.

    .syntax unified
    .thumb

    .macro mulcase a, b, nzcv
    ldr     r0, =\a             @ Rdm
    ldr     r1, =\b             @ Rn
    ldr     r6, =\nzcv
    msr     APSR_nzcvq, r6
    muls    r0, r1, r0
    mrs     r6, apsr
    str     r0, [r7, #0]
    str     r6, [r7, #4]
    adds    r7, r7, #8
    .endm

    movs    r7, #1
    lsls    r7, r7, #29         @ r7 = 0x2000_0000, the results

    @ (product)                                 flags before (NZCV)
    mulcase 0x12345678, 0x00000000, 0x30000000  @ 0011: x 0 = 0
    mulcase 0x00000000, 0x12345678, 0xC0000000  @ 1100: 0 x = 0
    mulcase 0x00000001, 0xFFFFFFFF, 0x20000000  @ 0010: 0xFFFFFFFF, N
    mulcase 0xFFFFFFFF, 0xFFFFFFFF, 0xF0000000  @ 1111: low word 1
    mulcase 0x80000000, 0x00000002, 0x00000000  @ 0000: 2^32, bit 32 set
    mulcase 0x7FFFFFFF, 0x7FFFFFFF, 0x30000000  @ 0011: low word 1
    mulcase 0x80000000, 0x80000000, 0x20000000  @ 0010: 0
    mulcase 0x12345678, 0x9ABCDEF0, 0x10000000  @ 0001
    mulcase 0x0000FFFF, 0x0000FFFF, 0x20000000  @ 0010: 0xFFFE0001
    mulcase 0x00010000, 0x00010000, 0x80000000  @ 1000: 2^32
    mulcase 0xDEADBEEF, 0xFEEDFACE, 0x30000000  @ 0011
    mulcase 0x00000005, 0x00000300, 0x20000000  @ 0010: B's low byte is 0
    mulcase 0x00000003, 0x12345600, 0x10000000  @ 0001: B's low byte is 0
    mulcase 0xFFFFFFFD, 0x00000007, 0x10000000  @ 0001: -3 x 7 = -21
    mulcase 0xFFFFFFFD, 0xFFFFFFFB, 0xC0000000  @ 1100: -3 x -5 = 15
    mulcase 0x00000007, 0x00000107, 0x20000000  @ 0010: B past a byte

    @ Rn = Rdm: 0xB504^2 = 0x7FFEA810, then 0x89ABCDEF^2
    ldr     r0, =0x0000B504
    ldr     r6, =0xF0000000
    msr     APSR_nzcvq, r6
    muls    r0, r0, r0
    mrs     r6, apsr
    str     r0, [r7, #0]
    str     r6, [r7, #4]
    ldr     r1, =0x89ABCDEF
    ldr     r6, =0x00000000
    msr     APSR_nzcvq, r6
    muls    r1, r1, r1
    mrs     r6, apsr
    str     r1, [r7, #8]
    str     r6, [r7, #12]

    @ Other registers: r5 = r3 x r5, r2 = r4 x r2
    ldr     r5, =0x00000007
    ldr     r3, =0x01000001
    muls    r5, r3, r5          @ 0x07000007
    ldr     r2, =0xCAFEBABE
    ldr     r4, =0x00010001
    muls    r2, r4, r2
    str     r5, [r7, #16]
    str     r2, [r7, #20]
    str     r3, [r7, #24]       @ Rn unchanged
    str     r4, [r7, #28]

    @ C and V from an ADDS just ahead (0x8000_0000 + 0x8000_0000: Z, C, V),
    @ then N and Z from the MUL
    movs    r0, #3
    movs    r1, #5
    movs    r2, #1
    lsls    r2, r2, #31
    adds    r2, r2, r2
    muls    r0, r1, r0          @ 15
    mrs     r6, apsr
    str     r0, [r7, #32]
    str     r6, [r7, #36]

    udf     #0

    .ltorg
