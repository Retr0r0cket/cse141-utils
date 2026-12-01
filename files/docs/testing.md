# Testing

There are five layers of tests. The test programs (course, custom, stress) run on the whole
system; the AHB-Lite suite runs them again with wait states, under a bus protocol checker; random
programs are compared against a golden model; unit testbenches check single parts exhaustively
or against a model; and `just test-all` runs everything with one summary.

The golden model is the backbone: `tools/testing/model/golden_model.py`, written from the ARM architecture's
rules rather than from our RTL, so a test built on it doesn't share the core's mistakes. The
expected outputs of the stress programs and of `custom/21_mulStalls` come from it. The rest of
our own are worked out by hand: the exception, interrupt and MUL programs, in
`tools/testing/generate/generate_programs.py custom` or in their headers. The exception is `custom/01`–`08`, which predate
the model (week 4). The model is itself checked (`tools/testing/model/check_golden_model.py`) against every program with a
`.pcs` whose expected files it didn't make, and MULS against hand-computed cases. Programs with
only a `.results.dmem` aren't part of that check.

## `just test-all`

`tools/testing/run/test_all.sh [--quick | --netlist-only] [--fuzz N] [--netlist-fuzz N] [--seed S] [--jobs N]` runs these steps,
in parallel (every core by default; `--jobs 1` is serial): steps 1 to 4 and the synthesis run in the
background while the others take turns. Don't change `test_programs/` or `rtl/` during a run. A second run, in any
worktree, waits its turn and says for what (`run_exclusive.sh`). Each
step's output goes to `build/test-all/<step>.log`, and the summary lists PASS or FAIL for each.
It exits 1 if anything fails.

| # | Step | What it checks |
|---|---|---|
| 1 | lint | `just lint cpu_core` (Verilator `-Wall`) |
| 2 | golden model | `tools/testing/model/check_golden_model.py`: the ISS agrees with the `.pcs`, `.after.dmem` and `.bus` of every program with a `.pcs` whose expected files it didn't make; `custom/21_mulStalls`'s files (made by the ISS) still match its output; and it gets 10 hand-computed MULS products right (20 runs). The stress programs are skipped (step 3 checks them) |
| 3 | stress up to date | `tools/testing/generate/generate_programs.py stress --check`: `test_programs/stress/` is exactly what the generator makes |
| 4 | unit tests | `alu_tb`, `fetch_tb`, `decode_tb`, `peripherals_tb` (below); each prints `PASSED` |
| 5 | test programs (RTL) | `tools/testing/run/run_test_programs.py` (the course's own checks): every program passes, and the public total is within budget |
| 6 | reset and rerun | `run_test_programs.py --restart`: every program (not `submit/`): run, reset, run again, same outputs |
| 7 | AHB-Lite, with waits (RTL) | `tools/testing/run/run_test_programs.py --ahb --waits '0 50' --seeds 1` (below) |
| 8 | random programs (RTL) | `tools/testing/fuzz/fuzz_random_programs.py --ref iss`, 500 programs by default |
| 9 | netlist | a fresh synthesis, then `run_test_programs.py --netlist`: every program on the synthesized core |
| 10 | AHB-Lite, with waits (netlist) | step 7 on the synthesized core (`--netlist`) |
| 11 | random programs (netlist) | the same fuzzing on the netlist's simulator (`--dut-exe`), 200 by default |

`--quick` skips the synthesis and steps 9 to 11; `--netlist-only` runs only those. The grading needs every test to pass in
RTL **and** on the netlist, so run the full suite before submitting.

The course's `just synthesize` (and `test-programs-synth`, `area`, `fmax`) runs `scripts/synth.tcl`
with `--tcl-scriptfile`, which needs a yosys built with Tcl. Homebrew's OSS CAD Suite yosys has no
Tcl, and stops at once with "Option 'tcl-scriptfile' does not exist" (check with
`yosys -h | grep tcl`). On such a machine use `just fpga area`, which runs the same
synthesis commands with `yosys -p`, or `just testing programs --netlist [program]`, which
synthesizes first if the netlist is older than the RTL.

## Test programs (`test_programs/`)

Each program is a folder `NN_name/` holding `name.imem` and its expected files. `just
check-program` compares:

- `.pcs`: every instruction that reaches execute, in order (repeats merged).
- `.after.dmem`: SRAM at the halt.
- `.bus`: stores, and device loads, in order. Normal loads and fetches are ignored.
- `.mem_sizes` (optional): `CODE_SIZE=N`, `SRAM_SIZE=N`.
- `.results.dmem`: only the SRAM words listed (C programs, interrupt programs, `submit/`).

Since week 8, every program starts with the vector table: the core resets by loading SP from
word 0 and the PC from word 1. Our generated and hand-made programs (`stress`, `custom`, the
random programs; not the `.s` ones, which `just assemble` links after the course's
`startup/vectors.s`) share one layout, from `tools/testing/generate/program_builder.py`: SP = `0x2000_0400`, Reset =
`0x50`, and every other vector pointing at a `udf #0` stub at `0x4c`. An exception a program
didn't expect therefore halts at once, and the `.pcs` check fails, instead of the run hanging
until the cycle limit.

| Folder | Where it comes from | What it's for |
|---|---|---|
| `level0`–`level8` | the course (public) | the graded assembly programs; `level8` takes exceptions (SVC, UDF, bus errors, unaligned accesses, EPSR.T, special registers) |
| `c` | the course | compiled C programs (peripherals, the counter, SysTick) |
| `interrupts` | the course | interrupt programs, checked like C programs (no `.pcs`); `01_latency` gives the core's worst interrupt latency, and `.irqs` files drive IRQ0 and IRQ2 |
| `benchmarks` | the course | the programs with cycle budgets (`.budget`, `.fwd_cycles`) |
| `custom` | ours | prefetch stress, loads during fetch's start-up, running off the end of Code, BL backwards, ADD PC onto a B, branch corner cases, a saved random program; week 9's IT and misc-control faults and the interrupts around hints and barriers (`09`–`13`), and MUL: candidate 1's quick checks (`14_mulBasics`, `15_mulHazards`), a C program, its stalls, and MUL with exceptions (`20`–`22`, below); `16_mulOperands`, `17_mulFaults`, `18_hintState`, `19_barrierFaults` and `24_barrierBusErrors` (MUL operands and results the others don't pair, MUL around faults, hints and barriers changing no state on MSP, PSP and in a handler, and next to faults; the last is left out of the AHB-Lite suite, whose checker forbids bus errors); MRS MSP/PSP straight after each way SPSEL changes (`23_mrsAfterSpsel`, self-checking, built from its `.s` with `just assemble`) |
| `stress` | `tools/testing/generate/generate_programs.py stress` | directed programs for every datapath (below) |
| `custom/25`–`29` | ours | week 8's menu programs, moved from `submit/exceptions/` (below); `just assemble` after a change |

### The menu programs (`custom/25`–`29`)

Week 8's submissions. Each is a folder `NN_name/` with `name.s` and its `.imem`, which is committed:
run `just assemble` after changing the `.s`. Each one passes when it halts with `0x600D600D`
at `0x2000_0000` (its `.results.dmem`), and its menu entry asked for more. Each
must fit in 1 KiB and halt within 10,000 cycles on any core, so none depends on our timing.

| Program | How it checks itself |
|---|---|
| `25_scheduler` | Two tasks on their own PSP stacks, switched by SysTick. Every pass checks the task's r4–r11, CONTROL.SPSEL and that SP is inside its own stack. It passes once each task has been switched in 3 times. |
| `26_syscalls` | SVC services chosen by the immediate, with arguments and results |
| `27_emulate` | UDF `#1`–`#3` (multiply, popcount, max), done by the HardFault handler; the next instruction runs exactly once and the flags survive |
| `28_measure` | Four intervals from cycle-counter reads, each checked to be 1–100 cycles. On our core every result equals the trace (latency 15, return 14, SVC 28, CPSIE 17). |
| `29_sandbox` | Jobs on a PSP stack that return, fault (bus error, UDF) or loop forever (SysTick timeout). Every outcome lands back in main, with main's r4–r11 restored. |

To check 28_measure against the truth after a change, compare its four words in
`build/sim/measure.after.dmem` with the intervals in `build/sim/measure.trace` (`pc` per cycle),
and with the testbench's `IRQ_LATENCY irq1` line.

### Stress programs (`tools/testing/generate/generate_programs.py stress`)

There are 48 programs, built with `tools/testing/generate/program_builder.py` (with the vector table above), with
expected outputs from the golden model. Every program saves each result, and the flags, to SRAM. The flags are captured with
branches over flag-neutral moves, so `.after.dmem` checks all of them.

Programs 01–43 are numbered in the order of `PROGRAMS`. Week 9's have fixed numbers
(`WEEK9` in the generator: 44 `hints`, 45 `barriers`, and 46–48 for MUL, which arrive with the MUL
branch), because they come from different branches, and one landing first mustn't renumber
another.

| Programs | What they cover |
|---|---|
| `aluAdds` … `aluCmn` | ADDS, SUBS, ADCS, SBCS, CMP, CMN on every pair of edge values: result and NZCV |
| `aluImm` | ADDS/SUBS `#imm3` and `#imm8`, CMP and MOVS `#imm8`, RSBS, on edge values |
| `logicAnds` … `logicTst` | ANDS, ORRS, EORS, BICS, MVNS, TST: N and Z set, C and V kept (from both starting states) |
| `shiftLsls` … `shiftRors` | Register shifts at every amount edge (0, 32, past 32, Rm past 255), C kept or set |
| `shiftLslsImm` … `shiftAsrsImm` | Immediate shifts by every amount (LSLS `#0` is MOVS; LSRS/ASRS `#0` mean 32) |
| `extend` | SXTH, SXTB, UXTH, UXTB, REV, REV16, REVSH on edge and sign-boundary values |
| `memory` | Every store and load size, every alignment, register and immediate offsets: byte lanes in and out, sign extension |
| `literal` | ADR and LDR literal from either half of a word (PC reads as `Align(PC + 4, 4)`) |
| `forwardAlu`, `forwardLoad` | Each ALU or load result used 1–4 instructions later as A, B, store data, shift amount, shift data, address offset, compare, MOV. For loads the destination is poisoned first, so a stale value can't pass. |
| `branches` | All 14 conditions against 8 flag states, taken and not, forward, and backward loops |
| `calls` | BL forwards and back from both halves of a word, returns by BX LR and MOV PC, ADD PC jump tables, BX to computed (and upper-half) addresses |
| `peripherals` | LED writes and reads (with their APB wait) used right away; the counter's CLEAR |
| `fetch` | 16 stores then 16 loads back to back (fetch starved of the bus), then BLs from both halves of words |
| `haltAfterStore`, `haltAfterDeviceLoad`, `haltAfterBranch`, `haltInCall` | A halt right after a store, after a device load, at a branch target (halts on the wrong path), inside a call |
| `busBackToBack` | Loads and stores with nothing between: stores of different data back to back (a waited store's data must hold while the next one's address waits), sizes mixed on one word, store then load, LEDs and SRAM interleaved, stores right after taken branches |
| `leds` | All 64 LED values with junk above bit 5 (which reads back as 0); writes and reads at other offsets in the LEDs' 4 KB (it's all one register); a read used right away as an address offset and in a compare |
| `counter` | The cycle counter: CLEAR then COUNT, two reads back to back, a 100-iteration loop, writes to COUNT and to empty offsets ignored, CLEAR and empty offsets read 0, a CLEAR written with a nonzero value |
| `stackSpRelative` | SP at reset; LDR/STR `[SP, #imm]` for every Rt over the whole offset range; ADD Rd, SP, `#imm`; ADD/SUB SP, `#imm`; ADD SP, Rm and ADD Rd, SP; SP (and r6, loaded back through the stack) used right after it's written |
| `stackPushPop` | PUSH of every register alone, LR, random lists and all nine; POP of random lists; values made by an ALU op, a load or MOV SP right before a PUSH; POP results used right away; PUSH then POP and POP then PUSH, back to back |
| `stackPopPc` | PUSH `{..., lr}` / POP `{..., pc}`: POP `{pc}` alone, POP `{r0, r4-r7, pc}` restoring r6 (used right after), recursion 11 and 12 deep, calls from both halves of a word, BLX, POP `{pc}` of a pushed address, traps after each POP |
| `stackLdmStm` | STM/LDM with every base and random lists (write-back, word order); STM with its base lowest (stores the old value); LDM with its base in the list, in each position (no write-back); all eight; the base and data made right before; LDM used right away; STM then LDM back to back; over the LED register (device waits) |
| `memoryStoreRegister` | STR/STRH/STRB `[Rn, Rm]` with the data, base, offset or all three made by an ALU op or a load 1 to 3 instructions before (the third register read); offsets that need all 32 bits of Rm |
| `haltAfterPush`, `haltAfterPopPc` | A halt right after a PUSH (every store happens), and at the return target of a POP `{r0, pc}` |
| `hints` (44) | Every hint `bf00`–`bff0` back to back from either halfword, and each alone; values, loads and flags forwarded across 1–3 hints (as A, B, store data, shift amount, address offset, compare, and flags to a B<cond>); hints as the targets of B, B<cond> (forward and backward), BL, its return and BX, and in taken branches' shadows; YIELD/WFE/WFI/SEV in a loop, SEV between SUBS and BNE; between a store and a load; WFI right before the halt |
| `barriers` (45) | DMB, DSB and ISB with all 16 options, each alone at both halfwords (at an upper one it spans two words), and all 48 back to back; the same forwarding, branch-target and shadow cases as `hints`; between a store and a load of each size, and between two stores; around LED accesses (APB waits); in a loop with an ISB at its top and a DMB between SUBS and BNE; DMB, DSB, ISB right before the halt |
| `mul` (46) | MULS on `EDGES` × `EDGES` (0, 1, −1, `0x8000_0000`, `0x7FFF_FFFF`, squares, products past 32 bits) from both C/V presets, with NZCV after (C and V kept); more overflows; Rn = Rdm |
| `mulForward` (47) | Every register as Rn and as Rdm; each operand made 1–4 ahead by an ALU op, a load, a shift or a MUL; the product used at once (ADD, store data, base, offset, CMP, B<cond> on N and Z, ADCS and BVC on the kept C and V); MUL loops |
| `mulShifts` (48) | MUL right before and right after every register shift and LSLS, LSRS, ASRS `#imm`, dependent either way, from both presets (candidate 1 shared the left shifter's DSP) |

The `counter` program reads COUNT, whose value depends on timing. It checks each value against a
range in the program (at least 200 after a 200-instruction loop, for example), runs a trap if
it's out of range, and stores only a marker. So its outputs are the same for any core, and for
any wait states. The golden model gives COUNT a stand-in value (two cycles per instruction since
the last CLEAR) for these programs only. Everywhere else, a read of COUNT is still an error.

A failed check jumps to a `UDF #1`. The core doesn't halt on that, and the ISS refuses it, so a
generator bug shows up as an error.

The generator writes files in place and only rewrites changed ones. Deleting and remaking the
folder made iCloud's Desktop & Documents sync leave empty `NN_name 2` copies behind, which then
"failed".

### Week 9: the hints and the barriers

What ARMv6-M asks (A5.2.5, A5.3.4, A6.7.21/22/57/75/76/77):

- **The hints** `bfX0` (NOP, YIELD, WFE, WFI, SEV, and the unallocated `bf50`–`bff0`) may all do
  nothing on a core without sleep or event hardware, and on ours they're NOPs.
- **`bfXY` with Y ≠ 0** is IT, which ARMv6-M doesn't have, so it's undefined: a HardFault.
- **DMB** (`f3bf 8f5x`) and **DSB** (`f3bf 8f4x`) execute as SY whatever the option x. Nothing is
  reordered here, so they do nothing.
- **ISB** (`f3bf 8f6x`) refetches what follows (week 8).
- **The group's other ops** (`8f0x`–`8f3x`, `8f7x`–`8ffx`) are undefined: HardFaults.

The golden model treats every hint, DMB, DSB and ISB as a NOP, counted once at its first halfword
for the 32-bit ones, like BL. An ISB's refetch can't be seen in the results. It raises `Unmodeled`
at IT and at the undefined misc-control ops, as at any fault. So `stress/44_hints` and
`45_barriers` come from the model, like every other stress program.

The faults and the interrupts are handwritten programs in `custom/`, checked on `.results.dmem`,
since the model has no exceptions. Each `.s` header says what it checks:

| Program | What it checks |
|---|---|
| `09_itFaults` | 19 IT encodings (every opA and every opB nibble; `bf01`, `bf08`, `bf18`, `bfe8`, `bfff`), at both halfwords. Each is a HardFault whose stacked return address is the IT's own; the handler logs it and returns past it. The instruction after each runs once, unconditionally (flags chosen so a real IT NE would skip it), and r0–r3, r12 and the flags survive. |
| `10_miscControlFaults` | 17 undefined `f3bf 8fxx` ops (0–3 and 7–15, including `8f3f` and `8f70` either side of DSB–ISB), each right after a real DSB, DMB or ISB, which mustn't fault. Both halfwords. The handler steps 4 bytes. |
| `11_wfiWake` | WFI and WFE in wait loops, each ended by an interrupt whose handler sets a flag: IRQ0 (a pulse at the WFI's 4th time in execute), IRQ2 (held until its handler starts), SysTick (handler turns it off) and the counter's IRQ1 (handler clears MATCH, then a DSB before the return). Every loop has a timeout; every handler must run exactly once. |
| `12_barriersInHandlers` | DMB, DSB and ISB inside SVC, IRQ0 and HardFault handlers: between a store and a load, after an LED store, before a load used at once, right before returns by BX LR and by POP `{pc}`, and right before an SVC and right after each return. Main's registers and flags must be back. |
| `13_irqAtHints` | IRQ0 or IRQ2 raised at each hint and barrier (and 1 or 2 cycles after, for WFI and ISB), at the instruction before a WFI, at a WFI that's a branch target, both at once at a WFI, and CPSID I / WFI / CPSIE I / ISB with the interrupt held pending until CPSIE. The flag-neutral ADDs around each must each run once. |

None of them depends on timing: they pass with any waits (and with `test-program-restart`), and
on any core that gets the exceptions right. Their `.results.dmem` and `.irqs` hold addresses
(where an interrupt is raised, a faulting instruction's), which `tools/testing/generate/generate_programs.py custom` takes
from each program's ELF symbols. Run it after changing any of these `.s` files.

Writing them by hand needs two things about GNU as with `-mcpu=cortex-m0`:

- It turns `nop` into `mov r8, r8` (`46c0`): write `.inst.n 0xbf00` for the NOP hint.
- IT has no mnemonic for ARMv6-M: write `.inst.n 0xbfXY`. objdump then shows the next
  instructions with condition suffixes (`nopeq`); ignore those.

### Week 9: MUL

`MULS Rdm, Rn, Rdm` (A6.7.44, T1 `0100 0011 01 nnn ddd`) sets Rdm to the low word of Rn × Rdm. N
and Z come from the result; C and V are kept. The golden model has it, and `program_builder.py` emits it
(`muls(rdm, rn)`), so `stress/46_mul`, `47_mulForward` and `48_mulShifts` (above) come from the
model like every other stress program. MUL is three programs, not one: all of it came to 7,662
instructions, past `program_tb`'s 10,000-cycle default.

| Program | What it checks |
|---|---|
| `20_mulC` | C, where gcc emits `muls` (four in the `.imem`): FNV-1a, a polynomial, 13! and 20! (wrapping), a 3×3 matrix multiply. Self-checking into `.results.dmem`. |
| `21_mulStalls` | Where MUL waits, to the cycle: 25 cases, each between two reads of COUNT, whose cycles must be exactly those of candidate 1, the MUL that landed (the `CYC` values in its `.s`). Rn, Rdm or both made 1, 2 or 3 ahead by an ALU op, a MUL, a register shift or a load; the product used at once by an ADD, a store (data and base), a load's base, a register shift (amount and data), a B<cond>; a MUL loop; and three cases that aren't MULs, for comparison. |
| `22_mulExceptions` | MUL in an SVC handler (on the stacked r0 and r1, loaded just ahead) and in the IRQ0 and IRQ2 handlers; a MUL right after an SVC's return, on the registers the return restored; IRQ0 or IRQ2 raised while a MUL is in execute, while one waits for its operand, the cycle after one, right before a MUL that uses the interrupted MUL's result, at a MUL in a loop, and held for several cycles over a chain of MULs. Every MUL changes its Rdm, so one that ran twice or not at all shows; C and V must survive. |

`21_mulStalls` can't use its `.pcs` for timing: `check-program` drops bubbles and folds an
instruction held in execute into one line, so a `.pcs` is the same at any speed. So the program
checks itself, with no branches on the counts: each case ORs (its cycles − expected) into a
register, and at the end LED 0 is written with 1 only if that register is 0. Its `.led_on` asks for
LED 0 to come on. Its `.pcs` and `.results.dmem` (the products) don't depend on timing, so they
pass with any waits and in the AHB-Lite suite, which checks `.led_on` only without waits.
(`just test-program custom/21_mulStalls +MEM_WAITS=N` reports `.led_on` failing; that's expected.)
Candidates 1 and 2 have the same MUL timing, so it passes on both:

- an operand made just ahead by an ALU op, a MUL or a register shift: 1 wait;
- made 2 or 3 ahead: none;
- the instructions using MUL's result: no wait, but a register shift's amount or data, made
  by a MUL just ahead, waits 1, as it does after an ALU op;
- a load's result, which is late for anything 1–3 behind it: the same for MUL as for ADDS (the
  control cases).

If a later change moves load or branch timing, cases 8–11, 20, 21, 23 and 24 move with it. The
`.s` header says how to update the `CYC` values. `tools/testing/generate/generate_programs.py custom` writes the files of
`21` and `22` (`.irqs` from `22`'s labels).

The rest of week 9's custom programs fill in what those leave. Their expected values are worked out
in Python from the `.s` (`generate_programs.py custom`), never by the core or the model:

| Program | What it checks |
|---|---|
| `16_mulOperands` | Operands made just ahead by POP, LDM, MRS, a high-register MOV, ADD SP, ADR, sub-word and sign-extending loads, REV and SXTB, as Rdm and as Rn; products used at once by PUSH, MSR, a high-register MOV, UXTH, MVNS and BX |
| `17_mulFaults` | MULs right behind unaligned loads and stores and an undefined instruction: each runs exactly once, and a faulting load doesn't write the MUL's operand; a product as a faulting address; C and V kept |
| `18_hintState` | Every hint and barrier leaves r0–r12, SP, LR, every NZCV, PRIMASK and CONTROL alone, in thread mode on MSP and PSP and in a handler |
| `19_barrierFaults` | A barrier or hint right ahead of and behind each faulting instruction: the stacked address is the faulting one's, a faulting load leaves Rt, and an SVC with PRIMASK set escalates |
| `24_barrierBusErrors` | `19` with its accesses at an unmapped address |

They were checked by planting bugs, like the others (below).

## The AHB-Lite suite (`just testing programs --ahb`)

`tools/testing/run/run_test_programs.py --ahb [--waits "0 25 50 75"] [--seeds N] [--groups "..."] [--jobs N] [--netlist]`
runs every test program on `testbench/ahb_lite_tb.sv`, with these settings:

- once with no waits,
- then `--seeds` times (2 by default) at each nonzero wait percentage.

`ahb_lite_tb` holds `program_tb` unchanged, so it writes the usual output files, and
`check-program` checks them. Around it, a protocol checker watches the core's manager port every
cycle. The waits come from `ahb_mem`'s `+MEM_WAITS=<percent>`: each data phase cycle in memory
waits with that chance, so data phases of one cycle to many come up, along with held address
phases and held store data. A run passes when:

- the checker finds no violation,
- `.pcs`, `.after.dmem` and `.bus` are right.

`.led_on` is a cycle count, so it's only checked without waits. Each run's line shows what it
saw (transfers, waited cycles, held address phases, held store data), so a run that never waited
is easy to spot. `--netlist` runs the synthesized core from `build/synth-fpga/`.

The checker's rules, from AMBA AHB (IHI 0033C) and the course's notes:

| Rule | Checked |
|---|---|
| Reset | `htrans` is IDLE while `reset_n` is low |
| No X | `htrans` never; an address phase's `haddr`, `hwrite`, `hsize`, `hburst`, `hprot`, `hmastlock` never; a store's `hwdata` never in its byte lanes |
| Singles only | `htrans` IDLE or NONSEQ, `hburst` SINGLE, `hmastlock` 0 |
| Size and alignment | `hsize` at most a word; `haddr` aligned to it |
| `hprot` | `0010` for a fetch (always a word read), `0011` for a load or store |
| Waited address phase | NONSEQ with `hready` low: every address and control signal is the same next cycle |
| Waited store data | `hwdata` holds through the whole data phase, in its byte lanes |
| Where it goes | Code, SRAM or the peripherals only (never ERROR); no write to Code; words only to the peripherals; `hresp` never ERROR |
| Halt | In `halt_o`'s cycle, no load or store starts, and none is still waiting |

The checker doesn't require the address signals to hold while `htrans` is IDLE in a wait.
AHB-Lite lets a manager drive IDLE there, then NONSEQ once `hready` is high.

`24_barrierBusErrors` and `29_sandbox` are left out: they cause bus errors on purpose, which the
checker counts as violations. `level7`, `level8`, `interrupts` and `benchmarks` aren't in the
default `--groups`.

## Random programs (`tools/testing/fuzz/fuzz_random_programs.py`)

These are differential tests. Each random program always halts. It contains:

- forward branches anywhere,
- backward branches only as counted loops,
- BL calls returning through BX LR,
- loads and stores to a block of SRAM,
- hints and barriers among the other instructions (week 9): any `bfX0`, and DMB, DSB or ISB
  with any option,
- MULS on any two data registers (week 9), so Rn and Rdm come from any distance back, or from a
  load (`--no-muls` leaves it out),
- hints (half of them NOP) that put branch targets and BLs in either halfword.

A halt follows every unconditional branch and fills every skipped stretch, so running anything off
the right path ends the program early. At the end, every register is stored, so SRAM holds the
whole machine state.

The program runs on the reference and the DUT, which must agree on the PC trace and the final
SRAM:

- `--ref iss`: compare against the golden model.
- `--ref <repo>`: compare against another core.
- `--dut-exe <sim>`: use an already-built simulator, for example the netlist's
  `build/synth-fpga/program_tb_synth`.

`--count`, `--seed` and `--runs` (resets between runs) control a campaign. Failing programs are
kept under `--keep`.

## Unit testbenches (`testbench/`)

Run one with `just test <name>`.

| Testbench | Unit | How |
|---|---|---|
| `alu_tb` | `arithmetic_logic_unit` + `shift_factor_generator` | Compared against a model written from ARM's `AddWithCarry` and `Shift_C`, for every function: every pair of edge values, 2000 random pairs, both carries, and every shift amount 0–255 (and a high byte that must be ignored). About 103k checks. |
| `fetch_tb` | `fetch_stage` + `instruction_buffer` | Depths 4, 8, 16, 32 and reset addresses 0, `0x102`, `0x1FFE`, all at once. Random grants, bus waits (read data is X while waiting), decode stalls, redirects (including upper halfwords and the top of Code) and resets. Every instruction decode gets must have the right PC, bits, PC + 4, controls, immediate and target. Then a clear stretch that must deliver one instruction per cycle. |
| `decode_tb` | the decoders, `branch_link_decoder`, `decode_stage` | All 65,536 halfwords against a reference decode written from ARM's encoding tables: reads, writes, ALU, flags, memory, branches, immediates, B targets; the stack instructions' first micro-ops (PUSH, POP, LDMIA, STMIA; empty lists, UNPREDICTABLE, are skipped); out-of-scope encodings must do nothing. Then 200k BLs against the ARM offset formula, including the extremes. Then a 300k-cycle scoreboard of ID/EX: every operand, store data, BX/MOV PC/ADD PC/BL targets, BL pairing, flush, hold, stalls and forwarding selects; PUSH, POP, LDMIA and STMIA stepped a micro-op at a time through `lsm_controller`, as fetch does (step vs advance, the held base, POP `{pc}`'s wait). |
| `systick_tb` | `systick`, through `private_peripheral_bus` | Directed checks with exact values (reset values, RVR/CVR top bits RAZ/WI, a CVR write clearing it and COUNTFLAG, counting 3, 2, 1, 0, 3, COUNTFLAG set by 1 → 0 and cleared by reading CSR, not lost when both happen in one cycle, disable holding CVR, RVR 0, a new RVR waiting for the reload, other addresses in the region, `rdata` holding between accesses, CALIB, reset mid-count), then 300k random cycles against a model of ARMv6-M B3.3. |
| `peripherals_tb` | the system behind the core: `ahb_interconnect`, `ahb_mem`, `ahb_to_apb`, `led_apb`, `cycle_counter` | A random AHB-Lite manager, in the core's place, sends transfers back to back or with IDLEs between, and resets come at random, mid-transfer too. Each is checked against a model, cycle-exact. SRAM: every size and alignment, junk in the unwritten lanes. LEDs: any offset in their 4 KB, and the `leds` output every cycle. COUNT: exactly the cycles since reset or the last CLEAR. Empty counter offsets: read 0, writes ignored. Unmapped addresses: the two-cycle ERROR. Data phase lengths: APB 2, memory 1. APB: setup then access, with the same `paddr`/`pwrite`/`pwdata`; one `psel` at a time. 200k cycles by default (`+CYCLES`, `+SEED`, `+MEM_WAITS`). |
| `program_tb` | the whole system | the course's test-program bench |
| `manager_tb`, `counter_apb_tb` | the bus and the counter | the course's |

## The extra-credit LED program on other cores

`ledExact` is graded on every correct group's core, so it's tested on cores other than ours
(see `tools/oneoff/week6_generate_led_exact.py` and [tools.md](tools.md) for how it works). Each core gets its own
`program_tb` build, and the run passes when the first write turning LED 5 on has `COUNT=1000` in
`ledExact.leds`, within the default 10,000 cycles:

- The cores on our branches (`main`, `optimizations`, `redesign` to `area-buffer`,
  `branch-predict`, `btb`, `fast-redirect`, and `origin/ahb`), each checked out as a git worktree.
- Slowed copies of our core that pass the stress programs:
  - decode holding each instruction 1–3 extra cycles,
  - fetch waiting 1–6 cycles after each fetch (CPI 1.6 to 3.8).

All hit 1000 except two of the fetch-starved copies, one fetch every 3 cycles (CPI about 2.0) and
one every 7 (CPI about 3.8), which run out of cycles while searching. The copies fetching every
2, 4 and 5 cycles pass.

## Checking the checkers

Each new test was checked by planting bugs in the RTL and confirming the tests catch them:

- 15 single-line bugs in the core, caught by the stress programs,
- 10 more against the stress set,
- 15 in fetch and decode, of which the testbenches caught 13. The other two had no effect: dead
  logic (see below).

The bus suites were checked the same way:

- `ahb_lite_tb` caught a store's `hwdata` taken in during a wait (once `busBackToBack` was
  there: no earlier program had two stores in a row), a load's address replaced by fetch's in a
  wait, and `hprot` saying "data" for fetches. `htrans` dropping to IDLE in a wait wasn't flagged:
  that's allowed (above), and the programs still pass.
- `peripherals_tb` caught, in our counter, CLEAR decoded from 4 address bits, COUNT at every
  offset, and a reset to 1. In the course's bridge and LEDs (changed for the test only), it
  caught `penable` in the setup cycle, `paddr` changing between setup and access, and the wrong
  LED bits. Two counter changes had no effect seen from the bus: CLEAR in the setup cycle as well
  (COUNT ends at 0 either way), and COUNT on `prdata` during writes (nobody reads it).

The two dead pieces of logic:

- the `+ pop` when the buffer is empty, in `instruction_buffer`'s `head_pc` update,
- the `!redirect` in fetch's `take`, because the clear and the flush already win.

Week 9's hint and barrier tests were checked the same way. Six bugs were planted in the decoders
of a copy of the core, one at a time, and each was caught:

| Bug | Caught by |
|---|---|
| IT a NOP, not undefined | `09_itFaults` |
| unallocated hints `bf50`–`bff0` fault | `44_hints`, `13_irqAtHints` |
| WFE faults | `44_hints`, `11_wfiWake`, `13_irqAtHints` |
| DMB/DSB fault unless the option is SY | `45_barriers`, `10_miscControlFaults` |
| ISB faults unless the option is SY | `45_barriers`, `10_miscControlFaults` |
| the undefined misc-control ops do nothing | `10_miscControlFaults` |

The MUL tests too. Four bugs were planted in a copy of the core with a MUL like candidate 1's,
one at a time. Each was caught by at least two programs:

| Bug | Caught by |
|---|---|
| C written | `46_mul`, `47_mulForward`, `48_mulShifts` |
| Rdm squared | `46_mul`, `47_mulForward`, `48_mulShifts`, `20_mulC` |
| no stall for Rn | `47_mulForward`, `48_mulShifts` |
| no N/Z | `46_mul`, `47_mulForward`, `48_mulShifts` |

And the programs added after those (`16`–`19`, `24`), with 11 bugs planted one at a time in a copy
of the core. Every one was caught by the suite, and by these programs:

| Bug | Caught by (of the new ones) |
|---|---|
| MUL's Rn not read in decode | `16`, `17` |
| MUL writes C | `17` |
| MUL drops Rn's bits 31:16 | `16`, `17` |
| MUL drops Rn's bit 31 | `16` |
| DSB faults; DMB faults; ISB faults | `18`, `19`, `24` |
| DSB writes r0; DMB writes LR; DMB changes the flags | `18` |
| DSB clears PRIMASK | `18` (no other program catches it) |

## Running pieces by hand

```sh
just testing programs                   # every program, RTL, in parallel
just test-program stress/22_memory      # one program
just test-program-restart level3/03_reverse
just test alu_tb                        # a unit testbench
just test peripherals_tb +CYCLES=1000000 +SEED=3
just testing programs --ahb --groups stress --waits "0 75" --seeds 4
just testing programs --ahb --netlist                # synthesizes first if it has to
just testing fuzz --ref iss --count 1000 --seed 7
just test-all --quick
just test-all --netlist-only
```
