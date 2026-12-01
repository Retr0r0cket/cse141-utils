@ MULS next to faults (week 9). The HardFault handler counts, logs the
@ stacked return address, and steps past the 2-byte instruction that faulted.
@ Every MUL changes its Rdm, so one that ran early (behind a faulting access,
@ before the entry), twice, or not at all changes the result.
@   1. MULs right behind an unaligned load, whose Rt is the MUL's Rn: the
@      load must not write it.   2. MULs behind an unaligned store.
@   3. Behind an unaligned LDRH.   4. Behind an undefined instruction.
@   5. A product used at once as an unaligned load's address.
@   6. C and V set before a fault, kept through it and the MUL behind it.
@ Expected values: tools/testing/generate/generate_programs.py custom.

    .syntax unified
    .thumb

    movs  r4, #32
    lsls  r4, r4, #24
    movs  r0, #0
    str   r0, [r4, #0]
    movs  r5, #1
    adds  r5, r4, r5            @ 0x20000001

    movs  r0, #7
    movs  r1, #11
f_0: ldr  r1, [r5]
    muls  r0, r1, r0            @ 77
    muls  r0, r1, r0            @ 847
    str   r0, [r4, #0x20]
f_1: str  r0, [r5]
    muls  r0, r0, r0
    muls  r0, r1, r0
    str   r0, [r4, #0x24]
f_2: ldrh r1, [r5]
    muls  r0, r1, r0
    str   r0, [r4, #0x28]
    movs  r1, #13
f_3: .inst.n 0xde01
    muls  r0, r1, r0
    muls  r1, r0, r1
    str   r0, [r4, #0x2c]
    str   r1, [r4, #0x30]
    ldr   r2, =0x10000001
    movs  r3, #2
    muls  r2, r3, r2            @ 0x20000002
f_4: ldr  r3, [r2]
    muls  r3, r2, r3            @ 0x40000004
    str   r3, [r4, #0x34]
    movs  r0, #1
    lsls  r0, r0, #31
    movs  r1, #1                @ bit 32 of the product is 0, unlike C
    adds  r2, r0, r0            @ Z, C, V
f_5: ldrh r2, [r5]
    muls  r0, r1, r0            @ 0x80000000: N; C and V kept
    mrs   r2, apsr
    str   r0, [r4, #0x38]
    str   r2, [r4, #0x3c]
    ldr   r0, =0x600d600d
    str   r0, [r4, #0x40]
    udf   #0

    .global HardFault_Handler
    .thumb_func
HardFault_Handler:
    ldr   r0, [r4, #0]
    adds  r0, #1
    str   r0, [r4, #0]
    lsls  r2, r0, #2
    ldr   r1, [sp, #24]
    str   r1, [r4, r2]          @ 0x04 up: the addresses
    adds  r1, #2
    str   r1, [sp, #24]
    movs  r3, #0                @ leave nothing of main's in the registers
    muls  r3, r0, r3
    movs  r0, #0
    movs  r1, #0
    movs  r2, #0
    bx    lr
    .ltorg
