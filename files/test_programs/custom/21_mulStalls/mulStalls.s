@ Where MULS waits for an operand, and where it doesn't (week 9): a timing
@ test, with the timing of the MUL that landed: candidate 1's (w9/mul-share,
@ in week9 at 201251c), which stalls like a register LSL. Candidate 2's
@ (w9/mul-dsp, c6a7c8d) is the same, so it passes on both.
@
@ Each case below runs between two reads of the cycle counter's COUNT, and
@ its cycles (the second read minus the first) must be exactly the number in
@ its `end` line. Those numbers are candidate 1's, at zero memory waits; the
@ stalls they imply are in the table. A wrong stall changes a case's count,
@ and the case that changed says where.
@
@ It can't be pinned by the .pcs: check-program drops bubbles and folds an
@ instruction held in execute into one line, so a .pcs is the same with any
@ timing. Instead, nothing here branches on the counts. Each case ORs
@ (cycles - expected) into r9, and at the end one LED write reports two things:
@
@   LED 0: every case took at least its cycles (no OR'd difference is
@          negative: r9's bit 31 is 0). Memory waits only add cycles, so this
@          holds on any memory, and a missing stall still breaks it.
@          mulStalls.led_on asks for LED 0, so it passes with waits too
@          (week 10's slow memory, +MEM_WAITS).
@   LED 1: every case took exactly its cycles (r9 is 0). Only true when
@          memory never waits: check it by hand there (`just test-program
@          custom/21_mulStalls` with MEM_PROFILE=none, build/sim/mulStalls.leds
@          shows `write 00000003`).
@
@ The .pcs (from the golden model) and .results.dmem (each case's product,
@ also the golden model's) don't depend on timing either.
@
@ Each case is 8 bytes of SRAM from 0x20000000: the product (checked) and
@ the cycles it took (not checked; there to see which case is off).
@
@ Case  What                                         Instrs  Cycles  Waits
@   0   two independent MULS (the baseline)             2       4      0
@   1   Rn made just ahead (ADDS)                       2       5      1
@   2   Rdm made just ahead                             2       5      1
@   3   MULS r2, r2, r2, with r2 made just ahead        2       5      1
@   4   Rn made 2 ahead                                 3       5      0
@   5   Rn made 3 ahead                                 4       6      0
@   6   a MUL's result as the next MUL's Rdm            2       5      1
@   7   a MUL's result as the next MUL's Rn             2       5      1
@   8   Rn loaded just ahead                            2       7      3
@   9   Rdm loaded just ahead                           2       7      3
@  10   Rn loaded 2 ahead                               3       7      2
@  11   Rn loaded 3 ahead                               4       7      1
@  12   the result used at once by ADDS                 2       4      0
@  13   the result as a store's data, at once           2       4      0
@  14   the result as a store's base, at once           2       4      0
@  15   the result as a load's base, at once            2       4      0
@  16   the result as a register shift's amount         2       5      1
@  17   the result as a register shift's data           2       5      1
@  18   a register shift's result as Rdm, at once       2       5      1
@  19   MULS, then an independent register shift        2       4      0
@  20   BEQ on the MUL's Z at once, CMP, BNE taken      4      10      4
@  21   a counted loop: MULS / SUBS / BNE, 4 times     12      26     12
@  22   control: ADDS made just ahead, into ADDS        2       4      0
@  23   control: Rn loaded just ahead, into ADDS        2       7      3
@  24   control: Rn loaded 3 ahead, into ADDS           4       7      1
@
@ Cycles counts from the first COUNT read to the second, so it's the case's
@ instructions, plus 2 for the reads, plus the waits. Cases 22-24 aren't MULs:
@ they show what any instruction waits for there (a load's result is late
@ for anything 1-3 behind it; an ALU result isn't, for an ALU op). So MUL's
@ own waits are 1 for an operand made just ahead by an ALU op, a MUL or a
@ register shift (cases 1-3, 6, 7, 18), none from 2 ahead (4, 5) and none
@ for the instructions using its result (12-15, 19), but a register shift's
@ amount or data made by a MUL just ahead waits 1, as it does after an ALU
@ op (16, 17).
@
@ If a later change moves load or branch timing (not MUL's), cases 8-11, 20,
@ 21, 23 and 24 change with it: run it on that core, read the cycles from
@ build/sim/mulStalls.after.dmem (each case's second word), check the MUL
@ waits are still as above, and update the CYC values.

    .syntax unified
    .thumb

@ Each case's cycles, candidate 1 (week9) at zero waits.
    .equ  CYC0, 4
    .equ  CYC1, 5
    .equ  CYC2, 5
    .equ  CYC3, 5
    .equ  CYC4, 5
    .equ  CYC5, 6
    .equ  CYC6, 5
    .equ  CYC7, 5
    .equ  CYC8, 7
    .equ  CYC9, 7
    .equ  CYC10, 7
    .equ  CYC11, 7
    .equ  CYC12, 4
    .equ  CYC13, 4
    .equ  CYC14, 4
    .equ  CYC15, 4
    .equ  CYC16, 5
    .equ  CYC17, 5
    .equ  CYC18, 5
    .equ  CYC19, 4
    .equ  CYC20, 10
    .equ  CYC21, 26
    .equ  CYC22, 4
    .equ  CYC23, 7
    .equ  CYC24, 7

@ The operands, kept in high registers so each case starts from the same ones
@ with no loads: r8 = A, r10 = B, r11 = C, r12 = D, lr = the data block.
    ldr   r0, =0x12345678
    mov   r8, r0
    ldr   r0, =0x9abcdef1
    mov   r10, r0
    movs  r0, #7
    mov   r11, r0
    movs  r0, #3
    rsbs  r0, r0, #0        @ -3
    mov   r12, r0
    ldr   r1, =0x20000300   @ the data block (above the results)
    mov   lr, r1
    ldr   r0, =0x0badf00d   @ M, for the loads
    str   r0, [r1, #0]
    movs  r0, #0
    mov   r9, r0            @ r9: (cycles - expected), ORed over every case
    movs  r4, #32
    lsls  r4, r4, #24       @ r4 = 0x20000000: the results, 8 bytes a case
    ldr   r7, =0x40002000   @ COUNT
    b     cases
    .ltorg
cases:

@ Every case's operands, then two NOPs, so nothing before the case is still
@ in flight: r2 = A, r3 = B, r5 = C, r6 = D, r1 = the data block.
    .macro operands
    mov   r6, r12
    mov   r5, r11
    mov   r3, r10
    mov   r2, r8
    mov   r1, lr
    .inst.n 0xbf00
    .inst.n 0xbf00
    .endm

    .macro begin
    ldr   r0, [r7]          @ COUNT before
    .endm

@ The case's cycles must be \cycles; \reg holds its product.
    .macro end cycles, reg
    ldr   r1, [r7]          @ COUNT after
    subs  r1, r1, r0
    str   r1, [r4, #4]      @ the cycles, to see (not checked)
    subs  r1, #\cycles
    mov   r0, r9
    orrs  r0, r1
    mov   r9, r0
    str   \reg, [r4, #0]    @ the product
    adds  r4, #8
    .endm

@ 0. Two independent MULS (the baseline)
    operands
    begin
    muls  r2, r3, r2
    muls  r5, r6, r5
    end   CYC0, r2

@ 1. Rn made just ahead
    operands
    begin
    adds  r3, r3, #1
    muls  r2, r3, r2
    end   CYC1, r2

@ 2. Rdm made just ahead
    operands
    begin
    adds  r2, r2, #1
    muls  r2, r3, r2
    end   CYC2, r2

@ 3. MULS r2, r2, r2, with r2 made just ahead
    operands
    begin
    adds  r2, r2, #3
    muls  r2, r2, r2
    end   CYC3, r2

@ 4. Rn made 2 ahead
    operands
    begin
    adds  r3, r3, #1
    movs  r5, #9
    muls  r2, r3, r2
    end   CYC4, r2

@ 5. Rn made 3 ahead
    operands
    begin
    adds  r3, r3, #1
    movs  r5, #9
    movs  r6, #5
    muls  r2, r3, r2
    end   CYC5, r2

@ 6. A MUL's result as the next MUL's Rdm
    operands
    begin
    muls  r2, r3, r2
    muls  r2, r5, r2
    end   CYC6, r2

@ 7. A MUL's result as the next MUL's Rn
    operands
    begin
    muls  r3, r5, r3
    muls  r2, r3, r2
    end   CYC7, r2

@ 8. Rn loaded just ahead
    operands
    begin
    ldr   r3, [r1, #0]
    muls  r2, r3, r2
    end   CYC8, r2

@ 9. Rdm loaded just ahead
    operands
    begin
    ldr   r2, [r1, #0]
    muls  r2, r3, r2
    end   CYC9, r2

@ 10. Rn loaded 2 ahead
    operands
    begin
    ldr   r3, [r1, #0]
    movs  r5, #9
    muls  r2, r3, r2
    end   CYC10, r2

@ 11. Rn loaded 3 ahead
    operands
    begin
    ldr   r3, [r1, #0]
    movs  r5, #9
    movs  r6, #5
    muls  r2, r3, r2
    end   CYC11, r2

@ 12. The result used at once by ADDS
    operands
    begin
    muls  r2, r3, r2
    adds  r5, r2, r5
    end   CYC12, r5

@ 13. The result as a store's data, at once (to 0x20000304, checked)
    operands
    begin
    muls  r2, r3, r2
    str   r2, [r1, #4]
    end   CYC13, r2

@ 14. The result as a store's base, at once: 0x10000180 * 2 = the data block
    operands
    ldr   r2, =0x10000180
    movs  r3, #2
    .inst.n 0xbf00
    .inst.n 0xbf00
    begin
    muls  r2, r3, r2
    str   r6, [r2, #8]      @ D to 0x20000308
    end   CYC14, r2

@ 15. The result as a load's base, at once
    operands
    ldr   r2, =0x10000180
    movs  r3, #2
    .inst.n 0xbf00
    .inst.n 0xbf00
    begin
    muls  r2, r3, r2
    ldr   r5, [r2, #0]      @ M
    end   CYC15, r5

@ 16. The result as a register shift's amount, at once: 3 * 3 = 9
    operands
    movs  r2, #3
    movs  r3, #3
    .inst.n 0xbf00
    .inst.n 0xbf00
    begin
    muls  r2, r3, r2
    lsls  r5, r2            @ C << 9
    end   CYC16, r5

@ 17. The result as a register shift's data, at once
    operands
    begin
    muls  r2, r3, r2
    lsls  r2, r5            @ (A * B) << 7
    end   CYC17, r2

@ 18. A register shift's result as Rdm, at once
    operands
    begin
    lsls  r2, r5            @ A << 7
    muls  r2, r3, r2
    end   CYC18, r2

@ 19. MULS, then an independent register shift
    operands
    begin
    muls  r2, r3, r2
    lsls  r6, r5            @ D << 7
    end   CYC19, r2

@ 20. BEQ on the MUL's Z at once (not taken), then CMP and BNE (taken)
    operands
    begin
    muls  r2, r3, r2
    beq   1f
    cmp   r2, r5
    bne   2f
1:
    udf   #1                @ never runs
2:
    end   CYC20, r2

@ 21. A counted loop, 4 times: A * B^4
    operands
    movs  r5, #4
    .inst.n 0xbf00
    .inst.n 0xbf00
    begin
3:
    muls  r2, r3, r2
    subs  r5, #1
    bne   3b
    end   CYC21, r2

@ 22. Control, not a MUL: ADDS made just ahead, into ADDS
    operands
    begin
    adds  r3, r3, #1
    adds  r2, r3, r2
    end   CYC22, r2

@ 23. Control: Rn loaded just ahead, into ADDS
    operands
    begin
    ldr   r3, [r1, #0]
    adds  r2, r3, r2
    end   CYC23, r2

@ 24. Control: Rn loaded 3 ahead, into ADDS
    operands
    begin
    ldr   r3, [r1, #0]
    movs  r5, #9
    movs  r6, #5
    adds  r2, r3, r2
    end   CYC24, r2

@ LED 0 if no case was short (r9's bit 31 clear), LED 1 if every case was
@ exact (r9 == 0). No branch, so the PCs are the same whatever the counts.
    mov   r0, r9
    lsrs  r1, r0, #31       @ 1 if some case took fewer cycles than it should
    movs  r3, #1
    eors  r1, r3            @ LED 0: none did
    movs  r3, #0
    rsbs  r0, r0, #0        @ C = 1 only if r9 was 0
    adcs  r3, r3            @ r3 = C
    lsls  r3, r3, #1        @ LED 1: every case exact
    orrs  r1, r3
    ldr   r2, =0x40001000   @ the LEDs
    str   r1, [r2, #0]
    udf   #0                @ halt

    .ltorg
