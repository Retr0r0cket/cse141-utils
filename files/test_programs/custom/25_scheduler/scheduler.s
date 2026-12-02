// A preemptive scheduler (menu option 01_scheduler).
//
// Approach: two tasks run in Thread mode, each on its own stack through
// PSP, and the SysTick handler switches between them every 20,000 cycles.
// main builds each task's first context by hand on its stack, as if the
// task had already been interrupted once: the eight words the hardware
// stacks (r0-r3, r12, LR, the task's entry as the return address, xPSR
// with only the T bit) and, below them, the eight registers the handler
// saves itself (r4-r11). Then it starts SysTick and waits.
//
// On each tick the handler saves r4-r11 of the running task under its
// hardware frame on PSP, records that PSP, picks the other task, restores
// that task's r4-r11 from its stack, points PSP at its hardware frame and
// returns with EXC_RETURN 0xFFFFFFFD (Thread mode, PSP), so the hardware
// pops the rest. The first tick interrupts main (on MSP), whose context
// is simply dropped. The handler also counts how often each task is
// switched in.
//
// Both tasks run the same code, told apart by their registers: task 0's
// r4-r11 start as 0x10-0x17, task 1's as 0x20-0x27. On every pass a task
// checks that its r4-r11 still hold their values (so each switch saved
// and restored the right ones), that it runs on PSP (CONTROL.SPSEL), and
// that SP lies within its own stack, then pushes and pops through that
// stack. A failed check stores a failure code at 0x2000_0000 and halts
// at once. Once both tasks have been switched in at least 3 times (each
// has run at least twice, and been resumed after preemption), the task
// that sees it stores 0x600D600D at 0x2000_0000 and halts. Nothing
// depends on the core's timing: only on the switches happening.
//
// Memory: task 1's stack is 0x2000_0100-0x2000_0200, task 0's
// 0x2000_0200-0x2000_0300, MSP's (main, handlers) 0x2000_0300-0x2000_0400.

    .syntax unified
    .thumb

    .equ RESULT,    0x20000000
    .equ G,         0x20000010      // the scheduler's state:
    .equ CUR,       0               //   the running task: 0, 1, or 2 (main)
    .equ SP0,       4               //   each task's saved SP (+4 * task)
    .equ RUNS0,     12              //   how often each was switched in
    .equ STACK0,    0x20000300      // the top of task 0's stack
    .equ STACK1,    0x20000200      // the top of task 1's stack
    .equ SYST_CSR,  0xE000E010      // RVR at +4, CVR at +8
    .equ SLICE,     20000           // cycles per time slice: longer than a switch takes, even with slow memory (week 10)

    .text
    .global main
    .thumb_func
main:
    ldr     r3, =G
    movs    r0, #2
    str     r0, [r3, #CUR]          // main is running
    movs    r0, #0
    str     r0, [r3, #RUNS0]
    str     r0, [r3, #RUNS0 + 4]

    ldr     r0, =STACK0 - 64
    movs    r1, #0x10
    bl      make_context
    str     r0, [r3, #SP0]
    ldr     r0, =STACK1 - 64
    movs    r1, #0x20
    bl      make_context
    str     r0, [r3, #SP0 + 4]

    ldr     r2, =SYST_CSR
    movs    r0, #0
    str     r0, [r2]                // stopped while it's set up
    ldr     r0, =SLICE - 1
    str     r0, [r2, #4]            // RVR
    movs    r0, #0
    str     r0, [r2, #8]            // CVR: reload now
    movs    r0, #3
    str     r0, [r2]                // ENABLE | TICKINT

    // The first tick never comes back here. If it doesn't come, fail
    // (after about 4 million cycles at the fastest, far past the first slice).
    ldr     r1, =0x100000
1:
    subs    r1, r1, #1
    bne     1b
    ldr     r0, =0xBAD0001C         // SysTick never switched to a task
    b       report

// make_context(r0 = where its SP will point, r1 = its r4): the context a
// task starts from, at r0: r4-r11 = r1 .. r1 + 7, then a hardware frame
// that "returns" to task with r0-r3, r12 and LR zero. Keeps r0 and r3.
    .thumb_func
make_context:
    movs    r2, #0
1:
    str     r1, [r0, r2]            // r4-r11
    adds    r1, r1, #1
    adds    r2, r2, #4
    cmp     r2, #32
    bne     1b
    movs    r1, #0
2:
    str     r1, [r0, r2]            // r0-r3, r12, LR
    adds    r2, r2, #4
    cmp     r2, #56
    bne     2b
    ldr     r1, =task
    movs    r2, #1
    bics    r1, r2                  // the return address, without the Thumb bit
    str     r1, [r0, #56]
    ldr     r1, =0x01000000         // xPSR: T
    str     r1, [r0, #60]
    bx      lr

// The task: both run this, on their own stacks, with their own r4-r11.
    .thumb_func
task:
    // r4-r11 still hold r4 + 0 .. r4 + 7
    mov     r0, r5
    subs    r0, r0, r4
    cmp     r0, #1
    bne     bad_regs
    mov     r0, r6
    subs    r0, r0, r4
    cmp     r0, #2
    bne     bad_regs
    mov     r0, r7
    subs    r0, r0, r4
    cmp     r0, #3
    bne     bad_regs
    mov     r0, r8
    subs    r0, r0, r4
    cmp     r0, #4
    bne     bad_regs
    mov     r0, r9
    subs    r0, r0, r4
    cmp     r0, #5
    bne     bad_regs
    mov     r0, r10
    subs    r0, r0, r4
    cmp     r0, #6
    bne     bad_regs
    mov     r0, r11
    subs    r0, r0, r4
    cmp     r0, #7
    bne     bad_regs
    lsrs    r1, r4, #4              // 1 for task 0, 2 for task 1
    cmp     r1, #1
    beq     1f
    cmp     r1, #2
    bne     bad_regs
1:
    // On PSP
    mrs     r0, control
    movs    r2, #2
    tst     r0, r2
    beq     bad_stack
    // SP within this task's stack: top = 0x2000_0400 - 0x100 * r1
    lsls    r1, r1, #8
    ldr     r0, =0x20000400
    subs    r0, r0, r1              // the top
    mov     r2, sp
    cmp     r2, r0
    bhi     bad_stack
    subs    r0, #255
    subs    r0, #1                  // the bottom
    cmp     r2, r0
    bls     bad_stack
    // Through the stack and back (a switch may come in between)
    push    {r4-r7}
    pop     {r0-r3}
    cmp     r0, r4
    bne     bad_stack
    cmp     r3, r7
    bne     bad_stack
    // Done once both have been switched in 3 times
    ldr     r3, =G
    ldr     r0, [r3, #RUNS0]
    cmp     r0, #3
    blo     task
    ldr     r0, [r3, #RUNS0 + 4]
    cmp     r0, #3
    blo     task
    ldr     r0, =0x600D600D
    b       report
bad_regs:
    ldr     r0, =0xBAD0BEEF         // a task's registers changed
    b       report
bad_stack:
    ldr     r0, =0xBAD05AC0         // not on its own stack, or it changed
report:
    cpsid   i                       // no more switches
    ldr     r1, =RESULT
    str     r0, [r1]
    udf     #0                      // halt

// The scheduler. Handler mode, on MSP; uses r0-r3 (stacked by the
// hardware) and r4-r11 only once the running task's are saved.
    .global SysTick_Handler
    .thumb_func
SysTick_Handler:
    ldr     r3, =G
    ldr     r2, [r3, #CUR]
    cmp     r2, #2
    beq     first                   // main: nothing to save
    // Save r4-r11 under the hardware frame
    mrs     r0, psp
    subs    r0, #32
    stmia   r0!, {r4-r7}
    mov     r4, r8
    mov     r5, r9
    mov     r6, r10
    mov     r7, r11
    stmia   r0!, {r4-r7}
    subs    r0, #32
    lsls    r1, r2, #2
    adds    r1, r3, r1
    str     r0, [r1, #SP0]
    movs    r1, #1
    eors    r2, r1                  // the other task
    b       switch
first:
    movs    r2, #0
switch:
    str     r2, [r3, #CUR]
    lsls    r1, r2, #2
    adds    r1, r3, r1
    ldr     r0, [r1, #RUNS0]
    adds    r0, r0, #1
    str     r0, [r1, #RUNS0]
    // Restore its r4-r11; PSP to its hardware frame
    ldr     r0, [r1, #SP0]
    adds    r0, #16
    ldmia   r0!, {r4-r7}
    mov     r8, r4
    mov     r9, r5
    mov     r10, r6
    mov     r11, r7
    subs    r0, #32
    ldmia   r0!, {r4-r7}
    adds    r0, #16
    msr     psp, r0
    ldr     r0, =0xFFFFFFFD         // to Thread mode, on PSP
    bx      r0

    .ltorg
