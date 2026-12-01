# Utility scripts and programs

Our recipes are in `student.just`, which the course's `justfile` imports. Our scripts are in
`tools/`. `scripts/` is the course's and stays unchanged; our tools load its functions rather
than copying them.

## Recipes at a glance

Five recipes, each taking a command and its arguments (`testing` and `fpga` list theirs when run
with none). Everything that runs many jobs does so in parallel by default; `--jobs N` sets how many.

| Recipe | Runs | What it does |
|---|---|---|
| `just test-all [--quick \| --netlist-only] [...]` | `tools/testing/run/test_all.sh` | The whole suite (see [testing.md](testing.md)) |
| `just testing programs [--restart \| --ahb] [--netlist] [names]` | `run/run_test_programs.py` | Every test program, or some |
| `just testing fuzz --ref iss [...]` | `fuzz/fuzz_random_programs.py` | Random programs against the golden model or another core |
| `just testing generate [stress \| custom]` | `generate/generate_programs.py` | Make `stress/`, and the expected files of `custom/` |
| `just testing model` | `model/check_golden_model.py` | Check the golden model |
| `just fpga area` | `tools/fpga/area.sh` | Synthesis (yosys without Tcl too); the area, whole and per module |
| `just fpga fmax SEEDS \| --time T [--official]` | `fmax.py` | `just fmax` with seeds in parallel; `--official` in the Linux container |
| `just fpga timing paths \| depth BUILD SEED` | `analyze_timing.py` | The slowest paths, or logic depth |
| `just fpga score [...]` | `compute_score.py` | The challenge score, area × (cycles × period)² |
| `just fpga heavy COMMAND` | `run_exclusive.sh` | A command under the one-heavy-job lock |
| `just diagram [render \| check \| both]` | Graphviz, `tools/diagram/check_diagram.py` | Draw the block diagram, check it against `rtl/` (default: both) |
| `just utils pull \| push \| status \| adopt` | `141-utils-mgr.sh` | The shared tools (below) |

## Layout

Files always used together share a folder:

| Folder | What's in it |
|---|---|
| `tools/testing/run/` | the program runner and `test_all.sh` |
| `tools/testing/generate/` | the program generator and the builder it (and the fuzzer) writes programs with |
| `tools/testing/fuzz/` | the fuzzer |
| `tools/testing/model/` | the golden model and its check |
| `tools/fpga/` | area, fmax, timing, score, the heavy-job lock, the Docker image |
| `tools/diagram/` | the diagram's checks (the diagram itself is in `diagrams/`) |
| `tools/oneoff/` | made for one job: `branch_stats.py`, `draw_diagram_from_yaml.py`, `test_run_exclusive.sh`, `week6_generate_led_exact.py`, `week7_stack_mutants.py` (needs week 7's `submit/stack/`, not in this repo) |

## Shared with other repos (cse141-utils)

These tools live in their own repo, `cse141-utils`, next to this one. They're shared with other
project repos: `student.just`, `tools/`, the shared testbenches, `test_programs/custom` and `stress`
(not `submit`: each week submits its own), and this file and `testing.md`. This repo keeps its own committed copies. A
post-commit hook copies every shared file that a commit on `main` changes, or adds, back to
`cse141-utils`, and commits and pushes it there. Deletions and renames go too. `.git`
holds the hook, so each clone needs installing. Pulling changes made elsewhere is optional:

| Recipe | What it does |
|---|---|
| `just utils pull [--force]` | Copy the shared files in from `cse141-utils`. One changed here since it last synced is kept, and one deleted here stays deleted, unless `--force`. One deleted in `cse141-utils` is deleted here, unless it was changed here |
| `just utils push [--force]` | Share this repo's committed changes now (the hook does it on every commit on `main`; other branches' commits aren't shared) |
| `just utils adopt` | Install after the fact: the hook and the sync history, worked out from both repos' git histories, changing no file |
| `just utils status` | Every shared file that differs, and how |

For a new repo, run `../cse141-utils/141-utils-mgr.sh install` there, then commit. For one that
already has the files (a fresh clone, or a week's repo they were copied into), run `adopt` instead:
`install` would see every changed file as a conflict, and copy back the deleted ones. A file changed on one
side and deleted on the other is kept and reported; `--force` settles it. See `cse141-utils`'s README.

## Measuring

### `tools/fpga/compute_score.py` (`just fpga score`)

```
compute_score.py [--period NS] [--area N] [--cycles N] [--groups level0,...] [--compare SCORE]
         [--tests | --test-all] [--synth] [--fmax SEEDS] [--jobs N] [--all] [--official]
```

Score = area × time², with time = total cycles × clock period, in ms² (cells × ms²). Lower is better. By
default it reads the latest results:

- **area** from `build/synth-fpga/1_synth_stat.json`, counted by the course's `scripts/area.py`,
- **cycles** from the `STATS` lines of the level 0–5 logs under `build/sim/`,
- **period** from `build/fmax-parallel/result.json`, or with `--official` from
  `build/fmax-parallel-official/result.json` (`just fpga fmax --official`). Only the official
  one predicts the graded period: see below.

`--period`, `--area` and `--cycles` substitute a value ("what would this score?").
`--compare` shows the change against another score. To bring the inputs up to date first:

- `--tests` or `--test-all` reruns the cycles,
- `--synth` reruns the area,
- `--fmax SEEDS` (with `--jobs`) reruns the period; with `--official`, in the Linux container,
- `--all` does all three, with 24 seeds.

It stops if a step fails.

### `tools/fpga/fmax.py` (`just fpga fmax`)

```
fmax.py SEEDS [--jobs N] [--build DIR] [--top K]
fmax.py --time DURATION [--from S] [--jobs N] [--build DIR] [--top K]
fmax.py --official ...                                  (in the container, below)
```

It synthesizes once, then runs nextpnr for every seed, `--jobs` at a time (the default is every
CPU, or as many as memory holds at 0.5 GB each with 4 GB left over). It prints each seed's estimate as it finishes, then the best seed's slowest `--top` paths.
SEEDS is a count (`24`), a range (`25-100`) or a list (`4,7,19`).

`--time` tries as many seeds as fit in DURATION (`90s`, `20m`, `1h30m`), from seed `--from`
(default 1) up, keeping `--jobs` running. No seed starts after the time is up; the ones running
then finish, so it runs over by up to one seed's time. Each seed's timing data is about 3 MB, so
in this mode only the best seed's `.sdf` and log are kept.

The estimate is `scripts/fmax.py`'s own: its functions are loaded rather than copied, so the
numbers match `just fmax-seed` for the same seed. The best result goes to `result.json` in the
build folder, for `compute_score.py`, with a hash of the synthesized netlist. A later run on the same
netlist keeps the earlier best if it was better, and adds up the seeds tried; a changed netlist
starts over.

### `tools/fpga/fmax.py --official` (`just fpga fmax --official`)

```
just fpga fmax --official 48                  # seeds 1-48 (or a range, or a list)
just fpga fmax --official --time 30m          # as many seeds as fit in 30 minutes
just fpga fmax --official --time 1h --from 200
just fpga score --official
```

Place and route depends on the OS and CPU architecture: the same seed lands somewhere else on a
Mac, and even synthesis gives a different netlist there. The official build is x86-64 Linux, so
this runs `fmax.py` in a `linux/amd64` Docker container with the course's pinned tools
(`tools/fpga/docker/Dockerfile`: Ubuntu 24.04, oss-cad-suite 2026-10-12 and just 1.58.0, the same
downloads as `.github/workflows/fmax.yml`). The repository is mounted into the container, so it
measures the current RTL; output goes to `build/fmax-parallel-official/`.

- Docker Desktop has to be running (`open -a Docker`). The image is built on the first run, in
  about 4 minutes, and reused after that.
- On an Arm Mac it runs under emulation: synthesis takes about 4 s, and a batch of 12 seeds
  about 40–60 s.
- Each seed's line prints as it finishes. At the end it prints the best seed kept for this
  netlist (from any run) and the score `just fpga score --official` gives with it.

Any change to the RTL's text can change the netlist, and with it every seed's result: renaming
local wires alone (same logic) once moved the official best from 12.42 to 13.27 ns. Rerun this
after every RTL edit before trusting the score, and put the best seed in `REPORT.md`
(`fmax seed: N`). A seed's number means nothing from one netlist to the next: seed 61 gave
15.43 ns on the renamed netlist and 12.25 ns, the best found, on the one we kept.

### `tools/fpga/analyze_timing.py paths`, `tools/fpga/analyze_timing.py depth`: reading the slowest paths

```
analyze_timing.py paths <build dir> <seed> [how many] [endpoint regex]   e.g. build/fmax 1 3 id_ex_shift
analyze_timing.py depth <build dir> <seed> [how many] [--repo R]   e.g. build/fmax 1 15
```

Both read a `just fmax-seed <n>` build's SDF with `scripts/fmax.py`'s own reader and delay fixes
(nextpnr's report leaves out LUT1–LUT3 and the passthrough LUTs, so its paths aren't
`just fmax`'s). `analyze_timing.py paths` prints the worst path into each register cell by cell, with
each node's fan-in: the registers whose outputs reach it, which says what a generated net
computes. `analyze_timing.py depth` compares netlists without placement noise: it keeps the cell delays
but gives every routed wire the same delay (`HOP`, by default the build's median; set
`HOP=0.955` to compare builds like for like), keeps dedicated wires (under 0.05 ns: LUT →
MUX2, carry chains) at their own, and prints each register's worst path in those "model ns",
with its LUTs and routed hops. Week 9's exception and ID/EX work was judged with it
([optimizations.md](optimizations.md)).

### `tools/fpga/area.sh` (`just fpga area`)

Some yosys builds have no Tcl (Diego's M1 MacBook Air's, for one), and with them the course's
`just synthesize`, `just area` and `test-programs-synth` stop with an error. `area.sh` runs the
same commands as `scripts/synth.tcl` through `yosys -p`, writing the same files into
`build/synth-fpga/`, and prints `scripts/area.py`'s count. Alongside, it synthesizes with
`-noflatten` (into `modules/` there) and prints each module's LUTs, flip-flops and ALUs. That
total is higher than the flat one, so compare modules, not totals.

ABC mapping varies by about ±5% between small changes, so treat small area differences as noise.

### `tools/oneoff/branch_stats.py` (`python3 tools/oneoff/branch_stats.py test_programs/`)

For each program, this walks the `.pcs` trace against the `.imem` and reports:

- instructions, loads and stores (and back-to-back ones),
- conditional branches (taken, backward), and B, BL, BX and PC writes,
- how many conditional branches simple predictors would get wrong: never taken, BTFN, a per-branch
  counter, and a 16-entry 2-bit table.

We use it to judge whether a predictor would pay off before building one.

### `tools/fpga/run_exclusive.sh`: one heavy job at a time

```
tools/fpga/run_exclusive.sh <command> [args...]      e.g. tools/fpga/run_exclusive.sh just fpga fmax 24 --jobs 4
```

Runs a heavy job only when no other one is running, in any worktree. `just test-all`,
`testing programs`, `testing fuzz`, `fpga area` and `fpga fmax` go through it by themselves, so it's
only needed by hand for other commands (the course's `just fmax`, say). Heavy jobs are synthesis,
place and route, a netlist simulation, and the official Docker build. On Diego's M1 MacBook Air
(8 GB), two of them at once swap, and their periods can no longer be compared.

- **The lock:** every worktree takes `flock(2)` on `heavy.flock` in the shared git directory.
  While waiting, it prints who holds the lock, from `heavy.what` beside it. Then it `exec`s the
  command.
- **When the lock is released:** the kernel holds it while any process has the file open: the
  command, and every child that inherited file descriptor 9. So it is never stale. It is released
  when the job really ends, even after `kill -9`, and a child that outlives a killed parent keeps
  it. A child that closes inherited descriptors doesn't keep it; Python's `subprocess` closes them
  by default.
- **Exit codes:** it exits with the command's status. After `HEAVY_WAIT` seconds (default 7200)
  without the lock, it gives up with exit 75. A `run_exclusive.sh` inside a heavy job (`HEAVY_HELD` is
  set) runs its command straight away.
- **Outside a git repository** (a scratch copy), the tools that take the lock by themselves run
  without it. Any other command is refused, with exit 2.
- **Its tests:** `tools/oneoff/test_run_exclusive.sh` (about 30 s) runs them in a throwaway repository, so they
  never touch the real lock.

## Testing tools

### `tools/testing/model/golden_model.py`: the golden model

```
golden_model.py <program> [--out DIR]       (<program> without .imem)
```

An instruction-set simulator for the in-scope ARMv6-M Thumb instructions, written from the
architecture's rules. It runs a program as the test bench does and writes `.pcs`, `.after.dmem`
and `.bus` in `check-program`'s formats:

- It resets as week 8's core does: SP and PC from the vector table's first two words. (An image
  without a full vector table starts at 0 with SP = `0x2000_0400`, as before week 8.)
- PC reads as + 4; ADR and LDR literal use `Align(PC, 4)`.
- BL is counted once, at its first halfword.
- The LED keeps 6 bits.
- Week 9: MULS (Rdm = (Rn × Rdm)[31:0]; N and Z from the result, C and V unchanged); every hint
  `bfX0` as a NOP; DMB, DSB and ISB with any option as NOPs, counted once at their first
  halfword. A barrier with its should-be-one or should-be-zero bits wrong is refused
  (UNPREDICTABLE).
- `UDF #0` halts. It doesn't model exceptions, so any other UDF, an SVC, an unaligned access, a
  bus error, an IT (`bfXY`, Y ≠ 0) or an undefined misc-control op is an error, not an exception.
- The counter's COMPARE (`+0x8`) reads back what was written. STATUS (`+0xC`) keeps ENABLE, and
  reading it while ENABLE is 1 is refused, since MATCH depends on timing.

It refuses anything it can't predict: reading SRAM nobody wrote, or reading the cycle counter. A
test built on it can't depend on timing. The one exception is opt-in: set `machine.counter` to a
function and COUNT reads return its value (`cleared_at` is the instruction count at the last
CLEAR). `generate_programs.py stress` does this for its `counter` program, which only checks ranges. The LEDs
answer anywhere in their 4 KB, as `led_apb` does, and a store to an unmapped peripheral address
is an error. Python code can use it as a library: `Machine`,
`load_program`, `write_outputs`.

### `tools/testing/model/check_golden_model.py`

Runs the golden model on every program that has a `.pcs`, compares it with its `.pcs`,
`.after.dmem` and `.bus`, and exits 1 on any difference. Programs with only a `.results.dmem`
aren't run: `c/`, `interrupts/`, `benchmarks/02`–`04`, and `custom/` but `01`–`08` and
`21_mulStalls`. Programs that take exceptions (`level8`, `benchmarks/05_svcLoop`) are reported
as SKIP, with the reason: the model raises `Unmodeled` (a subclass of `Unpredictable`) at an SVC,
a UDF other than `#0`, BKPT, CPS, a 32-bit MRS/MSR, an IT, an undefined misc-control op, an
unaligned access, an unmapped device access (a bus error) or a BX/BLX/POP to an even address.
Any other error in the model is a FAIL line, and the rest of the report still prints. Finding no
programs at all (say, a path the glob can't read) is a FAIL too.

Expected files made by the model can't check it, so those programs never count as agreeing:
- **The stress programs** are skipped. `generate_programs.py stress --check`, step 3 of `just test-all`, keeps
  them up to date, not this.
- **`FROM_MODEL` in `tools/testing/generate/generate_programs.py custom`** (`custom/21_mulStalls`) is rerun through
  `generate_programs.run_model()`, only to check that its `.pcs` and `.results.dmem` still match
  the model's output on its `.imem`.
  - **What it catches:** a `.s` edited and reassembled (`just assemble`) without rerunning
    `generate_programs.py custom`. A `.s` edited but not reassembled leaves the `.imem` and the expected
    files stale together, so the check can't see it.
  - **What the FAIL advises:** a mismatch can also mean the model changed. So the FAIL suggests
    rerunning `generate_programs.py custom` only when the model passes everything else here. Otherwise it
    says to fix the model first, since rerunning would copy the bug into the expected files.
    Even when it suggests a rerun, it notes one exception: `21_mulStalls` is the only program
    here that reads COUNT, so a change to the model's counter shows only there. Check
    `git diff tools/testing/model/golden_model.py` first.
  - **The list is enforced:** `run_model()` refuses a program that isn't in it. A name there
    with no program, or no `.imem`, `.pcs` or `.results.dmem`, is a FAIL, and so is a
    `.results.dmem` with no bytes in it.

It reports 40 agreeing, 0 differing, 9 skipped, and 1 of 1 `FROM_MODEL` programs matching.

None of the programs it compares runs a MULS. The ones that do are made by the model (stress
`46`–`48`, `21_mulStalls`), or have only a `.results.dmem` (`14_mulBasics`, `15_mulHazards`,
`20_mulC`). So MULS gets its own check: `MULS_CASES` has 10 products, worked out by hand, with
their N and Z and the C and V they must keep. These include zero, results that wrap past 2^32,
bit 31, a negative operand and signed overflow. Each runs twice:
- a product of two different values, as `MULS r2, r5, r2` both ways round;
- a square, as `MULS r2, r5, r2` and as `MULS r3, r3, r3`.

That's 20 runs. N and Z start as the opposite of the expected values, so a MULS that fails to
set or to clear either one shows. C and V must be kept, and Rn must be left alone. The
instruction is hand-encoded, so neither the model's arithmetic nor `program_builder` checks itself. A
MULS bug in the model fails here before `generate_programs.py custom` can copy it into `21_mulStalls`'s
expected files. If the model raises an exception on a case, that's a FAIL line.

### `tools/testing/generate/program_builder.py`

`Asm` writes a generated program as assembly text, and `imem()` assembles and links it with
`arm-none-eabi-as` and `-ld`, the toolchain the course's `just assemble` uses, so no encoder of
ours is involved. (A few lines are raw `.inst`s, where the assembler would pick another encoding
than the one under test, or has no name for it.) It asserts that the assembled size is what it
laid out. Besides the instructions, it has:

- `const(rd, value)`, which builds any 32-bit constant;
- `prologue()`, which sets r6 = SRAM base and r8–r12 = 8, 4, 2, 1, 0 for flag capture;
- `capture_flags(rd)`, NZCV by branches over flag-neutral high-register ADD and MOV;
- `save(rt)`, which stores and advances r6;
- `trap()`, `UDF #1`, an error the core doesn't halt on;
- `hint(k)` for any `bfk0`, and `barrier(name, option)`.

Code starts at `CODE_BASE` (`0x50`), after the vector table and a `udf #0` stub at `FAULT_STUB`
(`0x4c`) that every vector but reset points at. `size()` counts the table.

### `tools/testing/generate/generate_programs.py stress` (`just testing generate stress`)

Builds the stress programs (listed in [testing.md](testing.md)) with `program_builder`: `PROGRAMS`,
numbered from 01 in order, then `WEEK9`'s at their fixed numbers (44 hints, 45 barriers, 46 on
MUL), so branches that each add some can land in either order. For each, it writes:

- the `.imem`,
- a `.mem_sizes` (Code, vector table included, rounded up to a power of two of at least 1 KiB;
  SRAM 4 KiB),
- the expected files, by running the golden model.

`--check` builds into a temporary folder and exits 1 if `test_programs/stress/` differs. The
generator writes in place and rewrites only changed files, so iCloud sync doesn't leave copies
behind.

### `tools/testing/fuzz/fuzz_random_programs.py`

```
fuzz_random_programs.py --ref <repo>|iss [--dut <repo>] [--dut-exe SIM] [--count N] [--seed S]
              [--runs N] [--jobs N] [--keep DIR] [--no-muls | --no-week9]
```

Random differential programs (see [testing.md](testing.md)). It builds `program_tb` once per core,
or uses `--dut-exe`, such as the netlist's `build/synth-fpga/program_tb_synth`. It compares the PC
traces and the final SRAM. Failing programs and both outputs stay in `--keep`. Since week 9 it
also emits hints, barriers and MULS, so a seed number from before week 9 now gives a different
program. `--no-week9` leaves all three out (every hint but NOP): it gives the programs from before
week 9, seed for seed, for a core from then. `--no-muls` leaves only MULS out.

### `tools/testing/generate/generate_programs.py custom`

```
generate_programs.py custom [program ...]        e.g. custom/13_irqAtHints (default: all it knows)
```

Writes the `.results.dmem` and `.irqs` of our handwritten exception and interrupt programs
(`custom/09`–`13`, `16`–`19`, `22` and `24`, see [testing.md](testing.md)), and the `.pcs`, `.results.dmem` and
`.led_on` of `custom/21_mulStalls`, whose PCs and products come from the golden model. It runs `just assemble`, reads the ELF's
symbols with `arm-none-eabi-nm`, and puts their addresses (a faulting instruction's, where an
interrupt is raised) into the files. The values each program must leave are written in the script,
from the program's header, since the golden model has no exceptions. Run it after changing one of
those `.s` files.

### `tools/testing/run/run_test_programs.py` (`just testing programs`)

```
run_test_programs.py [--restart | --ahb] [--netlist] [--jobs N] [program ...]
run_test_programs.py --ahb [--waits "0 25 50 75"] [--seeds N] [--groups "level0 ... submit"]
```

Runs test programs in parallel, each in its own folder under `build/programs/` (`build/ahb-suite/`
with `--ahb`), and exits 1 if any fails. Each is judged by the justfile's own `_check-program`, so
verdicts match `just test-programs`. It runs that script's text through `bash` rather than through
`just`, whose temporary script files macOS's XProtect scans one at a time (0.2 s each). Plain runs
also write `build/sim/<program>.log`, where `compute_score.py` reads cycles.

`--restart` runs each program twice with a reset between. `--ahb` is the AHB-Lite suite (see
[testing.md](testing.md)); it leaves out `AHB_SKIP`'s programs, which cause bus errors on purpose.

`--netlist` runs `build/synth-fpga/`'s netlist, synthesizing again first if any RTL is newer than it.

### `tools/testing/run/test_all.sh` (`just test-all`)

The whole suite, with logs in `build/test-all/` and a summary; see [testing.md](testing.md).

## Generators for the LED programs

### `tools/oneoff/week6_generate_led_exact.py`

```
python3 tools/oneoff/week6_generate_led_exact.py test_programs/submit/02_ledExact/ledExact.imem
```

Assembles `ledExact`, which turns LED 5 on when COUNT is exactly 1000. The script runs once, on
our side. The `.imem` it writes is what we submit, the same for every core: the program
adapts to each core at run time, by itself. It's graded on every
group's correct core and the course's baseline, so it measures the core it's on and assumes
nothing about its timing:

- One copy of the timed code runs every time. It clears COUNT, loops N times, enters a sled of
  harmless APB writes at entry m and a sled of NOPs at entry j, and ends with the timed store and
  a load of COUNT. Only registers change between runs: the store writes 0 to the LEDs while
  measuring, and 32 (LED 5) for real.
- With the store aimed at CLEAR, COUNT at the end gives the tail's length. So the program knows
  the COUNT at the end that means the store was at 1000. The one assumption is that a store to
  CLEAR takes as long as a store to the LEDs.
- Each measurement is the second of two identical runs (warm predictors). It measures the
  loop's period P and what 8 NOP entries cost. It then scans the NOP entries by arithmetic for
  each m, and measures only those that should fit.
- The real write is one turn of a loop with identical code between runs. LED 5 is written only
  after two runs in a row both end exactly on target.
- The APB-write sled gives a second step size, for a core where every NOP-and-loop time has
  the same parity (one fetching a word every 2 cycles, for example).

It was tested on 21 cores. All hit 1000 except two of the fetch-starved copies: one fetch every 3
cycles (CPI about 2.0) and one every 7 (CPI about 3.8), which run out of cycles while searching.
The cores:

- the 13 cores on our branches, from week 5's `main` to `area-buffer`, with and without
  prediction and a BTB,
- three copies of our core where decode waits 1–3 extra cycles per instruction,
- five where fetch waits 1–6 cycles after each fetch.

Each core finishes in 4,300–7,900 cycles, within `program_tb`'s default limit of 10,000.

## The block diagram

- **`diagrams/block_diagram.yaml`** is the spec: every block, pipeline-register field, port and width,
  plus timing, connections and what changed since the last diagram. **`diagrams/block_diagram.dot`** is
  the picture, drawn by hand in Graphviz (one HTML table per block, one port per signal) and kept
  in step with the YAML.
- **`just diagram render`** renders the `.dot` to `diagrams/block_diagram.svg` and `diagrams/block_diagram.pdf`.
- **`just diagram check`** runs two checkers:
  - **`tools/diagram/check_diagram.py names`** checks that every `name [width]` in the `.dot` and the YAML is
    declared in `rtl/` with that width. Widths come from declarations and ports, with localparams,
    the packages' localparams and types (`ctrl_t`, `pc_t`, the enums) worked out from their
    definitions, and parameters taking the values they're instantiated with
    (`#(.BufferDepth(8))`). `--missing` lists RTL names the YAML never mentions.
  - **`tools/diagram/check_diagram.py wiring`** reads `rtl/` into Yosys (slang), flattens it, and checks that every
    wire drawn in the `.dot` is a real connection: the same net, in the head's combinational
    fan-in, or loaded by the head when it's a register (one register at most). It runs twice: on
    `cpu_core` (the nodes outside it named with `--external`) and on `top_level`, which checks the
    bus too. Wires whose cells only say `[w]` (an unnamed D input) go unchecked.
- `just diagram check` runs both at once, in an environment of their own (`build/venv`, made the
  first time) with PyYAML. `wiring` finds `yosys` and `dot` on PATH or in
  `/opt/oss-cad-suite/latest/bin`.
- **`tools/oneoff/draw_diagram_from_yaml.py`** was an earlier way to draw the `.dot` from the YAML. Running it
  **overwrites the hand-drawn `diagrams/block_diagram.dot`**, so don't, unless you mean to replace it.
- After an RTL change: run `just diagram check` (stale names, widths and wires), then
  `build/venv/bin/python tools/diagram/check_diagram.py names --missing` (new signals), update both files, and `just diagram`.

## GitHub workflows (`.github/workflows/`)

| Workflow | What it runs |
|---|---|
| `area.yml`, `fmax.yml` | The course's: the official area and fmax on Linux |

An untracked `fmax-parallel.yml` in the working tree is a near-copy of `fmax.yml` (it runs
`just fmax`). For official seeds, use `just fpga fmax --official`.
