#!/usr/bin/env python3
"""Differential testing: random programs, run on two cores, which must agree exactly.

    fuzz_random_programs.py --ref <repo> [--dut <repo>] [--count N] [--seed S] [--keep DIR] [--jobs N] [--no-muls | --no-week9]

Each program is random but always halts: forward branches anywhere (conditional and not),
backward branches only as counted loops (nested two deep), BL calls to subroutines that return
with BX LR, loads and stores to a block of SRAM, MULS (week 9; --no-muls leaves it out), hints
(any bfX0) and barriers (DMB, DSB, ISB, any option) among the other instructions, and hints to
land branches in either halfword of a word (and BLs across two words). --no-week9 leaves out
MULS, barriers and every hint but NOP: the programs from before week 9, seed for seed. A halt (udf #0) follows
every unconditional branch and sits in every skipped stretch, so running anything off the right
path stops the program early.
At the end every register is stored, so the final memory holds the whole machine state.

Both cores run every program in RTL simulation (program_tb, built once per core), or the DUT
on a simulator built already (--dut-exe: the synthesized netlist's, say). They must
agree on the PCs that reach execute (program_tb's trace, as `just check-program` reads it) and
on SRAM at the halt, and both must halt. The DUT defaults to this repository.
"""

import argparse
import concurrent.futures
import os
import random
import re
import shutil
import subprocess
import sys

TESTING = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(TESTING, d) for d in ['fuzz', 'generate', 'model']]
from program_builder import CODE_BASE, COND, Asm   # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
DATA = [0, 1, 2, 3, 4]          # registers the random code works on
R_INNER, R_OUTER, R_BASE = 7, 5, 6


MULS = True             # --no-muls: leave MULS out (a week 9 core without it)
WEEK9 = True            # --no-week9: no MULS, barriers or hints but NOP (a core from before week 9)


# ----------------------------------------------------------------------------------------------
# The generator

def gen_op(p, rng, data=DATA):
    """One random instruction on the data registers (sets flags, mostly)."""
    rd, rn, rm = rng.choice(data), rng.choice(data), rng.choice(data)
    kind = rng.randrange(12 if not WEEK9 else 15 if MULS else 14)
    if kind == 0:   p.movs(rd, rng.randrange(256))
    elif kind == 1: p.adds_imm8(rd, rng.randrange(256))
    elif kind == 2: p.subs_imm8(rd, rng.randrange(256))
    elif kind == 3: p.adds_reg(rd, rn, rm)
    elif kind == 4: p.subs_reg(rd, rn, rm)
    elif kind == 5:
        name = rng.choice(['ands', 'eors', 'orrs', 'bics', 'mvns', 'adcs', 'sbcs', 'rsbs'])
        p.dp(name, rd, rm)
    elif kind == 6:
        name = rng.choice(['lsls', 'lsrs', 'asrs', 'rors'])
        p.dp(name, rd, rm)
    elif kind == 7:
        n = rng.randrange(32)
        f = rng.choice(['lsls_imm', 'lsrs_imm', 'asrs_imm'])
        getattr(p, f)(rd, rm, n)
    elif kind == 8:
        name = rng.choice(['cmp', 'cmn', 'tst'])
        p.dp(name, rn, rm)
    elif kind == 9: p.cmp_imm(rn, rng.randrange(256))
    elif kind == 10:
        k = rng.randrange(16)
        p.ldst_imm('str', rd, R_BASE, 4 * (k))
    elif kind == 11:
        k = rng.randrange(16)
        p.ldst_imm('ldr', rd, R_BASE, 4 * (k))
    elif kind == 12:
        k = rng.randrange(16)
        p.hint(k)
    elif kind == 14:
        # Any of the data registers, so Rn, Rdm or both are made 1, 2, 3 ... ahead (or by a
        # load), and the product, N and Z are used by whatever comes next.
        p.muls(rd, rn)
    else:
        name, option = rng.choice(['dsb', 'dmb', 'isb']), rng.randrange(16)
        p.barrier(name, option)


def gen_pad(p, rng):
    """0 or 1 hint, so what follows lands in either half of a word: NOP half the time, any
    hint bfX0 otherwise (all NOPs on this core). Only NOPs with --no-week9."""
    if rng.random() < 0.5:
        k = 0 if not WEEK9 or rng.random() < 0.5 else rng.randrange(16)
        p.hint(k)


def gen_straight(p, rng, n):
    for _ in range(n):
        gen_op(p, rng)


def gen_skip(p, rng):
    """A forward B<cond> (or B) over a few instructions; a halt among them if it's a B."""
    skip = p.fresh()
    gen_op(p, rng)                       # (sets flags, usually)
    gen_pad(p, rng)
    if rng.random() < 0.25:
        p.b(skip)                   # always taken: what it skips must never run
        p.halt()
        for _ in range(rng.randrange(3)):
            p.halt()
    else:
        p.bcond(COND[rng.randrange(14)], skip)
        gen_straight(p, rng, rng.randrange(1, 4))
    p.label(skip)


def gen_loop(p, rng, depth, subs):
    """A counted loop (counter r7, or r5 for an outer one), its body random code."""
    counter = R_INNER if depth == 0 else R_OUTER
    p.movs(counter, rng.randrange(1, 10))
    gen_pad(p, rng)
    top = p.fresh()
    p.label(top)
    gen_body(p, rng, depth + 1, subs, rng.randrange(1, 5))
    p.subs_imm8(counter, 1)
    gen_pad(p, rng)
    p.bcond('ne', top)                # bne top


def gen_body(p, rng, depth, subs, blocks):
    for _ in range(blocks):
        r = rng.random()
        if r < 0.35:
            gen_straight(p, rng, rng.randrange(1, 4))
        elif r < 0.6:
            gen_skip(p, rng)
        elif r < 0.75 and depth < 2:
            gen_loop(p, rng, depth, subs)
        elif r < 0.9 and subs:
            gen_pad(p, rng)
            p.bl(rng.choice(subs))
        else:
            gen_pad(p, rng)


def generate(seed):
    """A program that fits in Code (1 KiB): a seed whose program doesn't tries its variants."""
    for variant in range(100):
        p, halfwords = generate_once(seed, variant)
        if halfwords <= 500:
            return p.imem([f'Random program, seed {seed} (tools/testing/fuzz/fuzz_random_programs.py)'])
    raise RuntimeError(f'seed {seed}: no program small enough')


def generate_once(seed, variant):
    rng = random.Random(seed * 1000 + variant)
    p = Asm()
    # r6 = 0x20000000; data registers random; the SRAM block written before any load reads it
    p.movs(R_BASE, 32)
    p.lsls_imm(R_BASE, R_BASE, 24)
    for r in DATA:
        p.movs(r, rng.randrange(256))
    for k in range(16):
        p.ldst_imm('str', DATA[k % 5], R_BASE, 4 * (k))
    subs = [p.fresh() for _ in range(rng.randrange(0, 3))]
    gen_body(p, rng, 0, subs, rng.randrange(6, 16))
    # The machine state, then the halt
    for i, r in enumerate(DATA + [R_INNER, R_OUTER]):
        p.ldst_imm('str', r, R_BASE, 4 * (16 + i))
    p.halt()
    # Subroutines (they don't call others: LR)
    for s in subs:
        p.label(s)
        gen_pad(p, rng)
        gen_body(p, rng, 2, [], rng.randrange(1, 3))
        p.bx(14)
        p.halt()
    return p, (p.size() - CODE_BASE) // 2


# ----------------------------------------------------------------------------------------------
# Running

def build(repo, out):
    """program_tb for a repository's core, as `just test` builds it."""
    os.makedirs(out, exist_ok=True)
    rtl = os.path.join(repo, 'rtl')
    pkgs = [os.path.join(rtl, 'ahb', 'pkg', 'ahb_pkg.sv'), os.path.join(rtl, 'cpu', 'pkg', 'cpu_pkg.sv')]
    pkgs += sorted(p for p in (os.path.join(rtl, 'cpu', 'pkg', f) for f in os.listdir(os.path.join(rtl, 'cpu', 'pkg')))
                   if p.endswith('.sv') and not p.endswith('/cpu_pkg.sv'))
    files = [os.path.join(rtl, 'config_defines.vh')] + pkgs
    files += sorted(os.path.join(rtl, f) for f in os.listdir(rtl) if f.endswith('.sv'))
    for d in sorted(os.listdir(rtl)):
        if os.path.isdir(os.path.join(rtl, d)):
            files += sorted(os.path.join(rtl, d, f) for f in os.listdir(os.path.join(rtl, d)) if f.endswith('.sv'))
    files.append(os.path.join(repo, 'testbench', 'program_tb.sv'))
    exe = os.path.join(out, 'program_tb')
    r = subprocess.run(['iverilog', '-o', exe, '-g2012', '-s', 'program_tb'] + files,
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f'iverilog failed for {repo}:\n{r.stderr[-2000:]}')
    return exe


def run(exe, prog_dir, name, cwd, runs=1):
    """-> (halted, pcs, dmem) for one program."""
    os.makedirs(cwd, exist_ok=True)
    subprocess.run(['vvp', exe, f'+TEST={os.path.join(prog_dir, name)}', f'+RUNS={runs}'],
                   cwd=cwd, capture_output=True, text=True)
    trace = open(os.path.join(cwd, f'{name}.trace')).read().splitlines()
    halted = bool(trace) and trace[-1].endswith(' halt')
    pcs, last, started = [], None, False
    for line in trace:
        if line.startswith('reset'):
            started, last = False, None
            pcs.append('reset')
            continue
        f = line.split()
        pc = f[2].lower()
        if not started and pc == 'pc=ffffffff':   # until the first instruction (at the reset vector)
            continue
        started = True
        if pc == 'pc=ffffffff' or pc == last:
            continue
        last = pc
        pcs.append(pc)
    dmem = open(os.path.join(cwd, f'{name}.after.dmem')).read()
    return halted, pcs, dmem


def run_iss(prog_dir, name, runs=1):
    """-> (halted, pcs, dmem) from the golden model, as run() reads them from a core."""
    import golden_model
    m = golden_model.load_program(os.path.join(prog_dir, name))
    m.run()
    pcs = [f'pc={p:08x}' for p in m.pcs]
    pcs = [pc for i, pc in enumerate(pcs) if i == 0 or pc != pcs[i - 1]]   # (as the trace merges them)
    pcs = (pcs + ['reset']) * (runs - 1) + pcs
    dmem = ''.join(f'@{o:08x} {b:02x}\n' for o, b in sorted(m.sram.items()))
    return True, pcs, dmem


def set_options(muls, week9):
    """A worker's copies of the options the generator reads."""
    global MULS, WEEK9
    MULS, WEEK9 = muls, week9


def one_program(task):
    """Generate one seed's program and run it on both -> (name, [what differs])"""
    seed, work, ref_exe, dut_exe, runs = task
    progs = os.path.join(work, 'programs')
    name = f'f{seed:05d}'
    with open(os.path.join(progs, f'{name}.imem'), 'w') as f:
        f.write(generate(seed))
    ref = (run_iss(progs, name, runs) if ref_exe is None
           else run(ref_exe, progs, name, os.path.join(work, 'ref', 'out'), runs))
    dut = run(dut_exe, progs, name, os.path.join(work, 'dut', 'out'), runs)
    problems = []
    if not ref[0]:
        problems.append('the reference never halted (a generator problem)')
    if not dut[0]:
        problems.append('the DUT never halted')
    if ref[1] != dut[1]:
        n = next((k for k, (a, b) in enumerate(zip(ref[1], dut[1])) if a != b), min(len(ref[1]), len(dut[1])))
        problems.append(f'PCs differ at instruction {n}: reference {ref[1][n:n + 3]}, DUT {dut[1][n:n + 3]}')
    if ref[2] != dut[2]:
        problems.append('final SRAM differs')
    return name, problems


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--ref', required=True, help='the reference: a repository (or worktree) with a '
                    'core, or `iss` for the golden model (tools/testing/model/golden_model.py)')
    ap.add_argument('--dut', default=ROOT, help='the core under test (default: this repository)')
    ap.add_argument('--dut-exe', help='a simulator already built for the DUT, e.g. the netlist\'s '
                    '(build/synth-fpga/program_tb_synth, after just testing programs --netlist)')
    old = ap.add_mutually_exclusive_group()
    old.add_argument('--no-muls', action='store_true', help='leave MULS out (a week 9 core without '
                     'MUL; hints and barriers stay)')
    old.add_argument('--no-week9', action='store_true', help='leave out MULS, barriers and every '
                     'hint but NOP (a core from before week 9: the same programs, seed for seed)')
    ap.add_argument('--count', type=int, default=100)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--runs', type=int, default=1, help='runs per program (resets between, as test-program-restart)')
    ap.add_argument('--keep', default=os.path.join(ROOT, 'build', 'fuzz'), help='where programs and outputs go')
    ap.add_argument('--jobs', type=int, default=os.cpu_count(), help='programs at a time (default: every core)')
    args = ap.parse_args()
    if not os.environ.get('HEAVY_HELD'):        # one heavy job at a time: wait our turn
        lock = os.path.join(ROOT, 'tools', 'fpga', 'run_exclusive.sh')
        os.execv(lock, [lock, sys.executable, os.path.abspath(__file__)] + sys.argv[1:])
    if args.jobs < 1:
        ap.error('--jobs must be at least 1')

    global MULS, WEEK9
    MULS = not (args.no_muls or args.no_week9)
    WEEK9 = not args.no_week9
    work = os.path.abspath(args.keep)
    shutil.rmtree(work, ignore_errors=True)
    progs = os.path.join(work, 'programs')
    os.makedirs(progs)
    ref_exe = None if args.ref == 'iss' else build(os.path.abspath(args.ref), os.path.join(work, 'ref'))
    dut_exe = (os.path.abspath(args.dut_exe) if args.dut_exe
               else build(os.path.abspath(args.dut), os.path.join(work, 'dut')))

    failures = 0
    todo = [(args.seed + i, work, ref_exe, dut_exe, args.runs) for i in range(args.count)]
    with concurrent.futures.ProcessPoolExecutor(args.jobs, initializer=set_options,
                                                initargs=(MULS, WEEK9)) as pool:
        for i, (name, problems) in enumerate(pool.map(one_program, todo)):
            if problems:
                failures += 1
                print(f'FAIL {name}: ' + '; '.join(problems), flush=True)
            elif (i + 1) % 25 == 0:
                print(f'  {i + 1} programs agree', flush=True)
    print(f'{args.count - failures} of {args.count} programs agree'
          + (f'; programs and outputs are in {work}' if failures else ''))
    sys.exit(1 if failures else 0)


if __name__ == '__main__':
    main()
