#!/usr/bin/env python3
"""Every test program, several at a time (tools/test_all.sh's steps 5, 6 and 9).

    run_programs.py [--restart | --netlist] [--jobs N] [program ...]

The same runs as `just test-programs` (or, with --restart, `just test-program-restart` on each;
with --netlist, `just test-programs-synth`), which share one output directory and so can't run
at once. Here each program has its own (build/programs/<rtl|restart|netlist>/<program>/), and is
judged by the justfile's own _check-program, so a verdict is the same as theirs. Simulators are
built first, one per set of memory sizes, and submit/'s programs are built from source first.

--netlist runs build/synth-fpga/'s netlist: synthesize, then `just --no-deps _build-synth`, first.
Plain runs also write each program's log to build/sim/<program>.log, where tools/score.py reads
its cycles. Exits 1 if a program fails (or is over its budget), or gave no verdict.
"""

import argparse
import concurrent.futures
import glob
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROGRAMS = os.path.join(ROOT, 'test_programs')


def just(*args):
    return subprocess.run(['just', *args], cwd=ROOT, capture_output=True, text=True)


def evaluate(name):
    r = just('--evaluate', name)
    if r.returncode:
        sys.exit(f'just --evaluate {name} failed:\n{r.stderr}')
    return r.stdout.strip()


def all_programs(restart):
    """Every program, in test-programs' order. --restart leaves out submit/exceptions, whose
    programs are a directory deeper (as the restart step always has)."""
    dirs = sorted(glob.glob(os.path.join(PROGRAMS, '*', '*', '')))
    if not restart:
        dirs += sorted(glob.glob(os.path.join(PROGRAMS, 'submit', 'exceptions', '*', '')))
    names = [os.path.relpath(d, PROGRAMS) for d in dirs]
    return [p for p in names if p != 'submit/exceptions'
            and (not restart or re.match(r'\d+_', os.path.basename(p)))]


def base_of(program):
    name = re.sub(r'^\d+_', '', os.path.basename(program))
    return os.path.join(PROGRAMS, program, name)


def build_submit(program):
    base = base_of(program)
    for ext, recipe in (('.c', 'compile'), ('.s', 'assemble')):
        if os.path.exists(base + ext):
            r = just(recipe, program)
            if r.returncode:
                print(f'just {recipe} {program} failed:\n{r.stdout}{r.stderr}')
            return r.returncode == 0
    return True


def build_simulators(mode, programs, out, jobs):
    """-> {program: its simulator}, one built per set of memory sizes (None: no such build)."""
    sims, of = {}, {}
    if mode != 'netlist':
        rtl, packages, defines, iverilog, sim_defines = (
            evaluate(v) for v in ('_rtl', '_packages', '_config_defines', '_iverilog', '_sim_defines'))
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        all_sizes = list(pool.map(lambda p: just('_mem-sizes', p), programs))
    for program, sizes in zip(programs, all_sizes):
        if sizes.returncode:
            print(f'{program}: {sizes.stderr.strip()}')
            of[program] = None
            continue
        params = sizes.stdout.strip()
        if params not in sims:
            key = re.sub(r'[ =]', '_', 'program_tb' + ' ' * bool(params) + params.replace('-Pprogram_tb.', ''))
            if mode == 'netlist':
                r = just('_compile-synth', key.replace('program_tb', 'program_tb_synth', 1), *params.split())
                path = os.path.join(ROOT, 'build', 'synth-fpga', key.replace('program_tb', 'program_tb_synth', 1))
            else:
                path = os.path.join(out, key)
                r = subprocess.run(['bash', '-c', f'"{iverilog}" -o "{path}" -g2012 -s program_tb {params} '
                                    f'{sim_defines} "{defines}" {packages} {rtl} testbench/program_tb.sv'],
                                   cwd=ROOT, capture_output=True, text=True)
            if r.returncode:
                print(f'building {key} failed:\n{r.stdout[-2000:]}{r.stderr[-2000:]}')
            sims[params] = path if r.returncode == 0 else None
        of[program] = sims[params]
    return of


def run_one(mode, vvp, sim, program, out):
    """-> (passed, log)"""
    if sim is None:
        return False, 'no simulator, or the program did not build\n'
    d = os.path.join(out, program)
    os.makedirs(d, exist_ok=True)
    args = [vvp, sim, f'+TEST={base_of(program)}'] + (['+RUNS=2'] if mode == 'restart' else [])
    r = subprocess.run(args, cwd=d, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors='replace')
    log = r.stdout
    if r.returncode:
        return False, log + f'vvp exited {r.returncode}\n'
    env = dict(os.environ, SIM_DEFINES='') if mode == 'netlist' else None
    c = subprocess.run(['just', '_check-program', program, d, '2' if mode == 'restart' else '1'], cwd=ROOT,
                       env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors='replace')
    log += c.stdout
    return c.returncode == 0 and re.search(r'^PASSED  ', c.stdout, re.M) is not None, log


def number(path):
    if not os.path.exists(path):
        return None
    with open(path) as f:
        lines = [x.strip() for x in f if x.strip() and not x.startswith('//')]
    return int(lines[0]) if lines else None


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    which = ap.add_mutually_exclusive_group()
    which.add_argument('--restart', action='store_true', help='run each twice, with a reset between')
    which.add_argument('--netlist', action='store_true', help='on the synthesized core')
    ap.add_argument('--jobs', type=int, default=os.cpu_count(), help='how many at a time (default: every core)')
    ap.add_argument('programs', nargs='*', help='e.g. custom/14_mulBasics (default: every one)')
    args = ap.parse_args()
    mode = 'restart' if args.restart else 'netlist' if args.netlist else 'rtl'
    if args.jobs < 1:
        ap.error('--jobs must be at least 1')
    programs = ([re.sub(r'^(\./)?test_programs/|/+$', '', p) for p in args.programs]
                or all_programs(args.restart))
    if not programs:
        sys.exit('no test programs')

    out = os.path.join(ROOT, 'build', 'programs', mode)
    shutil.rmtree(out, ignore_errors=True)      # nothing stale can be mistaken for this run's
    os.makedirs(out)
    unbuilt = {p for p in programs if p.startswith('submit/') and not build_submit(p)}
    sims = build_simulators(mode, programs, out, args.jobs)
    sims.update({p: None for p in unbuilt})
    vvp = evaluate('_vvp')

    failed, latencies, over, budgets = [], [], [], 0
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        runs = [pool.submit(run_one, mode, vvp, sims[p], p, out) for p in programs]
        for program, run in zip(programs, runs):        # in order, whichever ends first
            passed, log = run.result()
            logs = [os.path.join(out, program + '.log')]
            if mode == 'rtl':
                logs.append(os.path.join(ROOT, 'build', 'sim', program + '.log'))
            for path in logs:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, 'w') as f:
                    f.write(log)
            m = re.search(r'^STATS (.*?, (\d+) cycles, .*)$', log, re.M)
            budget = number(base_of(program) + '.budget') if mode == 'rtl' else None
            line = f'PASS  {program}' if passed else f'FAIL  {program}  (see {os.path.relpath(logs[0], ROOT)})'
            if passed and m:
                line += f'  ({m.group(1)})'
            if budget is not None:
                budgets += 1
                line += f'  budget: {budget} cycles'
                if not (passed and m and int(m.group(2)) <= budget):
                    over.append(program)
            if not passed:
                failed.append(program)
            if program == 'interrupts/01_latency':
                latencies = [int(x) for x in re.findall(r'^IRQ_LATENCY \S+ (\d+)', log, re.M)]
            print(line, flush=True)

    if budgets:
        print(f'Benchmarks ({budgets}): ' + (f'failing or over budget: {", ".join(over)}' if over
                                             else 'every one within its budget'))
    if mode == 'rtl' and latencies:
        print(f'Interrupt latency (interrupts/01_latency): worst {max(latencies)} cycles')
    print(f'{len(programs)} test programs ({mode}): {len(failed)} failed')
    sys.exit(1 if failed or over else 0)


if __name__ == '__main__':
    main()
