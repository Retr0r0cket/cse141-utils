// A sandbox (menu option 05_sandbox).
//
// Approach: main runs each job through `svc #0` with the job's address
// in r0, and gets back r0 = how it ended (0 returned, 1 faulted, 2 timed
// out) and r1 = what it returned. The SVC handler starts the job in
// Thread mode on its own stack, through PSP: it builds a hardware frame
// there that "returns" to the job, with LR = job_exit, saves main's
// r4-r11, starts SysTick as a 200,000-cycle timeout, and returns with
// EXC_RETURN 0xFFFFFFFD. main's own frame (from the SVC) stays on MSP,
// untouched, since the job never uses MSP.
//
// A job ends in one of three ways, and each lands in end_job, in Handler
// mode, with SP pointing at main's frame:
//   - it returns: to job_exit, which does `svc #1` (the job's frame on
//     PSP holds its r0, the result);
//   - it faults: HardFault (frame on PSP, by bit 2 of EXC_RETURN);
//   - it never finishes: the SysTick timeout fires.
// end_job stops SysTick, writes the outcome into main's stacked r0 and r1,
// restores main's r4-r11 (a job may change them) and returns with
// EXC_RETURN 0xFFFFFFF9 (Thread mode, MSP): the hardware pops main's
// frame and main carries on after its `svc #0`, whatever state the job
// left its own stack and registers in. A fault outside a job (on MSP)
// is a real failure: it stores a failure code and halts.
//
// The jobs: one that returns 55, one that loads from an unmapped address
// (a bus fault), one that loops forever, one that runs an undefined
// instruction after scribbling on r4-r11, then the first again, to show
// the sandbox still works after recovering. main checks every outcome
// and result, and that a value it keeps in r5 survives. r4 counts failed
// checks: 0x600D600D goes to 0x2000_0000 if it's 0, otherwise r4 does.
// Timing only decides when the timeout fires, which nothing depends on.

    .syntax unified
    .thumb

    .equ RESULT,    0x20000000
    .equ G,         0x20000010      // the sandbox's state:
    .equ ARMED,     0               //   1 while a job runs
    .equ SAVED,     4               //   main's r4-r7, then r8-r11
    .equ JOB_STACK, 0x20000300      // the top of the jobs' stack (MSP's above)
    .equ SYST_CSR,  0xE000E010      // RVR at +4, CVR at +8
    .equ TIMEOUT,   200000          // cycles a job may run: enough for slow memory (week 10)

    .equ RETURNED,  0
    .equ FAULTED,   1
    .equ TIMED_OUT, 2

    .text
    .global main
    .thumb_func
main:
    movs    r4, #0                  // failed checks
    ldr     r5, =0x5A5A0F0F         // must survive every job

    ldr     r0, =job_sum
    svc     #0
    cmp     r0, #RETURNED
    beq     1f
    adds    r4, r4, #1
1:
    cmp     r1, #55
    beq     2f
    adds    r4, r4, #1
2:
    ldr     r0, =job_bus_fault
    svc     #0
    cmp     r0, #FAULTED
    beq     3f
    adds    r4, r4, #1
3:
    ldr     r0, =job_forever
    svc     #0
    cmp     r0, #TIMED_OUT
    beq     4f
    adds    r4, r4, #1
4:
    ldr     r0, =job_scribble
    svc     #0
    cmp     r0, #FAULTED
    beq     5f
    adds    r4, r4, #1
5:
    ldr     r0, =job_sum
    svc     #0
    cmp     r0, #RETURNED
    beq     6f
    adds    r4, r4, #1
6:
    cmp     r1, #55
    beq     7f
    adds    r4, r4, #1
7:
    ldr     r0, =0x5A5A0F0F
    cmp     r5, r0
    beq     8f
    adds    r4, r4, #1
8:
    ldr     r1, =RESULT
    cmp     r4, #0
    bne     9f
    ldr     r0, =0x600D600D
    str     r0, [r1]
    b       done
9:
    str     r4, [r1]
done:
    udf     #0                      // halt

// ---- The jobs (run in Thread mode, on PSP) -------------------------------

    .thumb_func
job_sum:                            // 1 + 2 + ... + 10
    movs    r0, #0
    movs    r1, #10
1:
    adds    r0, r0, r1
    subs    r1, r1, #1
    bne     1b
    bx      lr

    .thumb_func
job_bus_fault:
    ldr     r0, =0x60000000         // nothing is mapped there
    ldr     r0, [r0]
    movs    r0, #99                 // never runs
    bx      lr

    .thumb_func
job_forever:
    b       job_forever

    .thumb_func
job_scribble:
    movs    r4, #0
    movs    r5, #0
    mov     r8, r5
    mov     r11, r5
    udf     #7                      // not the halt: a HardFault
    bx      lr

    .thumb_func
job_exit:                           // where a job returns to
    svc     #1

// ---- The sandbox (Handler mode, on MSP) ---------------------------------

    .global SVC_Handler
    .thumb_func
SVC_Handler:
    mov     r0, lr
    movs    r1, #4
    tst     r0, r1
    bne     svc_from_job
    // svc #0 from main: start the job at its r0
    ldr     r2, =G + SAVED
    stmia   r2!, {r4-r7}
    mov     r4, r8
    mov     r5, r9
    mov     r6, r10
    mov     r7, r11
    stmia   r2!, {r4-r7}
    ldr     r0, [sp, #0]            // the job
    ldr     r1, =JOB_STACK - 32     // its frame
    movs    r2, #0
    str     r2, [r1, #0]            // r0-r3, r12
    str     r2, [r1, #4]
    str     r2, [r1, #8]
    str     r2, [r1, #12]
    str     r2, [r1, #16]
    ldr     r2, =job_exit
    str     r2, [r1, #20]           // LR
    movs    r2, #1
    bics    r0, r2
    str     r0, [r1, #24]           // the return address: the job
    ldr     r2, =0x01000000
    str     r2, [r1, #28]           // xPSR: T
    msr     psp, r1
    // The timeout
    ldr     r2, =G
    movs    r0, #1
    str     r0, [r2, #ARMED]
    ldr     r2, =SYST_CSR
    movs    r0, #0
    str     r0, [r2]
    ldr     r0, =TIMEOUT - 1
    str     r0, [r2, #4]            // RVR
    movs    r0, #0
    str     r0, [r2, #8]            // CVR
    movs    r0, #3
    str     r0, [r2]                // ENABLE | TICKINT
    ldr     r0, =0xFFFFFFFD         // to the job: Thread mode, PSP
    bx      r0
svc_from_job:
    // svc #1 from job_exit: the job returned, its result in its stacked r0
    mrs     r2, psp
    ldr     r1, [r2, #0]
    movs    r0, #RETURNED
    b       end_job

    .global HardFault_Handler
    .thumb_func
HardFault_Handler:
    mov     r0, lr
    movs    r1, #4
    tst     r0, r1
    beq     real_fault              // not in a job
    movs    r0, #FAULTED
    movs    r1, #0
    b       end_job

    .global SysTick_Handler
    .thumb_func
SysTick_Handler:
    ldr     r2, =G
    ldr     r0, [r2, #ARMED]
    cmp     r0, #0
    bne     1f
    bx      lr                      // a tick from a job that already ended
1:
    mov     r0, lr
    movs    r1, #4
    tst     r0, r1
    beq     real_fault              // the timeout runs only during a job
    movs    r0, #TIMED_OUT
    movs    r1, #0
    // fall through

// end_job(r0 = how it ended, r1 = its result): back to main, after its
// svc #0, with those in its r0 and r1. SP points at main's frame.
end_job:
    ldr     r2, =SYST_CSR
    movs    r3, #0
    str     r3, [r2]                // stop the timeout
    ldr     r2, =G
    str     r3, [r2, #ARMED]
    str     r0, [sp, #0]
    str     r1, [sp, #4]
    ldr     r2, =G + SAVED + 16     // main's r8-r11
    ldmia   r2!, {r4-r7}
    mov     r8, r4
    mov     r9, r5
    mov     r10, r6
    mov     r11, r7
    ldr     r2, =G + SAVED          // main's r4-r7
    ldmia   r2!, {r4-r7}
    ldr     r0, =0xFFFFFFF9         // to main: Thread mode, MSP
    bx      r0

real_fault:
    ldr     r0, =0xBAD0FA17
    ldr     r1, =RESULT
    str     r0, [r1]
    udf     #0                      // halt

    .ltorg
