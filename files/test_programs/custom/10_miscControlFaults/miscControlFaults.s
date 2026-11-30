@ The rest of the miscellaneous-control group is undefined (week 9). In
@ f3bf 8f<op><option> (A5.3.4), op 0100 is DSB, 0101 DMB and 0110 ISB,
@ and each executes as SY whatever its option. Every other op (0000-0011,
@ 0111-1111) is undefined: a HardFault, with the instruction's own address
@ (its first halfword's) as the stacked return address.
@
@ The program runs 17 of those undefined ones, from ops 0-3 and 7-15,
@ with options 0, 0xf and others, at both halfwords (a 2-byte nop ahead
@ of every other one). Each sits right after a real DSB, DMB or ISB,
@ which mustn't fault (there are 17 of those, options varied), and an
@ ADD after each undefined one must run exactly once.
@
@ The HardFault handler counts the faults at 0x20000000, logs each
@ stacked return address at 0x20000000 + 4 * the count, and returns past
@ the instruction (4 bytes: its first halfword starts a 32-bit one). At
@ the end, main stores how many of the ADDs ran (17) at 0x20000060.
@
@ Checked on miscControlFaults.results.dmem: the count, the 17
@ addresses (from the ELF's symbols: und_00 ...), and the ADDs.

    .syntax unified
    .thumb

    movs  r4, #32
    lsls  r4, r4, #24       @ r4 = 0x20000000
    movs  r0, #0
    str   r0, [r4, #0]      @ the fault count
    movs  r5, #0            @ the ADDs after the undefined ones that ran
    movs  r1, #1
    mov   r8, r1            @ r8 = 1

    .inst.w 0xf3bf8f4f      @ dsb sy
und_00: .inst.w 0xf3bf8f00  @ op 0000, option 0
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f50      @ dmb #0
und_01: .inst.w 0xf3bf8f0f  @ op 0000, option 0xf
    add   r5, r8
    .inst.w 0xf3bf8f61      @ isb #1
und_02: .inst.w 0xf3bf8f13  @ op 0001
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f42      @ dsb #2
und_03: .inst.w 0xf3bf8f28  @ op 0010
    add   r5, r8
    .inst.w 0xf3bf8f53      @ dmb #3
und_04: .inst.w 0xf3bf8f3d  @ op 0011
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f6f      @ isb sy
und_05: .inst.w 0xf3bf8f3f  @ op 0011, option 0xf (just below DSB)
    add   r5, r8
    .inst.w 0xf3bf8f44      @ dsb #4
und_06: .inst.w 0xf3bf8f70  @ op 0111, option 0 (just above ISB)
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f55      @ dmb #5
und_07: .inst.w 0xf3bf8f7f  @ op 0111, option 0xf
    add   r5, r8
    .inst.w 0xf3bf8f66      @ isb #6
und_08: .inst.w 0xf3bf8f87  @ op 1000
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f47      @ dsb #7
und_09: .inst.w 0xf3bf8f9c  @ op 1001
    add   r5, r8
    .inst.w 0xf3bf8f58      @ dmb #8
und_10: .inst.w 0xf3bf8fa1  @ op 1010
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f69      @ isb #9
und_11: .inst.w 0xf3bf8fb6  @ op 1011
    add   r5, r8
    .inst.w 0xf3bf8f4a      @ dsb #10
und_12: .inst.w 0xf3bf8fcb  @ op 1100
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f5b      @ dmb #11
und_13: .inst.w 0xf3bf8fd0  @ op 1101
    add   r5, r8
    .inst.w 0xf3bf8f6c      @ isb #12
und_14: .inst.w 0xf3bf8fe5  @ op 1110
    add   r5, r8
    .inst.n 0xbf00
    .inst.w 0xf3bf8f4d      @ dsb #13
und_15: .inst.w 0xf3bf8ffa  @ op 1111
    add   r5, r8
    .inst.w 0xf3bf8f5e      @ dmb #14
und_16: .inst.w 0xf3bf8fff  @ op 1111, option 0xf
    add   r5, r8

    str   r5, [r4, #0x60]
    udf   #0                @ halt

    .global HardFault_Handler
    .thumb_func
HardFault_Handler:
    ldr   r0, [r4, #0]
    adds  r0, #1
    str   r0, [r4, #0]      @ count it
    lsls  r0, r0, #2
    ldr   r1, [sp, #24]     @ the stacked return address: the faulting instruction
    str   r1, [r4, r0]      @ log it
    ldrh  r2, [r1, #0]      @ its first halfword
    lsrs  r2, r2, #11
    cmp   r2, #29           @ 0b11101 and up: a 32-bit instruction
    bcc   1f
    adds  r1, #2
1:  adds  r1, #2
    str   r1, [sp, #24]     @ return past it
    bx    lr
