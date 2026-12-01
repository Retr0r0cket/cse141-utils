#!/usr/bin/env python3
"""Run the real RTL core with a modeled cache in front of the slow memory, to compare cache designs.

    cachesim.py [--core DIR] [--depth 4] [--set suite,held,fresh] [--rnd PCT] NAME=CONFIG ...

mem_profile.sv's wait states come from a C++ cache model (cosim.h) over DPI, so fetches past branches,
stalls and bus contention are the core's own. Memory's contents are the real ones, so a program's result
can't be wrong because of the model: only its timing is modeled. Cycles include the dirty lines' flush.
Works on a copy in build/cachesim; nothing in rtl/ changes. --core is where the core's RTL is (default: rtl/,
which must hold a core, not the skeleton). With no CONFIG, the finalists.

CONFIG is key=value pairs. Unified: uni=1,is,iw,il (sets, ways, line bytes). Split: is,iw,il and ds,dw,dl. ir/dr
policy (0 NRU 1 LRU 2 PLRU 3 FIFO 4 random 5 SRRIP), ix/dx 1 = per-word valid, 2 = and dirty; f=1 early restart, evb=1
eviction buffer, clean=1 write back when able, vic=N assist buffer, skew=1, pair=1 code lines in pairs, ov=N cycles of
overhead a miss (default 2), ldlat=1 a cycle more on loads, rnd=P extra delay on P% of beats (seed=N).
Suite cells: the worst program / its good budget. held, fresh: the worst and mean / the first design's cycles.
"""
import argparse, glob, os, re, shutil, statistics, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE)); OUT = os.path.join(ROOT, 'build', 'cachesim')
PROFILES = ('mram', 'sdram', 'qspi')
U = 'uni=1,is=4,iw=7,il=16,ix=1'; A = 'is=2,iw=4,il=32,ds=4,dw=4,dl=16'
DEFAULT = ['stafflike=is=4,iw=3,il=16,ir=1,ds=8,dw=2,dl=16,dr=1', '4and4=' + A, '4and4_ER_clean=' + A + ',f=1,clean=1',
           'U4x7=' + U, 'U4x7_ER=' + U + ',f=1', 'U4x7_ER_evb=' + U + ',f=1,evb=1']


def build(core, depth):
    d = os.path.join(OUT, 'src'); shutil.rmtree(d, ignore_errors=True); os.makedirs(d)
    shutil.copytree(os.path.join(ROOT, 'rtl'), d + '/rtl'); shutil.copytree(os.path.join(ROOT, 'testbench'), d + '/testbench')
    for x in ('cpu', 'decode', 'execute', 'fetch', 'memory', 'writeback'):
        if os.path.isdir(f'{core}/{x}') and os.path.abspath(core) != os.path.join(ROOT, 'rtl'):
            shutil.rmtree(f'{d}/rtl/{x}', ignore_errors=True); shutil.copytree(f'{core}/{x}', f'{d}/rtl/{x}')
    if os.path.exists(f'{core}/apb/cycle_counter.sv'):
        shutil.copy(f'{core}/apb/cycle_counter.sv', d + '/rtl/apb/')
    p = d + '/rtl/ahb/mem_profile.sv'; s = open(p).read()
    s = s.replace('typedef enum int', 'import "DPI-C" function int c_peek(input int cyc, input int addr, input int seq, input int wr, input int size, input int data);\nimport "DPI-C" function void c_commit(input int cyc);\nimport "DPI-C" function void c_done(input int cyc);\nint cyc_ = 0;\nalways_ff @(posedge clock) cyc_ <= cyc_ + 1;\nalways_ff @(posedge clock) if (start && reset_n) c_commit(cyc_);\nfinal c_done(cyc_);\ntypedef enum int', 1)
    i = s.index('always_comb begin\n  waits = 0;'); j = s.index('always_ff @(posedge clock `RESET_EDGE)', i)
    s = s[:i] + "always_comb begin\n  waits = start && reset_n ? c_peek(cyc_, haddr, {31'b0,htrans==2'b11}, {31'b0,hwrite}, {29'b0,hsize}, {31'b0,program_tb.dut.hprot[0]}) : 0;\nend\n\n" + s[j:]
    open(p, 'w').write(s)
    c = d + '/rtl/cpu/cpu_core.sv'; s = open(c).read(); n, k = re.subn(r'(localparam\s+int\s+BufferDepth\s*=\s*)\d+', rf'\g<1>{depth}', s)
    if not k:
        sys.exit(f'{core} has no core with a BufferDepth (give --core; the starter\'s rtl/ is a skeleton)')
    open(c, 'w').write(n)
    src = [d + '/rtl/config_defines.vh', d + '/rtl/ahb/pkg/ahb_pkg.sv', d + '/rtl/cpu/pkg/cpu_pkg.sv'] + sorted(glob.glob(d + '/rtl/*.sv')) + sorted(glob.glob(d + '/rtl/*/*.sv')) + [d + '/testbench/program_tb.sv', HERE + '/cosim.cpp']
    r = subprocess.run(['verilator', '--binary', '--timing', '-O3', '-j', '8', '--x-assign', 'unique', '--x-initial', 'unique', '-Wno-fatal', '-Wno-lint', '-Wno-style', '-CFLAGS', '-std=c++17 -O2', '--top-module', 'program_tb', '-Mdir', d + '/obj', '-o', 'sim'] + src, capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stderr[-1500:])
    return d + '/obj/sim'


def compile_kernel(c):
    o = os.path.join(OUT, 'k', os.path.basename(os.path.dirname(c))); os.makedirs(o, exist_ok=True); b = os.path.join(o, os.path.basename(c)[:-2])
    subprocess.run(['arm-none-eabi-gcc', '-mcpu=cortex-m0', '-mthumb', '-Os', '-ffreestanding', '-nostdlib', '-nostartfiles', '-ffunction-sections', '-fdata-sections', '-Wl,--gc-sections', '-w', '-T', ROOT + '/c/link.ld', '-o', b + '.elf', ROOT + '/startup/vectors.s', ROOT + '/c/startup.s', ROOT + '/c/lib.c', c, '-lgcc'], check=True)
    subprocess.run(['arm-none-eabi-objcopy', '-O', 'binary', b + '.elf', b + '.bin'], check=True)
    open(b + '.imem', 'w').write('@00000000\n' + '\n'.join('%02x' % x for x in open(b + '.bin', 'rb').read()) + '\n')
    return b


def run(sim, path, cfg, prof):
    d = tempfile.mkdtemp()
    try:
        o = subprocess.run([sim, '+TEST=' + path, '+MAX_CYCLES=10000000', '+MEM_PROFILE=none'], cwd=d, env={**os.environ, 'CACHE': cfg, 'PROF': prof}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout
        n = os.path.basename(path); m = re.search(r'CACHE flush (-?\d+)', o); t = subprocess.run(['tail', '-1', f'{d}/{n}.trace'], capture_output=True, text=True).stdout; c = re.match(r'cycle (\d+):', t)
        ok = bool(c and m) and t.rstrip().endswith('halt')
        return (int(c[1]) + 1 + int(m[1]) if ok else None), (open(f'{d}/{n}.after.dmem').read() if ok else None)
    finally:
        shutil.rmtree(d, ignore_errors=True)


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument('designs', nargs='*'); a.add_argument('--core', default=ROOT + '/rtl'); a.add_argument('--depth', type=int, default=4)
    a.add_argument('--set', default='suite,held,fresh'); a.add_argument('--rnd', type=int, default=0); a.add_argument('--jobs', type=int, default=os.cpu_count() - 1)
    a = a.parse_args(); X = [x.split('=', 1) for x in (a.designs or DEFAULT)]; sim = build(a.core, a.depth); sets = {}
    if 'suite' in a.set:
        sets['suite'] = [(os.path.basename(d[:-1]).split('_', 1)[1], d + os.path.basename(d[:-1]).split('_', 1)[1]) for d in sorted(glob.glob(ROOT + '/test_programs/suite/*/'))]
    for k in ('held', 'fresh'):
        if k in a.set:
            sets[k] = [(os.path.basename(c)[:-2], compile_kernel(c)) for c in sorted(glob.glob(f'{HERE}/kernels/{k}/*.c'))]
    B = {}
    for f in glob.glob(ROOT + '/test_programs/suite/*/*.budget'):
        n, p = os.path.basename(f).split('.')[:2]; B[n, p] = int(re.search(r'^good (\d+)', open(f).read(), re.M)[1])
    J = [(i, k, n, p, pr) for i in range(len(X)) for k in sets for n, p in sets[k] for pr in PROFILES]
    cfg = lambda i: X[i][1] + (f',rnd={a.rnd}' if a.rnd else '')
    with ThreadPoolExecutor(a.jobs) as ex:
        R = dict(zip([(j[0], j[1], j[2], j[4]) for j in J], ex.map(lambda j: run(sim, j[3], cfg(j[0]), j[4]), J)))
    bad = [k for k, v in R.items() if v[0] is None]; mem = {}
    for k, v in R.items():
        if v[1] is not None and mem.setdefault(k[1:3], v[1]) != v[1]:
            bad.append(k + ('memory differs',))
    print(f'{len(R)} runs, {len(bad)} bad', bad[:5])
    for i, x in enumerate(X):
        s = f'{x[0]:20}'
        for k in sets:
            if k == 'suite':
                s += ' suite ' + ' '.join('%.3f(%s)' % max((R[i, k, n, p][0] / B[n, p], n) for n, _ in sets[k]) for p in PROFILES)
            else:
                z = {p: [(R[i, k, n, p][0] / R[0, k, n, p][0], n) for n, _ in sets[k]] for p in PROFILES}
                s += f' | {k} ' + ' '.join('%.2f(%s)/%.2f' % (*max(z[p]), statistics.mean(v for v, _ in z[p])) for p in PROFILES)
        print(s)
    sys.exit(bool(bad))


if __name__ == '__main__':
    main()
