#!/usr/bin/env python3
"""Every test program, several at a time (tools/testing/run/test_all.sh's program steps).

    run_test_programs.py [--restart | --ahb] [--netlist] [--jobs N] [program ...]
    run_test_programs.py --ahb [--waits "0 25 50 75"] [--seeds N] [--groups "level0 ..."]

The same runs as `just test-programs` (or, with --restart, `just test-program-restart` on each;
with --netlist, `just test-programs-synth`), which share one output directory and so can't run
at once. Here each program has its own (build/programs/<rtl|restart|netlist>/<program>/), and is
judged by the justfile's own _check-program, so a verdict is the same as theirs. Simulators are
built first, one per set of memory sizes, and submit/'s programs are built from source first.

--ahb (just testing programs --ahb) is the AHB-Lite suite: each program under testbench/ahb_lite_tb.sv's
protocol checker, once with no waits, then --seeds times (different +MEM_WAIT_SEEDs) at each
nonzero percentage in --waits: each data phase cycle in memory waits with that chance. A run
passes when the checker finds no violation and the outputs are right. Cycle counts change with
waits, so .led_on is only checked without them. Output: build/ahb-suite/<rtl|netlist>/.

The justfile's bash recipes are run by asking just for the script (--dry-run) and piping it to
bash. Run by just, each is a temporary file that macOS's XProtect scans first, one at a time
(0.2 s each), which is most of the time a parallel run would take.

--netlist runs build/synth-fpga/'s netlist, synthesized again first if the RTL is newer.
Plain runs also write each program's log to build/sim/<program>.log, where tools/fpga/compute_score.py reads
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

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
PROGRAMS = os.path.join(ROOT, 'test_programs')
AHB_SKIP = ('custom/24_barrierBusErrors', 'custom/29_sandbox')     # bus errors on purpose: violations
AHB_GROUPS = 'level0 level1 level2 level3 level4 level5 c custom stress submit'     # --ahb's default


def just(*args):
    return subprocess.run(['just', *args], cwd=ROOT, capture_output=True, text=True)


def recipe(*args, env=None):
    """A bash recipe of the justfile's, without the temporary file (see above)."""
    for d in ('sim', 'synth-fpga', 'asm', 'c'):     # (--no-deps skips _prep, which makes these)
        os.makedirs(os.path.join(ROOT, 'build', d), exist_ok=True)
    script = just('--no-deps', '--dry-run', *args)
    if script.returncode or not script.stderr.startswith('#!'):
        return subprocess.CompletedProcess(args, 1, f'just --dry-run {" ".join(args)} gave no script:\n'
                                           + script.stderr)
    return subprocess.run(['bash', '-s'], input=script.stderr, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, errors='replace')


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
    for ext, build in (('.c', 'compile'), ('.s', 'assemble')):
        if os.path.exists(base + ext):
            r = recipe(build, program)
            if r.returncode:
                print(f'just {build} {program} failed:\n{r.stdout}')
            return r.returncode == 0
    return True


def fresh_netlist():
    """Synthesize again if anything it's made from is newer than the netlist's simulator."""
    made = os.path.join(ROOT, 'build', 'synth-fpga', 'program_tb_synth')
    parts = [os.path.join(ROOT, 'build', 'synth-fpga', f) for f in ('1_synth_netlist.v', 'cells_sim.v')]
    sources = [f for pattern in ('rtl/**/*.sv', 'rtl/**/*.vh', 'scripts/*.v', 'tools/fpga/area.sh')
               for f in glob.glob(os.path.join(ROOT, pattern), recursive=True)]
    if all(map(os.path.exists, parts + [made])):
        if min(map(os.path.getmtime, parts + [made])) > max(map(os.path.getmtime, sources)):
            return
    print('The netlist is missing or older than the RTL: synthesizing', flush=True)
    for cmd in (['tools/fpga/area.sh', '.', 'build/synth-fpga'], ['just', '--no-deps', '_build-synth']):
        r = subprocess.run(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if r.returncode:
            # So what's left of it can't pass for a netlist next time
            for f in parts + [made]:
                if os.path.exists(f):
                    os.remove(f)
            sys.exit(f'{" ".join(cmd)} failed:\n{r.stdout[-2000:]}')


def build_simulators(netlist, ahb, programs, out, jobs):
    """-> {program: its simulator}, one built per set of memory sizes (None: no such build)."""
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        sizes = dict(zip(programs, pool.map(lambda p: recipe('_mem-sizes', p), programs)))
    iverilog, defines, packages, rtl, sim_defines = (
        evaluate(v) for v in ('_iverilog', '_config_defines', '_packages', '_rtl', '_sim_defines'))
    top = 'ahb_lite_tb' if ahb else 'program_tb'
    benches = 'testbench/program_tb.sv' + (' testbench/ahb_lite_tb.sv' if ahb else '')
    if netlist:
        # The netlist in place of rtl/cpu/ and the core's own folders; the rest as RTL
        synth = 'build/synth-fpga'
        for f in ('cells_sim.v', '1_synth_netlist.v'):
            if not os.path.exists(os.path.join(ROOT, synth, f)):
                sys.exit(f'no {synth}/{f}: run just fpga area and just --no-deps _build-synth first')
        system = ('ahb/ahb_mem ahb/ahb_interconnect ahb/ahb_to_apb apb/led_apb apb/cycle_counter top_level')
        rtl = f'{synth}/cells_sim.v {synth}/1_synth_netlist.v ' + ' '.join(f'rtl/{f}.sv' for f in system.split())
        sim_defines = '-DGATE_LEVEL_SIM'
    elif ahb:
        sim_defines = ''

    def build(params):
        path = os.path.join(out, 'bin', re.sub(r'[ =]', '_', f'{top} {params}'.strip().replace('-Pprogram_tb.', '')))
        r = subprocess.run(['bash', '-c', f'"{iverilog}" -o "{path}" -g2012 -s {top} '
                            f'{params.replace("program_tb.", top + ".")} {sim_defines} "{defines}" '
                            f'{packages} {rtl} {benches}'], cwd=ROOT, capture_output=True, text=True)
        if r.returncode:
            print(f'building {path} failed:\n{r.stdout[-2000:]}{r.stderr[-2000:]}')
        return path if r.returncode == 0 else None

    os.makedirs(os.path.join(out, 'bin'))
    for p, r in sizes.items():
        if r.returncode:
            print(f'{p}: {r.stdout.strip()}')
    each = sorted({r.stdout.strip() for r in sizes.values() if not r.returncode})
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        sims = dict(zip(each, pool.map(build, each)))
    return {p: sims[r.stdout.strip()] if not r.returncode else None for p, r in sizes.items()}


def run_one(vvp, sim, program, d, runs=1, waits=None, seed=1, netlist=False):
    """-> (passed, log). waits: the AHB-Lite suite's percentage (None: not the suite)."""
    if sim is None:
        return False, 'no simulator, or the program did not build\n'
    os.makedirs(d)
    args = [vvp, sim, f'+TEST={base_of(program)}'] + ([f'+RUNS={runs}'] if runs > 1 else [])
    if waits is not None:
        args += [f'+MEM_WAITS={waits}', f'+MEM_WAIT_SEED={seed}', '+MAX_CYCLES=1000000']
    r = subprocess.run(args, cwd=d, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors='replace')
    log = r.stdout
    if r.returncode:
        return False, log + f'vvp exited {r.returncode}\n'
    c = recipe('_check-program', program, d, str(runs), env=dict(os.environ, SIM_DEFINES='') if netlist else None)
    verdict = re.search(r'^PASSED  |^FAILED  ', c.stdout, re.M)
    ok = c.returncode == 0 and verdict is not None and verdict.group().startswith('PASSED')
    if waits is not None:
        if waits and verdict:       # with waits, a .led_on that fails doesn't count
            ok = not any('.led_on' not in x for x in re.findall(r'^FAIL  .*', c.stdout, re.M))
        ok = ok and re.search(r'^AHB-LITE PASSED', log, re.M) is not None
    return ok, log + c.stdout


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
    which.add_argument('--ahb', action='store_true', help='the AHB-Lite suite')
    ap.add_argument('--netlist', action='store_true', help='on the synthesized core')
    ap.add_argument('--jobs', type=int, default=os.cpu_count(), help='how many at a time (default: every core)')
    ap.add_argument('--waits', default='0 25 50 75', help='--ahb: the wait percentages')
    ap.add_argument('--seeds', type=int, default=2, help='--ahb: runs at each nonzero percentage')
    ap.add_argument('--groups', help='--ahb: the program groups')
    ap.add_argument('programs', nargs='*', help='e.g. custom/14_mulBasics (default: every one)')
    args = ap.parse_args()
    if not os.environ.get('HEAVY_HELD'):        # one heavy job at a time: wait our turn
        lock = os.path.join(ROOT, 'tools', 'fpga', 'run_exclusive.sh')
        os.execv(lock, [lock, sys.executable, os.path.abspath(__file__)] + sys.argv[1:])
    if args.jobs < 1:
        ap.error('--jobs must be at least 1')
    core = 'netlist' if args.netlist else 'rtl'
    mode = f'AHB-Lite {core}' if args.ahb else f'restart {core}' if args.restart else core
    groups = (args.groups or AHB_GROUPS).split()
    programs = ([re.sub(r'^(\./)?test_programs/|/+$', '', p) for p in args.programs]
                or [p for p in all_programs(args.restart) if not args.ahb or p.count('/') == 1
                    and p.split('/')[0] in groups and p not in AHB_SKIP])
    if not programs:
        sys.exit('no test programs')

    out = os.path.join(ROOT, 'build', *(['ahb-suite', core] if args.ahb else ['programs', mode.replace(' ', '-')]))
    shutil.rmtree(out, ignore_errors=True)      # nothing stale can be mistaken for this run's
    os.makedirs(out)
    if args.netlist:
        fresh_netlist()
    submit = [p for p in programs if p.startswith('submit/')]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        unbuilt = {p for p, built in zip(submit, pool.map(build_submit, submit)) if not built}
    sims = build_simulators(args.netlist, args.ahb, programs, out, args.jobs)
    sims.update({p: None for p in unbuilt})
    vvp = evaluate('_vvp')

    if args.ahb:
        cases = [(p, w, s) for p in programs for w in map(int, args.waits.split())
                 for s in range(1, 1 + (args.seeds if w else 1))]
    else:
        cases = [(p, None, 1) for p in programs]

    def start(case):
        p, w, s = case
        d = os.path.join(out, p) + ('' if w is None else f'/w{w}s{s}')
        return run_one(vvp, sims[p], p, d, 2 if args.restart else 1, w, s, args.netlist)

    failed, latencies, over, budgets = 0, [], [], 0
    plain = not (args.netlist or args.restart or args.ahb)
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        for (program, waits, seed), (passed, log) in zip(cases, pool.map(start, cases)):    # in order
            failed += not passed
            path = os.path.join(out, program + ('.log' if waits is None else f'/w{waits}s{seed}.log'))
            for copy in [path] + ([os.path.join(ROOT, 'build', 'sim', program + '.log')] if plain else []):
                os.makedirs(os.path.dirname(copy), exist_ok=True)
                with open(copy, 'w') as f:
                    f.write(log)
            line = f'{"PASS" if passed else "FAIL"}  {program}'
            if waits is not None:
                line = f'{line:40} waits {waits:2}% seed {seed}'
                m = re.search(r'^AHB-LITE [A-Z]+: (.*)', log, re.M)
            else:
                m = re.search(r'^STATS (.*, (\d+) cycles, .*)$', log, re.M)
            if not passed:
                line += f'  (see {os.path.relpath(path, ROOT)})'
            elif m:
                line += f'  ({m.group(1)})'
            budget = number(base_of(program) + '.budget') if plain else None
            if budget is not None:
                budgets += 1
                line += f'  budget: {budget} cycles'
                if not (passed and m and int(m.group(2)) <= budget):
                    over.append(program)
            if program == 'interrupts/01_latency':
                latencies = [int(x) for x in re.findall(r'^IRQ_LATENCY \S+ (\d+)', log, re.M)]
            print(line, flush=True)

    if budgets:
        print(f'Benchmarks ({budgets}): ' + (f'failing or over budget: {", ".join(over)}' if over
                                             else 'every one within its budget'))
    if plain and latencies:
        print(f'Interrupt latency (interrupts/01_latency): worst {max(latencies)} cycles')
    print(f'{mode}: {len(cases) - failed} passed, {failed} failed')
    if not failed:
        print('All test programs passed')
    sys.exit(1 if failed or over else 0)


if __name__ == '__main__':
    main()
