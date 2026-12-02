#!/usr/bin/env python3
"""Timing for every hard block of the GW2A-18C that a core can use, for tools/fpga/fmax.py.

    python3 tools/fpga/hard_blocks.py            print the timing data (TIMING below) as a table

nextpnr's SDF times only part of the chip's hard blocks: block RAM's read-through path and port A,
and nothing at all for the DSPs (all twelve kinds), the ROMs, or LUT RAM narrower than 4 bits. The
course's scripts/fmax.py adds the unregistered multipliers (MULT9X9, MULT18X18, MULT36X36), and stops on
anything else it can't time. This module adds the rest, so every mode of every block is timed:

  - Block RAM (SP, SPX9, SDPB, SDPX9B, DPB, DPX9B, pROM, pROMX9): both ports, both read modes. With
    READ_MODE = 1 (the output register) the data comes 0.31 ns after the clock, and the array's 2.26 ns
    read becomes a register-to-register path inside the block.
  - DSP (MULT9X9, MULT18X18, MULT36X36, MULTALU18X18, MULTALU36X18, MULTADDALU18X18, ALU54D, PADD9,
    PADD18): every combination of input, pipeline and output registers (AREG, BREG, CREG, DREG, the
    sign and ACCLOAD registers, PIPE_REG, OUT_REG and their numbered forms), cascades and shift chains.
  - LUT RAM and ROM: RAM16S1/2/4 and RAM16SDP1/2 (nextpnr places only RAM16SDP4), ROM16.

Before place and route, normalize() rewrites the netlist so nextpnr accepts every block: it fills in
parameters yosys leaves out (nextpnr crashes looking one up), and turns cells nextpnr can't place into ones
it can with the same timing (RAM16S* and RAM16SDP1/2 into RAM16SDP4, SDP, SDPX9, DP, DPX9 and ROM into
their B forms, BUFS into a wire). Clock and I/O blocks (PLLs, dividers, oscillators, clock gates,
SERDES, DDR, IODELAY) are reported instead: fmax.py's one-clock rule doesn't allow a clock made inside
the design, and fmax_top has only three pins.

Every number has a source, shown by `python3 tools/fpga/hard_blocks.py`:

  datasheet  Gowin DS226 (GW2AR) and DS102 (GW2A), C8/I7, max: tCOAD_BSRAM 2.26, tCOOR_BSRAM 0.31,
             tCOIR_DSP 0.25, tCOPR_DSP 0.08, tCOOR_DSP 0.04; DSP max frequency 275 MHz (9x9, 18x18:
             3.64 ns) and 265 MHz (18x18 multiply-add: 3.77 ns)
  apycula    the chip database in oss-cad-suite (apycula/GW2A-18C.msgpack.xz), C8/I7: block RAM set-up
             (the same numbers nextpnr writes), LUT RAM read and write
  course     scripts/fmax.py's DSP_ARCS (Gowin's analysis; MULT36X36 raised to what a board measured)
  bound      no published number: a conservative bound from the ones above, said where it's used

Bounds are safe in one direction only: they can only make an estimate slower than the chip is.
"""
import json
import re
import subprocess
import sys
from collections import defaultdict

# =============================================================================================
# The timing data
# =============================================================================================

# Block RAM, C8/I7. Set-up by input pin family; RESET depends on RESET_MODE.
BSRAM_READ = 2.26          # datasheet tCOAD_BSRAM: clock to data, read-through (READ_MODE 0)
BSRAM_OUTREG = 0.31        # datasheet tCOOR_BSRAM: clock to data from the output register (READ_MODE 1)
BSRAM_SETUP = {'AD': 0.035, 'DI': 0.035, 'WRE': 0.035, 'BLKSEL': 0.035,     # apycula clk_*_set
               'CE': 0.087, 'OCE': 0.096, 'RESET_ASYNC': 0.438, 'RESET_SYNC': 0.035}

# LUT RAM (RAM16SDP*), C8/I7: apycula's sram table. Read address bit k -> data; clock -> data.
LUTRAM_RAD = (0.549, 0.570, 0.462, 0.371)
LUTRAM_CLK_DO = 0.314
LUTRAM_SETUP = 0.035

# DSP. One stage's logic (operand -> product or sum), the largest of the paths between its ranks.
DSP_STAGE = {
    'MULT9X9': (3.64, 'datasheet: 275 MHz'), 'MULT18X18': (3.64, 'datasheet: 275 MHz'),
    'MULT36X36': (6.0, 'course: board-measured'), 'MULTALU18X18': (3.77, 'datasheet: 265 MHz, multiply-add'),
    'MULTADDALU18X18': (3.77, 'datasheet: 265 MHz, multiply-add'),
    'MULTALU36X18': (6.0, 'bound: no figure; a 36x18 multiply-add is no slower than MULT36X36'),
    'ALU54D': (3.77, 'bound: no figure; the adder alone, at most the multiply-add'),
    'PADD9': (3.64, 'bound: no figure; a pre-adder, at most a multiplier'),
    'PADD18': (3.64, 'bound: no figure; a pre-adder, at most a multiplier'),
}
DSP_CONTROL = 0.43        # course: sign and select inputs to the output (unregistered)
DSP_CO = {'in': 0.25, 'pipe': 0.08, 'out': 0.04}      # datasheet tCOIR, tCOPR, tCOOR
DSP_SETUP = 0.44          # bound: no figure; the largest set-up of any block on the chip (block RAM's async RESET)

TIMING = [  # (block, path, ns, source): printed by main(), and what the code below uses
    ('BSRAM, all', 'CLK -> DO, read-through (READ_MODE 0)', BSRAM_READ, 'datasheet tCOAD_BSRAM'),
    ('BSRAM, all', 'CLK -> DO, output register (READ_MODE 1)', BSRAM_OUTREG, 'datasheet tCOOR_BSRAM'),
    ('BSRAM, all', 'inside: array -> output register (READ_MODE 1)', BSRAM_READ + BSRAM_SETUP['DI'], 'datasheet + apycula'),
] + [('BSRAM, all', f'set-up {k}', v, 'apycula') for k, v in BSRAM_SETUP.items()] + [
    ('RAM16SDP4 (and S1/S2/S4, SDP1/SDP2 as SDP4)', f'RAD{k} -> DO', v, 'apycula') for k, v in enumerate(LUTRAM_RAD)] + [
    ('RAM16SDP4 (and S1/S2/S4, SDP1/SDP2 as SDP4)', 'CLK -> DO', LUTRAM_CLK_DO, 'apycula'),
    ('RAM16SDP4 (and S1/S2/S4, SDP1/SDP2 as SDP4)', 'set-up WAD, DI, WRE, CE', LUTRAM_SETUP, 'apycula'),
] + [(k, 'one stage: operand -> output, or between two ranks', v, s) for k, (v, s) in DSP_STAGE.items()] + [
    ('DSP, all', 'sign and select inputs -> output (unregistered)', DSP_CONTROL, 'course'),
    ('DSP, all', 'CLK -> output, from the input registers (+ one stage)', DSP_CO['in'], 'datasheet tCOIR_DSP'),
    ('DSP, all', 'CLK -> output, from the pipeline register (+ one stage)', DSP_CO['pipe'], 'datasheet tCOPR_DSP'),
    ('DSP, all', 'CLK -> output, from the output register', DSP_CO['out'], 'datasheet tCOOR_DSP'),
    ('DSP, all', 'set-up of any register input, CE, RESET', DSP_SETUP, 'bound'),
]

# =============================================================================================
# The netlist, before place and route
# =============================================================================================

CLOCKY = {'rPLL', 'PLL', 'PLLVR', 'CLKDIV', 'CLKDIV2', 'DQCE', 'DCS', 'DHCEN', 'DLLDLY', 'BUFG', 'OSC',
          'OSCZ', 'OSCF', 'OSCH', 'OSCW', 'OSCO', 'OSCA'}
IO = {'IDDR', 'IDDRC', 'ODDR', 'ODDRC', 'IDES4', 'IDES8', 'IDES10', 'IDES16', 'IVIDEO', 'OSER4', 'OSER8',
      'OSER10', 'OSER16', 'OVIDEO', 'IODELAY', 'IEM', 'DQS', 'IDDR_MEM', 'ODDR_MEM', 'IDES4_MEM',
      'IDES8_MEM', 'OSER4_MEM', 'OSER8_MEM'}
NONE_HERE = {'OTP', 'SAMB', 'BANDGAP', 'EMCU', 'FLASH96K', 'FLASH64K', 'FLASH256K', 'FLASH608K'}


def _defaults():
    """-> {cell type: {parameter: default}} from yosys's Gowin cell libraries."""
    datdir = subprocess.run(['yosys-config', '--datdir'], capture_output=True, text=True).stdout.strip()
    src = ''
    for f in ('cells_sim.v', 'cells_xtra_gw2a.v'):
        try:
            src += open(f'{datdir}/gowin/{f}').read()
        except OSError:
            pass
    out = {}
    for m in re.finditer(r'\bmodule\s+(\w+)\b(.*?)\bendmodule', src, re.S):
        out.setdefault(m[1], dict(re.findall(r'parameter\s+(?:\[[^\]]*\]\s*)?(\w+)\s*=\s*([^;,\n]+)', m[2])))
    return out


def _json_value(v):
    """A Verilog parameter default as yosys writes it in JSON: a bit string, or a string."""
    v = v.strip()
    if v.startswith('"'):
        return v.strip('"')
    m = re.fullmatch(r"(\d+)?'([bhd])([0-9a-fA-F_xz]+)", v)
    if m:
        width = int(m[1] or 32)
        value = int(m[3].replace('_', ''), {'b': 2, 'h': 16, 'd': 10}[m[2]])
        return format(value, f'0{width}b')
    if re.fullmatch(r'-?\d+', v):
        return format(int(v) & 0xffffffff, '032b')
    return v


def _new_bit(j):
    j['_next_bit'] = j.get('_next_bit') or 1 + max(b for m in j['modules'].values() for n in m['netnames'].values()
                                                   for b in n['bits'] if isinstance(b, int))
    j['_next_bit'] += 1
    return j['_next_bit'] - 1


def _rename_bit(module, old, new):
    for c in module['cells'].values():
        for k, bits in c['connections'].items():
            c['connections'][k] = [new if b == old else b for b in bits]
    for k, p in module.get('ports', {}).items():
        p['bits'] = [new if b == old else b for b in p['bits']]
    for n in module['netnames'].values():
        n['bits'] = [new if b == old else b for b in n['bits']]


def normalize(path):
    """Rewrite the netlist at `path` (yosys JSON) so nextpnr can place and time every block in it.
    -> (what was changed, the blocks that can't be timed: {type: count})."""
    j = json.load(open(path))
    defaults = _defaults()
    changed, refused = defaultdict(int), defaultdict(int)
    for module in j['modules'].values():
        cells = module['cells']
        for name in list(cells):
            c = cells[name]
            t = c['type']
            if t in CLOCKY or t in IO or t in NONE_HERE:
                refused[t] += 1
                continue
            conn = c['connections']
            if t in ('RAM16S1', 'RAM16S2', 'RAM16S4', 'RAM16SDP1', 'RAM16SDP2'):
                width = int(t[-1])
                pad = lambda bits: list(bits) + ['0'] * (4 - len(bits))
                new = {'DI': pad(conn['DI']), 'DO': list(conn['DO']), 'CLK': conn['CLK'], 'WRE': conn['WRE']}
                if t.startswith('RAM16SDP'):
                    new['WAD'], new['RAD'] = conn['WAD'], conn['RAD']
                else:
                    new['WAD'] = new['RAD'] = conn['AD']
                while len(new['DO']) < 4:
                    bit = _new_bit(j)
                    new['DO'].append(bit)
                    module['netnames'][f'{name}_spare_DO{len(new["DO"])}'] = {'bits': [bit], 'hide_name': 1}
                c['connections'] = {k: v for k, v in new.items()}
                c['port_directions'] = {'DI': 'input', 'DO': 'output', 'CLK': 'input', 'WRE': 'input',
                                        'WAD': 'input', 'RAD': 'input'}
                c['type'] = 'RAM16SDP4'
                changed[f'{t} -> RAM16SDP4'] += 1
                t = 'RAM16SDP4'
                del width
            elif t in ('SDP', 'SDPX9', 'DP', 'DPX9'):
                new_t = {'SDP': 'SDPB', 'SDPX9': 'SDPX9B', 'DP': 'DPB', 'DPX9': 'DPX9B'}[t]
                if 'BLKSEL' in conn:
                    conn['BLKSELA'] = conn['BLKSELB'] = conn.pop('BLKSEL')
                    c['port_directions']['BLKSELA'] = c['port_directions']['BLKSELB'] = 'input'
                    c['port_directions'].pop('BLKSEL', None)
                if t.startswith('SDP'):
                    for p in ('WREA', 'WREB'):
                        conn.pop(p, None)
                        c['port_directions'].pop(p, None)
                c['type'] = new_t
                changed[f'{t} -> {new_t}'] += 1
                t = new_t
            elif t in ('ROM', 'ROMX9'):
                for p in ('WRE', 'BLKSEL'):
                    conn.pop(p, None)
                    c['port_directions'].pop(p, None)
                c['type'] = t = 'p' + t
                changed[f'{t[1:]} -> {t}'] += 1
            elif t == 'BUFS':
                o, i = conn['O'][0], conn['I'][0]
                del cells[name]
                _rename_bit(module, o, i)
                changed['BUFS -> a wire (nextpnr has no place for it)'] += 1
                continue
            for k, v in defaults.get(t, {}).items():
                if k not in c.get('parameters', {}):
                    c.setdefault('parameters', {})[k] = _json_value(v)
                    changed[f'{t}: default {k} filled in'] += 1
    j.pop('_next_bit', None)
    json.dump(j, open(path, 'w'))
    return dict(changed), dict(refused)


def cell_info(path):
    """-> {instance name: (type, {parameter: int or str})} for the netlist at path."""
    out = {}
    for module in json.load(open(path))['modules'].values():
        for name, c in module['cells'].items():
            params = {}
            for k, v in c.get('parameters', {}).items():
                params[k] = int(v, 2) if isinstance(v, str) and re.fullmatch(r'[01]+', v) else v
            out[name] = (c['type'], params)
    return out


# =============================================================================================
# The SDF, after place and route
# =============================================================================================

def _pin(node):
    """'inst/A\\[3\\]' or 'inst/A03' -> ('inst', 'A03' without its bit number: the pin's family)."""
    inst, _, pin = node.rpartition('/')
    return inst, re.sub(r'(\\\[\d+\\\]|\d+)$', '', pin)


BSRAM_TYPES = {'SP', 'SPX9', 'SDPB', 'SDPX9B', 'DPB', 'DPX9B', 'pROM', 'pROMX9', 'SDP', 'DP', 'ROM'}
DSP_TYPES = set(DSP_STAGE)


def _registered(params, *names):
    return all(params.get(n, 0) not in (0, '0') for n in names) if names else False


def _dsp_regs(t, params):
    """-> (input family -> registered?, pipeline?, output?) for a DSP's parameters. An input counts as
    registered only if every register that can hold it is on (conservative for MULTADDALU's two halves)."""
    p = lambda *n: _registered(params, *n)
    a = p('A0REG', 'A1REG') if t == 'MULTADDALU18X18' else p('AREG')
    b = p('B0REG', 'B1REG') if t == 'MULTADDALU18X18' else p('BREG')
    sign = (p('ASIGN0_REG', 'ASIGN1_REG') if t == 'MULTADDALU18X18' else p('ASIGN_REG')) and \
           (p('BSIGN0_REG', 'BSIGN1_REG') if t == 'MULTADDALU18X18' else p('BSIGN_REG'))
    fam = {'A': a, 'SIA': a, 'B': b, 'SIB': b, 'C': p('CREG'), 'D': p('DREG'), 'ASIGN': sign, 'BSIGN': sign,
           'DSIGN': p('DSIGN_REG'), 'ACCLOAD': p('ACCLOAD_REG0', 'ACCLOAD_REG1') or p('ACCLOAD_REG'),
           'CASI': False, 'ASEL': a, 'BSEL': b, 'SI': a, 'SBI': b, 'ADDSUB': False}
    pipe = any(params.get(k, 0) not in (0, '0') for k in ('PIPE_REG', 'PIPE0_REG', 'PIPE1_REG'))
    out = any(params.get(k, 0) not in (0, '0') for k in ('OUT_REG', 'OUT0_REG', 'OUT1_REG'))
    return fam, pipe, out


def fix(edges, setup, celltype, cells, course_fix):
    """scripts/fmax.py's fix_delays, then this module's arcs. `cells` is cell_info() of the netlist.
    -> (edges, floors): floors are {block: (ns, why)}, register-to-register paths inside a block that
    the SDF can't show, which the period must also cover."""
    edges = course_fix(edges, setup, celltype)
    floors = {}
    pins = defaultdict(set)
    for src, outs in edges.items():
        for node in [src] + [d for d, _ in outs]:
            inst = node.rpartition('/')[0]
            pins[inst].add(node)
    for inst, nodes in pins.items():
        kind = celltype.get(inst)
        t, params = cells.get(inst.replace('\\', ''), (kind, {}))
        if kind in BSRAM_TYPES or t in BSRAM_TYPES:
            _bsram(inst, t, params, nodes, edges, setup, floors)
        elif t in DSP_TYPES:
            _dsp(inst, t, params, nodes, edges, setup, floors)
    return edges, floors


def _bsram(inst, t, params, nodes, edges, setup, floors):
    outs = [n for n in nodes if _pin(n)[1] in ('DO', 'DOA', 'DOB')]
    port = lambda n: 'B' if _pin(n)[1].endswith('B') and t.startswith(('DP', 'SDP')) else 'A'
    mode = lambda p: params.get('READ_MODE1' if p == 'B' and 'READ_MODE1' in params else
                                'READ_MODE0' if 'READ_MODE0' in params else 'READ_MODE', 0)
    for o in outs:
        p = 'B' if t.startswith('SDP') or _pin(o)[1] == 'DOB' else 'A'
        clk = f'{inst}/CLK{p}' if any(n.endswith(f'/CLK{p}') for n in nodes) else f'{inst}/CLK'
        if not mode(p) and any(d == o for d, _ in edges.get(clk, [])):
            continue                             # read-through, and nextpnr has it: keep its value
        delay = BSRAM_OUTREG if mode(p) else BSRAM_READ
        edges[clk] = [(d, x) for d, x in edges.get(clk, []) if d != o] + [(o, (delay,) * 3)]
        if mode(p):
            floors[f'{inst} (port {p} output register)'] = (BSRAM_READ + BSRAM_SETUP['DI'], 'inside the block RAM')
    reset = 'RESET_ASYNC' if params.get('RESET_MODE', 'SYNC') == 'ASYNC' else 'RESET_SYNC'
    for n in nodes:
        fam = _pin(n)[1]
        if n in outs or fam.startswith('CLK'):
            continue
        stem = re.sub(r'[AB]$', '', fam)
        ns = BSRAM_SETUP.get(stem) or (BSRAM_SETUP[reset] if stem == 'RESET' else None)
        if ns is not None:
            setup.setdefault(n, ns)              # nextpnr's own value wins where it has one


def _dsp(inst, t, params, nodes, edges, setup, floors):
    stage, _ = DSP_STAGE[t]
    fam, pipe, out = _dsp_regs(t, params)
    outs = [n for n in nodes if _pin(n)[1] in ('DOUT', 'CASO', 'SOA', 'SOB', 'SO', 'SBO')]
    ins = [n for n in nodes if n not in outs and _pin(n)[1] not in ('CLK',)]
    clk = f'{inst}/CLK'
    any_reg = pipe or out or any(fam.values())
    nxt = 'pipe' if pipe else 'out' if out else None           # the first rank after the inputs
    # Drop the course's combinational arcs: they're redone below, rank by rank.
    for n in ins:
        edges[n] = [(d, x) for d, x in edges.get(n, []) if d not in outs]
    co = 0.0
    for n in ins:
        f = _pin(n)[1]
        f = re.sub(r'^(A|B)[01]$', r'\1', f) if t == 'MULTADDALU18X18' else f
        if f in ('CE', 'RESET'):      # with no register they do nothing, but a wired pin needs an entry
            setup[n] = max(setup.get(n, 0), DSP_SETUP)
            continue
        control = f in ('ASIGN', 'BSIGN', 'ASEL', 'BSEL', 'DSIGN', 'ACCLOAD', 'ADDSUB')
        if fam.get(f):
            setup[n] = max(setup.get(n, 0), DSP_SETUP)          # into an input register
            co = max(co, DSP_CO['in'] + (0 if nxt else stage))
            if nxt:
                floors[f'{inst} (input register -> {nxt})'] = (DSP_CO['in'] + stage + DSP_SETUP, 'inside the DSP')
        elif nxt:
            setup[n] = max(setup.get(n, 0), stage + DSP_SETUP)  # through a stage into the next rank
        else:
            edges[n] = edges.get(n, []) + [(o, ((DSP_CONTROL if control else stage),) * 3) for o in outs]
    if pipe and out:
        floors[f'{inst} (pipeline -> output register)'] = (DSP_CO['pipe'] + stage + DSP_SETUP, 'inside the DSP')
    if out:
        co = max(co, DSP_CO['out'])
    elif pipe:
        co = max(co, DSP_CO['pipe'] + stage)
    if co and any(n == clk for n in nodes):
        edges[clk] = [(d, x) for d, x in edges.get(clk, []) if d not in outs] + [(o, (co,) * 3) for o in outs]


def main():
    width = max(len(b) for b, *_ in TIMING)
    print(f'{"Block":{width}}  {"Path":58} {"ns":>6}  Source')
    for block, path, ns, src in TIMING:
        print(f'{block:{width}}  {path:58} {ns:6.3f}  {src}')
    print('\nNot timed (fmax.py refuses them): clock blocks ' + ', '.join(sorted(CLOCKY)) +
          '; I/O blocks ' + ', '.join(sorted(IO)) + '; not on this chip: ' + ', '.join(sorted(NONE_HERE)))


if __name__ == '__main__':
    sys.exit(main())
