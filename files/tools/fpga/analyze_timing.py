#!/usr/bin/env python3
"""An fmax build's slowest paths, with scripts/fmax.py's own delay model.

    analyze_timing.py paths <build dir> <seed> [how many] [endpoint regex]     every cell of each path
    analyze_timing.py depth <build dir> <seed> [how many] [--repo R]           with uniform routing

e.g. `analyze_timing.py paths build/fmax 1 3 id_ex_shift` after `just fmax-seed 1`. Both read the SDF with
fmax.py's read_sdf and fix_delays, and take the worst path into each register, grouped by register
name as fmax.py groups them. (nextpnr's own report leaves out LUT1-LUT3 and passthrough LUTs.)

paths prints each one pin by pin: the arrival, the step's delay, the cell type and, at each cell
output, the registers newly in its fan-in, which say what a LUT computes (one that gains
`bridge.penable` and `bus.data_sel` has just picked up HREADY).

depth compares netlists without placement noise: every routed wire costs HOP, the median of the
build's own (or the HOP environment variable: give two netlists the same), and dedicated wires
(under 0.05 ns: LUT -> MUX2_LUT, carry, a LUT into its own flip-flop) keep their own delay. It
prints model ns, LUT1-LUT4 cells and routed hops, then the week 9 families.

Register names are yosys's, after the net each flop drives: decode.bl.offset and
decode.bl.second_half_i are IF/ID's instruction, decode.bl.first_half_i is bl_prefix,
controller.dmem_addr_i is EX/MEM's address, controller.fetch_addr_i is fetch's next_addr.
"""
import argparse
import functools
import os
import re
import sys
from collections import defaultdict

sys.setrecursionlimit(1000000)
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEDICATED = 0.05    # a cross-cell edge this fast is a dedicated wire
FAMILIES = ['id_ex_shift', 'id_ex_target', 'id_ex_a_o', 'id_ex_b_o', 'if_id_ctrl', 'buffer.head',
            'fetch_addr', 'bl.bl_pc', 'bl.first_half', 'id_ex_exc_return']


def inst(node):
    return node.rpartition('/')[0]


def short(text):
    return text.replace('\\', '').replace('system.cpu.', '').replace('system.', '')


class Timing:
    def __init__(self, repo, build, seed, uniform=False):
        fmax_py = os.path.join(repo, 'scripts', 'fmax.py')
        fmax = {'__name__': 'fmax'}                 # fmax.py without its main()
        exec(compile(re.sub(r'\nmain\(\)\s*$', '\n', open(fmax_py).read()), fmax_py, 'exec'), fmax)
        sdf = os.path.join(build, f'seed{seed}.sdf')
        edges, self.setup, self.celltype, _ = fmax['read_sdf'](sdf)
        edges = fmax['fix_delays'](edges, self.setup, self.celltype)
        self.name = fmax['name']
        self.starts = {n for n in edges if n.rpartition('/')[2] in fmax['CLOCK_PINS']}
        self.hop = None
        if uniform:
            hops = sorted(d[2] for s, outs in edges.items() for t, d in outs
                          if inst(s) != inst(t) and d[2] >= DEDICATED)
            if not hops and 'HOP' not in os.environ:
                sys.exit(f'{sdf}: no routed wires (>= {DEDICATED} ns) to take the median hop from; '
                         'set HOP=<ns> to give one')
            self.hop = float(os.environ['HOP']) if 'HOP' in os.environ else hops[len(hops) // 2]
        self.into = defaultdict(list)
        for s, outs in edges.items():
            for t, d in outs:
                logic = inst(s) == inst(t)
                routed = uniform and not logic and d[2] >= DEDICATED
                self.into[t].append((s, self.hop if routed else d[2], logic, routed))

    @functools.lru_cache(maxsize=None)
    def arrival(self, node):
        """-> (latest arrival in ns, the node before, LUTs, routed hops), or None."""
        best = (0.0, None, 0, 0) if node in self.starts else None
        eps = 1e-9 if self.hop is not None else 0
        for s, delay, logic, routed in self.into.get(node, ()):
            r = self.arrival(s)
            if r is not None and (best is None or r[0] + delay > best[0] + eps):
                lut = logic and s not in self.starts and self.celltype.get(inst(s), '').startswith('LUT')
                best = (r[0] + delay, s, r[2] + bool(lut), r[3] + routed)
        return best

    @functools.lru_cache(maxsize=None)
    def fanin(self, node):
        """-> the registers (by name) whose outputs reach node."""
        if node in self.starts:
            return frozenset([self.name(node)])
        return frozenset().union(*(self.fanin(e[0]) for e in self.into.get(node, ())))

    def chain(self, end):
        out = [end]
        while self.arrival(out[-1])[1] is not None:
            out.append(self.arrival(out[-1])[1])
        return out[::-1]

    def ranked(self):
        """-> [(register, (period, endpoint, setup))], slowest first."""
        worst = {}
        for end, su in self.setup.items():
            r = self.arrival(end)
            if r is not None:
                k = self.name(end)
                if k not in worst or r[0] + su > worst[k][0]:
                    worst[k] = (r[0] + su, end, su)
        return sorted(worst.items(), key=lambda kv: -kv[1][0])


def paths(t, count, only):
    for key, (total, end, setup_ns) in [kv for kv in t.ranked() if re.search(only, kv[0])][:count]:
        chain = t.chain(end)
        print(f'=== {total:6.2f} ns  {short(t.name(chain[0]))} -> {short(key)}')
        before, known = 0.0, frozenset()
        for node in chain:
            at = t.arrival(node)[0]
            instance, _, pin = node.rpartition('/')
            print(f'  {at:6.2f} (+{at - before:4.2f}) {t.celltype.get(instance, "?"):10s} '
                  f'{short(instance)[:72]}/{short(pin)}')
            if pin.startswith(('F', 'O', 'Q', 'COUT', 'SUM', 'DO')):
                new = t.fanin(node) - known
                if new:
                    print(f'{"":24s}{"+" if known else ""}{", ".join(sorted(short(r) for r in new))}')
                known = t.fanin(node)
            before = at
        print(f'  setup {setup_ns:.2f}\n')


def depth(t, count, seed):
    ranked = t.ranked()

    def line(key, total, end):
        _, _, luts, hops = t.arrival(end)
        print(f'{total:6.2f} ns  {luts:2d} LUTs {hops:2d} hops  {short(t.name(t.chain(end)[0]))} -> {short(key)}')
    print(f'# cell delays + {t.hop:.3f} ns per routed hop (HOP; dedicated wires 0), seed {seed}: '
          f'top {count}; levels = LUT1-4 cells')
    for key, (total, end, _) in ranked[:count]:
        line(key, total, end)
    print('# families')
    for family in FAMILIES:
        for key, (total, end, _) in [kv for kv in ranked if family in kv[0]][:1]:
            line(key, total, end)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('view', choices=['paths', 'depth'])
    ap.add_argument('build')
    ap.add_argument('seed')
    ap.add_argument('count', nargs='?', type=int)
    ap.add_argument('only', nargs='?', default='')
    ap.add_argument('--repo', default=ROOT, help="the repository whose scripts/fmax.py to use")
    a = ap.parse_args()
    t = Timing(a.repo, a.build, a.seed, a.view == 'depth')
    if a.view == 'paths':
        paths(t, a.count or 8, a.only)
    else:
        depth(t, a.count or 15, a.seed)


if __name__ == '__main__':
    main()
