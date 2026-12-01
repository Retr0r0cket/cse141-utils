#!/usr/bin/env python3
"""Trace an fmax build's slowest paths cell by cell, with scripts/fmax.py's own delay model.

    tools/trace_paths.py <build dir> <seed> [how many endpoints] [endpoint regex]

e.g. `tools/trace_paths.py build/fmax 1 8` or `tools/trace_paths.py build/fmax 1 3 id_ex_shift`.

nextpnr's own critical-path report leaves out every LUT1-LUT3 and passthrough LUT (see
scripts/fmax.py), so it doesn't show the paths `just fmax` reports. This loads fmax.py's
read_sdf/fix_delays unchanged, finds the worst path into each register (grouped by register
name, as fmax.py prints them) and prints it pin by pin: the arrival time, the step's delay,
the cell type, and, for each cell output, the registers newly in its fan-in (every register
whose output reaches that node). Yosys's net names are generated, but the fan-in says what a
LUT computes: a node that gains `bridge.penable` and `bus.data_sel` has just picked up HREADY.

Register names are yosys's, after the net each flop drives: decode.bl.offset and
decode.bl.second_half_i are IF/ID's instruction, decode.bl.first_half_i is bl_prefix,
controller.dmem_addr_i is EX/MEM's address, controller.fetch_addr_i is fetch's next_addr.
"""
import functools
import os
import re
import sys
from collections import defaultdict

sys.setrecursionlimit(1000000)

build, seed = sys.argv[1], sys.argv[2]
count = int(sys.argv[3]) if len(sys.argv) > 3 else 8
only = re.compile(sys.argv[4]) if len(sys.argv) > 4 else None

# scripts/fmax.py without its main(): the same SDF reader and delay fixes
fmax_py = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'scripts', 'fmax.py')
source = re.sub(r'\nmain\(\)\s*$', '\n', open(fmax_py).read())
fmax = {'__name__': 'fmax'}
exec(compile(source, fmax_py, 'exec'), fmax)

edges, setup, celltype, falling = fmax['read_sdf'](os.path.join(build, f'seed{seed}.sdf'))
edges = fmax['fix_delays'](edges, setup, celltype)
name = fmax['name']

into = defaultdict(list)
for src, outs in edges.items():
    for dst, delay in outs:
        into[dst].append((src, delay[2]))
starts = {n for n in edges if n.rpartition('/')[2] in fmax['CLOCK_PINS']}


@functools.lru_cache(maxsize=None)
def arrival(node):
    """-> (latest arrival in ns, the node it came from), or None if no register reaches node."""
    best = (0.0, None) if node in starts else None
    for src, delay in into.get(node, ()):
        r = arrival(src)
        if r is not None and (best is None or r[0] + delay > best[0]):
            best = (r[0] + delay, src)
    return best


@functools.lru_cache(maxsize=None)
def fanin(node):
    """-> the registers (by name) whose outputs reach node."""
    if node in starts:
        return frozenset([name(node)])
    regs = set()
    for src, _ in into.get(node, ()):
        regs |= fanin(src)
    return frozenset(regs)


def short(text):
    return text.replace('\\', '').replace('system.cpu.', '').replace('system.', '')


worst = {}
for end, setup_ns in setup.items():
    r = arrival(end)
    if r is None:
        continue
    key = name(end)
    if key not in worst or r[0] + setup_ns > worst[key][0]:
        worst[key] = (r[0] + setup_ns, end, setup_ns)

ranked = sorted(worst.items(), key=lambda kv: -kv[1][0])
if only:
    ranked = [kv for kv in ranked if only.search(kv[0])]
for key, (total, end, setup_ns) in ranked[:count]:
    chain = [end]
    while arrival(chain[-1])[1] is not None:
        chain.append(arrival(chain[-1])[1])
    chain.reverse()
    print(f'=== {total:6.2f} ns  {short(name(chain[0]))} -> {short(key)}')
    before, known = 0.0, frozenset()
    for node in chain:
        at = arrival(node)[0]
        instance, _, pin = node.rpartition('/')
        print(f'  {at:6.2f} (+{at - before:4.2f}) {celltype.get(instance, "?"):10s} '
              f'{short(instance)[:72]}/{short(pin)}')
        if pin.startswith(('F', 'O', 'Q', 'COUT', 'SUM', 'DO')):
            new = fanin(node) - known
            if new:
                print(f'{"":24s}{"+" if known else ""}{", ".join(sorted(short(r) for r in new))}')
            known = fanin(node)
        before = at
    print(f'  setup {setup_ns:.2f}\n')
