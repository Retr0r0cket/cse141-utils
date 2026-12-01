#!/usr/bin/env python3
"""Compare netlists without placement noise: fmax.py's delay model, with routing made uniform.

    tools/logic_depth.py <repo> <build dir> <seed> [how many endpoints]

e.g. `tools/logic_depth.py . build/fmax 1 15` after `just fmax-seed 1`.

Two netlists' `just fmax` results differ by placement as much as by logic (on Diego's M1
MacBook Air, at least +-1.5 ns in a 24-seed median). This keeps scripts/fmax.py's cell delays
(its SDF reader and fixes, unchanged) but replaces every routed wire's delay with one constant,
HOP: the median of the build's own routed delays, or the HOP environment variable. Wires that
are dedicated (under 0.05 ns: LUT -> MUX2_LUT, the carry chain, a LUT into its own slice's
flip-flop) stay at their own delay. It prints the worst path into each register (grouped as fmax.py groups them) in
model ns, with its LUT1-LUT4 cells and routed hops, then the paths of the week 9 families.
Compare two netlists with the same HOP (e.g. HOP=0.96) for like-for-like numbers.
"""
import functools, os, re, sys
from collections import defaultdict
sys.setrecursionlimit(1000000)
if len(sys.argv) < 4:
    sys.exit(__doc__)
repo, build, seed = sys.argv[1], sys.argv[2], sys.argv[3]
n = int(sys.argv[4]) if len(sys.argv) > 4 else 15
fmax_py = os.path.join(repo, 'scripts', 'fmax.py')
src = re.sub(r'\nmain\(\)\s*$', '\n', open(fmax_py).read())
fmax = {'__name__': 'fmax'}
exec(compile(src, fmax_py, 'exec'), fmax)
edges, setup, celltype, falling = fmax['read_sdf'](os.path.join(build, f'seed{seed}.sdf'))
edges = fmax['fix_delays'](edges, setup, celltype)
name = fmax['name']
inst = lambda node: node.rpartition('/')[0]
DEDICATED = 0.05   # a cross-cell edge this fast is a dedicated wire (LUT->MUX2, carry, LUT->its FF)
hops = sorted(delay[2] for s, outs in edges.items() for d, delay in outs if inst(s) != inst(d) and delay[2] >= DEDICATED)
if 'HOP' in os.environ:
    HOP = float(os.environ['HOP'])
elif hops:
    HOP = hops[len(hops) // 2]
else:
    sys.exit(f'{build}/seed{seed}.sdf: no routed wires (>= {DEDICATED} ns) to take the median '
             'hop from; set HOP=<ns> to give one')
into = defaultdict(list)
for s, outs in edges.items():
    for d, delay in outs:
        logic = inst(s) == inst(d)
        routed = not logic and delay[2] >= DEDICATED
        into[d].append((s, HOP if routed else delay[2], logic, routed))
starts = {x for x in edges if x.rpartition('/')[2] in fmax['CLOCK_PINS']}
@functools.lru_cache(maxsize=None)
def arrival(node):
    best = (0.0, None, 0, 0) if node in starts else None
    for s, delay, logic, routed in into.get(node, ()):
        r = arrival(s)
        if r is None: continue
        lv = r[2] + (1 if logic and s not in starts and celltype.get(inst(s), '').startswith('LUT') else 0)
        t = r[0] + delay
        if best is None or t > best[0] + 1e-9:
            best = (t, s, lv, r[3] + routed)
    return best
worst = {}
for end, su in setup.items():
    r = arrival(end)
    if r is None: continue
    k = name(end)
    if k not in worst or r[0] + su > worst[k][0]:
        worst[k] = (r[0] + su, r[2], end, r[3])
short = lambda t: t.replace('\\', '').replace('system.cpu.', '').replace('system.', '')
def startof(end):
    node = end
    while arrival(node)[1] is not None: node = arrival(node)[1]
    return short(name(node))
ranked = sorted(worst.items(), key=lambda kv: -kv[1][0])
print(f'# cell delays + {HOP:.3f} ns per routed hop (HOP; dedicated wires 0), seed {seed}: top {n}; levels = LUT1-4 cells')
for k, (t, lv, end, hp) in ranked[:n]:
    print(f'{t:6.2f} ns  {lv:2d} LUTs {hp:2d} hops  {startof(end)} -> {short(k)}')
fam = ['id_ex_shift', 'id_ex_target', 'id_ex_a_o', 'id_ex_b_o', 'if_id_ctrl', 'buffer.head', 'fetch_addr', 'bl.bl_pc', 'bl.first_half', 'id_ex_exc_return']
print('# families')
for f in fam:
    hits = [kv for kv in ranked if f in kv[0]]
    if hits:
        k, (t, lv, end, hp) = hits[0]
        print(f'{t:6.2f} ns  {lv:2d} LUTs {hp:2d} hops  {startof(end)} -> {short(k)}')
