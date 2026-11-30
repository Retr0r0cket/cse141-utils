@ IT is undefined in ARMv6-M (week 9). The If-Then and hints space,
@ 1011 1111 opA opB (A5.2.5), holds only the hints there (opB = 0000);
@ with opB != 0000 it's IT, which ARMv6-M doesn't have. So each is a
@ HardFault, with the IT's own address as the stacked return address.
@
@ The program runs 19 IT encodings, a 2-byte nop (0xbf00) ahead of every
@ other one so they sit at both halfwords: every first-condition nibble
@ (opA) and every mask nibble (opB), and bf01, bf08, bf18, bfe8, bfff.
@ After each, an ADD must run exactly once, as if the IT weren't there.
@ The flags are Z = 1 and C = 1 throughout (the ADDs and the handler's
@ CMP leave them, the handler's by the return), so an IT NE, say, taken
@ as a real IT, would skip it.
@
@ The HardFault handler counts the faults at 0x20000000, logs each
@ stacked return address at 0x20000000 + 4 * the count, and returns past
@ the instruction (2 bytes, or 4 if its first halfword starts a 32-bit
@ one). At the end, main stores how many of the ADDs ran (19) at
@ 0x20000060, then r0-r3 and r12, set before the last ITs (each fault
@ stacks and restores them), and the APSR (Z and C: 0x60000000).
@
@ Checked on itFaults.results.dmem: the count, the 19 addresses (from
@ the ELF's symbols: it_00 ...), and the words from 0x20000060.

    .syntax unified
    .thumb

    movs  r4, #32
    lsls  r4, r4, #24       @ r4 = 0x20000000
    movs  r0, #0
    str   r0, [r4, #0]      @ the fault count
    movs  r5, #0            @ the ADDs after the ITs that ran
    movs  r1, #1
    mov   r8, r1            @ r8 = 1: ADD r5, r8 counts without touching the flags
    cmp   r0, r0            @ Z = 1, C = 1, N = 0, V = 0

it_00: .inst.n 0xbf01       @ ITTTT EQ
    add   r5, r8
    .inst.n 0xbf00
it_01: .inst.n 0xbf15       @ ITETE NE
    add   r5, r8
it_02: .inst.n 0xbf29       @ ITETT CS
    add   r5, r8
    .inst.n 0xbf00
it_03: .inst.n 0xbf3d       @ ITTTE CC
    add   r5, r8
it_04: .inst.n 0xbf42       @ ITTT MI
    add   r5, r8
    .inst.n 0xbf00
it_05: .inst.n 0xbf56       @ ITET PL
    add   r5, r8
it_06: .inst.n 0xbf6a       @ ITET VS
    add   r5, r8
    .inst.n 0xbf00
it_07: .inst.n 0xbf7e       @ ITTT VC
    add   r5, r8
it_08: .inst.n 0xbf83       @ ITTTE HI
    add   r5, r8
    .inst.n 0xbf00
it_09: .inst.n 0xbf97       @ ITETT LS
    add   r5, r8
it_10: .inst.n 0xbfab       @ ITETE GE
    add   r5, r8
    .inst.n 0xbf00
it_11: .inst.n 0xbfbf       @ ITTTT LT
    add   r5, r8
it_12: .inst.n 0xbfc4       @ ITT GT
    add   r5, r8
    .inst.n 0xbf00
it_13: .inst.n 0xbfd8       @ IT LE
    add   r5, r8
it_14: .inst.n 0xbfec       @ ITE AL
    add   r5, r8
    .inst.n 0xbf00
it_15: .inst.n 0xbfff       @ (firstcond 1111)
    add   r5, r8
it_16: .inst.n 0xbf08       @ IT EQ
    add   r5, r8
    movs  r0, #0x11         @ registers the last faults must keep
    movs  r1, #0x22
    movs  r2, #0x33
    movs  r3, #0x55
    mov   r12, r3
    movs  r3, #0x44
    cmp   r4, r4            @ (the flags again: Z = 1, C = 1)
    .inst.n 0xbf00
it_17: .inst.n 0xbf18       @ IT NE
    add   r5, r8
it_18: .inst.n 0xbfe8       @ IT AL
    add   r5, r8

    str   r5, [r4, #0x60]
    str   r0, [r4, #0x64]
    str   r1, [r4, #0x68]
    str   r2, [r4, #0x6c]
    str   r3, [r4, #0x70]
    mov   r0, r12
    str   r0, [r4, #0x74]
    mrs   r0, apsr
    str   r0, [r4, #0x78]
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
