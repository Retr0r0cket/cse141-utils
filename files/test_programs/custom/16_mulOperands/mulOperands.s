@ MULS operands from, and results into, instructions 14-15, 46-48 and 21-22
@ don't pair it with (week 9). Operands: POP, LDM, MRS, MOV from a high
@ register, ADD Rd SP, ADR, LDRB/LDRH/LDRSB/LDRSH, REV, SXTB, each just ahead
@ of the MUL (as Rdm, then as Rn). Results: PUSH, STM, MSR, MOV to a high
@ register, UXTH, MVNS, and BX (a product that is a code address).
@ Results from 0x20000000 (expected values: tools/testing/generate/generate_programs.py custom).

    .syntax unified
    .thumb

    movs  r7, #32
    lsls  r7, r7, #24
    ldr   r0, =0x89abcdef
    str   r0, [r7, #0x7c]       @ what the loads read
    movs  r6, #0x7c

    .macro both make            @ \make writes r0: as Rdm, then as Rn
    movs  r1, #13
    \make
    muls  r0, r1, r0
    stmia r7!, {r0}
    movs  r1, #13
    \make
    muls  r1, r0, r1
    stmia r7!, {r1}
    .endm
    .macro mk_pop
    push  {r5}
    pop   {r0}
    .endm
    .macro mk_ldm
    mov   r2, r8
    ldm   r2!, {r0}
    .endm
    .macro mk_mrs
    mrs   r0, primask
    .endm
    .macro mk_hi
    mov   r0, r9
    .endm
    .macro mk_sp
    add   r0, sp, #8
    .endm
    .macro mk_adr
    adr   r0, here
    .endm
    .macro mk_b
    ldrb  r0, [r3, #1]
    .endm
    .macro mk_h
    ldrh  r0, [r3, #2]
    .endm
    .macro mk_sb
    ldrsb r0, [r3, r4]
    .endm
    .macro mk_sh
    ldrsh r0, [r3, r4]
    .endm
    .macro mk_rev
    rev   r0, r5
    .endm
    .macro mk_sxtb
    sxtb  r0, r5
    .endm

    movs  r3, #32
    lsls  r3, r3, #24
    adds  r3, #0x7c             @ the data word
    mov   r8, r3
    ldr   r5, =0x01234580
    ldr   r0, =0xdeadbeef
    mov   r9, r0
    movs  r4, #0
    cpsid i                     @ PRIMASK = 1
    both  mk_pop
    both  mk_ldm
    both  mk_mrs
    both  mk_hi
    both  mk_sp
    both  mk_adr
    b     1f
    .align 2
here:
    .word 0
1:
    both  mk_b
    both  mk_h
    both  mk_sb
    both  mk_sh
    both  mk_rev
    both  mk_sxtb
    cpsie i

    @ Results used at once
    adds  r7, #0x20             @ 0x20000080
    movs  r0, #251
    ldr   r1, =0x01010101
    muls  r0, r1, r0
    push  {r0}
    pop   {r2}
    stmia r7!, {r2}
    muls  r0, r1, r0
    stmia r7!, {r0}
    movs  r2, #3
    movs  r0, #1
    lsls  r0, r0, #28           @ 0x10000000 * 3: C and V
    muls  r0, r2, r0
    msr   APSR_nzcvq, r0
    mrs   r2, apsr
    stmia r7!, {r2}
    movs  r0, #77
    muls  r0, r1, r0
    mov   r10, r0
    mov   r2, r10
    stmia r7!, {r2}
    muls  r0, r1, r0
    uxth  r2, r0
    stmia r7!, {r2}
    muls  r0, r1, r0
    mvns  r2, r0
    stmia r7!, {r2}
    ldr   r0, =dest + 1
    movs  r2, #1
    muls  r0, r2, r0
    bx    r0
    udf   #1
    .align 2
dest:
    ldr   r0, =0x600d600d
    stmia r7!, {r0}
    udf   #0
    .ltorg
