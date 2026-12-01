#!/usr/bin/env python3
"""Check the block diagram against the RTL.

    check_diagram.py                    everything, at once (just diagram check)
    check_diagram.py names [...]        names and widths
    check_diagram.py wiring [...]       wires

== names
Check a block diagram's signal names and widths against SystemVerilog RTL.

    python3 check_diagram.py names [--rtl rtl] [--yaml diagrams/block_diagram.yaml]
                             [--dot diagrams/block_diagram.dot] [--missing]
                             [--skip-file shared_mem.sv ...]

Stale labels: every `name [width]` label in the .dot, and every signal with a
width in the YAML spec, must be declared somewhere under --rtl with that width.
A slice like `head_word[31:16] [16]` is checked against the slice itself.
Widths come from `logic [hi:lo]` declarations and ports (each file's
localparams and packages' localparams substituted, and parameters taking the
values they're instantiated with, like `#(.Depth(8))`) and from typedefs (plain
vectors, enums and packed structs) found anywhere under --rtl (e.g. a cpu_pkg).

Missing signals (--missing): every name declared in the RTL that never appears
anywhere in the YAML text. Files named with --skip-file (e.g. provided memory
and top-level modules) are left out of this list.

A name only has to match a declaration in some module, not the one it's drawn
in, so this catches renamed, resized and deleted signals, not misplaced ones.
Either of --yaml / --dot may be missing on disk; it's then skipped. Needs
PyYAML for the YAML (pip install pyyaml); OSS CAD Suite's tabbypy3 lacks it.
Exits 1 if anything doesn't match.

== wiring
Check that every wire in a block diagram's .dot is a real connection in the RTL.

    python3 check_diagram.py wiring [--rtl rtl] [--top cpu_core] [--dot diagrams/block_diagram.dot]
                            [--external shared_mem ...] [-D TARGET_FPGA ...]
                            [--list-unchecked]

check_diagram.py names checks that names and widths exist. This checks that the
wires between them are real: a wire from signal A to signal B passes if, in
the RTL, A feeds B. That means A and B are the same net (a port and the wire on
it), or A is in B's combinational fan-in, or B is a register (flip-flop or
memory) that loads from A's fan-in cone. Only one register is crossed, so a
wire drawn into the wrong pipeline stage fails.

How a wire's ends are named, following the skill's .dot conventions:
- The port cell a wire attaches to (`node:port`) names a signal by its first
  `name [width]` (or `name[hi:lo] [width]`). A cell holding only `[8]` is an
  unnamed D input, and that end goes unchecked.
- A wire's own `label="name [width]"` names the net it carries. Then both
  halves are checked: tail feeds label, and label feeds head.
- A bare-name lookup matches any net with that leaf name in the flattened
  design (`rdata1` matches `decode.rdata1`). To pin a node's names to one
  instance, give the node an attribute rtl="decode" (or "execute.core_alu").
  A wire passes if any matching pair of nets connects.

Nodes outside the top module (memories, testbench) go in --external; their
ends go unchecked. Invisible edges are skipped. Needs Yosys with the slang
plugin (OSS CAD Suite has both) and Graphviz dot. Exits 1 on any problem.
"""
import argparse
import concurrent.futures
import glob
import html
import json
import math
import os
import re
import subprocess
import sys
import tempfile

BUILTIN = {'bit': 1, 'logic': 1, 'reg': 1, 'wire': 1}


def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', ' ', text, flags=re.S)
    return re.sub(r'//[^\n]*', '', text)


def sv_eval(expr, params):
    """A constant expression, with $clog2 and the given parameters."""
    return eval(expr.replace('$clog2', 'clog2'), {}, {'clog2': lambda n: math.ceil(math.log2(n)), **params})


def eval_width(rng, params):
    hi, lo = rng.split(':')
    return sv_eval(hi, params) - sv_eval(lo, params) + 1


def sv_files(rtl):
    for dirpath, _, files in os.walk(rtl):
        for f in sorted(files):
            if f.endswith(('.sv', '.v', '.svh', '.vh')):
                yield os.path.join(dirpath, f)


def typedef_widths(rtl):
    """Widths of typedefs: plain vectors, enums and packed structs, e.g. {'pc_t': 31, 'alu_op_e': 5}.
    Ranges may use package localparams (`typedef logic [PcTop:1] pc_t`)."""
    types, params = {}, package_params(rtl)

    def width(rng):
        return eval_width(rng, {'clog2': lambda n: math.ceil(math.log2(n)), **params})

    for path in sv_files(rtl):
        text = strip_comments(open(path).read())
        for m in re.finditer(r'typedef\s+(?:logic|bit)\s*(?:signed\s*)?\[([^\]]+)\]\s*(\w+)\s*;', text):
            try:
                types[m[2]] = width(m[1])
            except Exception:
                pass
        for m in re.finditer(r'typedef\s+enum\s+(?:logic|bit)\s*(?:\[([^\]]+)\])?\s*\{[^}]*\}\s*(\w+)\s*;', text):
            try:
                types[m[2]] = width(m[1]) if m[1] else 1
            except Exception:
                pass
        for m in re.finditer(r'typedef\s+struct\s+packed\s*\{([^}]*)\}\s*(\w+)\s*;', text):
            total = 0
            try:
                for field in re.finditer(r'(\w+)\s*(?:signed\s*)?(\[[^\]]+\])?\s*([\w\s,]+);', m[1]):
                    typ, rng, names = field.groups()
                    w = width(rng[1:-1]) if rng else types.get(typ, 1)
                    total += w * len([n for n in names.split(',') if n.strip()])
            except Exception:
                continue
            types[m[2]] = total
    return types


def package_params(rtl):
    """Integer localparams declared in packages, e.g. {'PcW': 32}: every importer sees them."""
    params = {}
    for path in sv_files(rtl):
        for body in re.findall(r'\bpackage\b.*?\bendpackage\b', strip_comments(open(path).read()), flags=re.S):
            for m in re.finditer(r'^\s*localparam\s+(?:int\s+|integer\s+)?(\w+)\s*=\s*(.+?)\s*;', body, flags=re.M):
                try:
                    params[m[1]] = eval(m[2], {}, params)
                except Exception:
                    pass
    return params


PARAM = re.compile(r'^\s*(localparam|parameter)\s+(?:int\s+|integer\s+)?(\w+)\s*=\s*(.+?)\s*[;,]?\s*$')


def file_params(text, base, overrides):
    """A file's parameters and localparams, in order; a `parameter` takes its override, if any."""
    params = dict(base)
    for line in text.splitlines():
        m = PARAM.match(line)
        if m:
            try:
                params[m[2]] = overrides[m[2]] if m[1] == 'parameter' and m[2] in overrides \
                    else sv_eval(m[3], params)
            except Exception:
                pass
    return params


def balanced(text, i):
    """The index just past the parenthesis that closes the one at text[i]."""
    depth = 0
    for j in range(i, len(text)):
        depth += {'(': 1, ')': -1}.get(text[j], 0)
        if depth == 0:
            return j + 1
    return len(text)


def param_overrides(texts, base):
    """{module: {parameter: value}} from instantiations like `fetch_stage #(.BufferDepth(8)) fetch (`.
    Followed down the hierarchy, so an override passed on (`.Depth(BufferDepth)`) gets the
    instantiating module's own overridden value. A module instantiated with different values
    in different places keeps the last one."""
    modules = {path: m[1] for path, text in texts.items() if (m := re.search(r'\bmodule\s+(\w+)', text))}
    insts = []  # (parent file, child module, {parameter: expression})
    for path, text in texts.items():
        for m in re.finditer(r'\b(\w+)\s*#\s*\(', text):
            end = balanced(text, m.end() - 1)
            if not re.match(r'\s*\w+\s*\(', text[end:]):
                continue
            body = text[m.end():end - 1]
            assigns = {}
            for a in re.finditer(r'\.(\w+)\s*\(', body):
                assigns[a[1]] = body[a.end():balanced(body, a.end() - 1) - 1]
            insts.append((path, m[1], assigns))
    overrides = {}
    for _ in range(8):  # deep enough for any hierarchy we'll see
        for path, child, assigns in insts:
            params = file_params(texts[path], base, overrides.get(modules.get(path), {}))
            for name, expr in assigns.items():
                try:
                    overrides.setdefault(child, {})[name] = sv_eval(expr, params)
                except Exception:
                    pass
    return modules, overrides


def rtl_widths(rtl, skip=()):
    """(name -> set of declared widths across rtl, names declared outside skipped files).
    Parameters take the values the modules are instantiated with, where they can be worked out."""
    types = {**BUILTIN, **typedef_widths(rtl)}
    decl = re.compile(r'^\s*(?:input|output|inout)?\s*(?:var\s+)?(?:\w+::)?(' + '|'.join(map(re.escape, types))
                      + r')\b\s*(?:signed\s+)?(\[[^\]]+\])?\s*(.*)$')
    widths, own = {}, set()
    pkg_params = package_params(rtl)
    texts = {path: strip_comments(open(path).read()) for path in sv_files(rtl)}
    modules, overrides = param_overrides(texts, pkg_params)
    for path, text in texts.items():
        params = dict(pkg_params)
        given = overrides.get(modules.get(path), {})
        skipped = os.path.basename(path) in skip
        for line in text.splitlines():
            m = PARAM.match(line)
            if m:
                try:
                    params[m[2]] = given[m[2]] if m[1] == 'parameter' and m[2] in given \
                        else sv_eval(m[3], params)
                except Exception:
                    pass
                continue
            m = decl.match(line)
            if not m:
                continue
            typ, rng, rest = m.groups()
            if rng:
                try:
                    width = eval_width(rng[1:-1], params)
                except Exception:  # a parameter we can't evaluate
                    continue
            else:
                width = types[typ]
            rest = re.sub(r'\[[^\]]*\]', '', rest).split('=')[0]  # unpacked dims, initializers
            for name in re.split(r'[,;)\s]+', rest):
                if re.fullmatch(r'[A-Za-z_]\w*', name) and name not in types:
                    widths.setdefault(name, set()).add(width)
                    if not skipped:
                        own.add(name)
    return widths, own


def width_of(value):
    """A YAML entry's width: `name: 32` or `name: {width: 32, ...}`."""
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, dict) and isinstance(value.get('width'), int):
        return value['width']
    return None


def yaml_signals(d):
    """(where, name, width) for every signal with a width in the YAML spec."""
    summary = d.get('summary') or {}
    for section in ('outputs', 'bus'):
        for name, value in (summary.get(section) or {}).items():
            yield f'summary.{section}', name, width_of(value)
    for reg, r in (d.get('pipeline_registers') or {}).items():
        for name, value in ((r or {}).get('fields') or {}).items():
            yield reg, name, width_of(value)
    stages = d.get('stages') or {}
    blocks = [(f'{st}.{b}', blk) for st, s in stages.items() for b, blk in ((s or {}).get('blocks') or {}).items()]
    blocks += [(b, blk) for b, blk in (d.get('blocks') or {}).items()]  # unpipelined designs
    for where, b in blocks:
        for part in ('in', 'out', 'internal'):
            part_map = (b or {}).get(part)
            if not isinstance(part_map, dict):
                continue
            for name, value in part_map.items():
                if width_of(value) is not None:
                    yield f'{where}.{part}', name, width_of(value)
                elif isinstance(value, dict):  # a group, like an ALU's units
                    for name2, value2 in value.items():
                        if width_of(value2) is not None:
                            yield f'{where}.{part}.{name}', name2, width_of(value2)


def dot_signals(text):
    """(where, name, width) for every `name [width]` label in a .dot (HTML labels included)."""
    text = html.unescape(re.sub(r'<[^>]+>', ' ', text))
    for name, width in re.findall(r'([A-Za-z_][\w.]*(?:\[\d+(?::\d+)?\])?) \[(\d+)\]', text):
        yield 'dot', name.split('.')[-1], int(width)


def check(where, name, width, widths):
    m = re.fullmatch(r'([A-Za-z_]\w*)(?:\[(\d+)(?::(\d+))?\])?', str(name).strip())
    if not m:
        return None
    base, hi, lo = m.groups()
    if base not in widths:
        return f'{where}: {name} is not declared in the RTL'
    if width is None:
        return f'{where}: {name} has no width'
    if hi is not None:
        bits = int(hi) - int(lo if lo is not None else hi) + 1
        if width != bits:
            return f'{where}: {name} is labeled [{width}], but the slice is {bits} bits'
    elif width not in widths[base]:
        return f'{where}: {name} is labeled [{width}], but the RTL declares it {sorted(widths[base])}'
    return None


def names_main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--rtl', default='rtl')
    ap.add_argument('--yaml', default='diagrams/block_diagram.yaml')
    ap.add_argument('--dot', default='diagrams/block_diagram.dot')
    ap.add_argument('--missing', action='store_true', help='also list RTL names the YAML never mentions')
    ap.add_argument('--skip-file', action='append', default=[], help='RTL file to leave out of --missing')
    args = ap.parse_args(argv)

    widths, own = rtl_widths(args.rtl, set(args.skip_file))
    problems, yaml_text = [], None
    sources = []
    if os.path.exists(args.yaml):
        try:
            import yaml
        except ImportError:
            sys.exit('check_diagram.py names needs PyYAML for the YAML spec: pip install pyyaml')
        yaml_text = open(args.yaml).read()
        sources.append((args.yaml, yaml_signals(yaml.safe_load(yaml_text) or {})))
    if os.path.exists(args.dot):
        sources.append((args.dot, dot_signals(open(args.dot).read())))
    if not sources:
        sys.exit(f'neither {args.yaml} nor {args.dot} exists')

    for source, signals in sources:
        count = 0
        for where, name, width in signals:
            count += 1
            problem = check(where, name, width, widths)
            if problem:
                problems.append(problem)
        print(f'{source}: {count} signals checked')
    for p in problems:
        print('  ' + p)

    missing = []
    if args.missing and yaml_text is not None:
        mentioned = set(re.findall(r'[A-Za-z_]\w*', yaml_text))
        missing = sorted(n for n in own if n not in mentioned)
        print(f'RTL names the YAML never mentions ({len(missing)}): ' + (', '.join(missing) or 'none'))

    if problems:
        sys.exit(f"{len(problems)} labels don't match the RTL")
    print('Every name and width matches the RTL')


# ==============================================================================================
# The wires

LABEL = re.compile(r'([A-Za-z_]\w*(?:\[\d+(?::\d+)?\])?)\s*\[(\d+)\]')
SEQUENTIAL = ('$dff', '$adff', '$sdff', '$dffe', '$adffe', '$sdffe', '$sdffce',
              '$aldff', '$aldffe', '$dffsr', '$dffsre', '$dlatch', '$adlatch', '$memrd', '$memrd_v2')


def tool(name):
    found = os.environ.get(name.upper())
    if found:
        return found
    for d in os.environ.get('PATH', '').split(os.pathsep) + ['/opt/oss-cad-suite/latest/bin']:
        p = os.path.join(d, name)
        if os.access(p, os.X_OK):
            return p
    sys.exit(f'check_diagram.py wiring needs {name} (OSS CAD Suite has it in /opt/oss-cad-suite/latest/bin)')


def rtl_files(rtl):
    """Headers, then packages (a cpu_pkg first), then everything else."""
    files = sorted(glob.glob(os.path.join(rtl, '**', '*.vh'), recursive=True))
    pkgs = sorted(glob.glob(os.path.join(rtl, '**', 'pkg', '*.sv'), recursive=True))
    pkgs.sort(key=lambda f: 'cpu_pkg' not in f)
    rest = [f for f in sorted(glob.glob(os.path.join(rtl, '**', '*.sv'), recursive=True)) if f not in pkgs]
    rest += sorted(glob.glob(os.path.join(rtl, '**', '*.v'), recursive=True))
    return files + pkgs + rest


def read_netlist(rtl, top, defines):
    files = rtl_files(rtl)
    if any(' ' in f for f in files):
        sys.exit('Yosys scripts can\'t take a path with a space in it: ' + rtl)
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, 'flat.json')
        script = ('plugin -i slang; read_slang --single-unit ' + ' '.join(f'-D {d}' for d in defines)
                  + f' -top {top} ' + ' '.join(files)
                  + f'; hierarchy -top {top}; proc; flatten; write_json {out}')
        r = subprocess.run([tool('yosys'), '-q', '-p', script], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit('yosys failed:\n' + r.stdout + r.stderr)
        return json.load(open(out))['modules'][top]


class Netlist:
    def __init__(self, module):
        self.nets = {}
        for name, v in module['netnames'].items():
            if not v.get('hide_name'):
                self.nets[name.replace('\\', '')] = (v['bits'], v.get('offset', 0))
        self.driver = {}      # bit -> cell driving it
        self.mem_writes = {}  # MEMID -> input bits of its write ports
        for cell in module['cells'].values():
            dirs = cell.get('port_directions', {})
            for port, bits in cell['connections'].items():
                if dirs.get(port) == 'output':
                    for b in bits:
                        self.driver[b] = cell
            if cell['type'].startswith('$memwr'):
                mem = cell['parameters'].get('MEMID')
                self.mem_writes.setdefault(mem, []).extend(
                    b for p, bits in cell['connections'].items() if dirs.get(p) == 'input' for b in bits)

    def candidates(self, ref, scope=None):
        """Bit lists of every net a name like `rdata1` or `head_word[31:16]` could mean."""
        m = re.fullmatch(r'([A-Za-z_]\w*)(?:\[(\d+)(?::(\d+))?\])?', ref)
        if not m:
            return []
        name, hi, lo = m[1], m[2], m[3]
        if scope and f'{scope}.{name}' in self.nets:
            names = [f'{scope}.{name}']
        else:
            names = [n for n in self.nets if n == name or n.endswith('.' + name)]
        out = []
        for n in names:
            bits, offset = self.nets[n]
            if hi is not None:
                h = int(hi); l = int(lo) if lo is not None else h
                bits = bits[l - offset:h - offset + 1]
            out.append([b for b in bits if not isinstance(b, str)])  # drop constant bits
        return [b for b in out if b]

    def cone(self, bits):
        """Every bit that can reach `bits`: through combinational cells, plus one
        register (flip-flop or memory) when `bits` is that register's output."""
        def inputs(cell):
            dirs = cell.get('port_directions', {})
            return [b for p, pb in cell['connections'].items() if dirs.get(p) == 'input' for b in pb
                    if not isinstance(b, str)]

        def through_bufs(b):
            """The bit behind any $buf cells (slang puts one between a port and its register)."""
            for _ in range(64):
                cell = self.driver.get(b)
                if cell is None or cell['type'] != '$buf':
                    return b
                ins, outs = cell['connections']['A'], cell['connections']['Y']
                src = ins[outs.index(b)]
                if isinstance(src, str):
                    return b
                seen.add(b)
                b = src
            return b

        seen, stack = set(), []
        for b in bits:  # the head may be a register: cross it once
            seen.add(b)
            b = through_bufs(b)
            seen.add(b)
            cell = self.driver.get(b)
            if cell is not None and cell['type'] in SEQUENTIAL:
                stack.extend(inputs(cell))
                if cell['type'].startswith('$memrd'):
                    stack.extend(self.mem_writes.get(cell['parameters'].get('MEMID'), []))
            else:
                stack.append(b)
                seen.discard(b)
        while stack:
            b = stack.pop()
            if b in seen:
                continue
            seen.add(b)
            cell = self.driver.get(b)
            if cell is None or cell['type'] in SEQUENTIAL:
                continue
            stack.extend(inputs(cell))
        return seen

    def feeds(self, a_refs, b_refs):
        return any(set(a) & self.cone(b) for a in a_refs for b in b_refs)


def read_dot(path):
    r = subprocess.run([tool('dot'), '-Tjson0', path], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit('dot failed:\n' + r.stderr)
    d = json.loads(r.stdout)
    nodes = {o['_gvid']: o for o in d['objects'] if 'nodes' not in o and 'subgraphs' not in o}
    return nodes, d.get('edges', [])


def port_names(label):
    """PORT id -> the signal its cell names (None for an unnamed `[8]` cell)."""
    cells = {}
    for m in re.finditer(r'<TD[^>]*\bPORT="([^"]+)"[^>]*>(.*?)</TD>', label or '', re.S | re.I):
        text = html.unescape(re.sub(r'<[^>]+>', ' ', m[2]))
        found = LABEL.search(text)
        cells[m[1]] = found[1] if found else None
    return cells


def wiring_main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--rtl', default='rtl')
    ap.add_argument('--top', default='cpu_core')
    ap.add_argument('--dot', default='diagrams/block_diagram.dot')
    ap.add_argument('--external', action='append', default=[], help='node outside the top module')
    ap.add_argument('--list-unchecked', action='store_true', help='name the wires that went unchecked')
    ap.add_argument('-D', dest='defines', action='append', default=None,
                    help='preprocessor define (default: TARGET_FPGA, as the course synthesis uses)')
    args = ap.parse_args(argv)

    net = Netlist(read_netlist(args.rtl, args.top, args.defines if args.defines is not None else ['TARGET_FPGA']))
    nodes, edges = read_dot(args.dot)
    cells = {gv: port_names(n.get('label')) for gv, n in nodes.items()}

    problems, full, half, unchecked, skipped = [], 0, 0, 0, []
    for e in edges:
        if 'invis' in e.get('style', ''):
            continue
        t, h = nodes[e['tail']], nodes[e['head']]

        def end(node, gv, port):
            if node['name'] in args.external:
                return None, None
            port = (port or '').split(':')[0]
            name = cells[gv].get(port) if port else None
            return name, node.get('rtl')

        tn, ts = end(t, e['tail'], e.get('tailport'))
        hn, hs = end(h, e['head'], e.get('headport'))
        found = LABEL.fullmatch(html.unescape(e.get('label', '')).strip())
        ln = found[1] if found else None
        what = f"{t['name']}{':' + tn if tn else ''} -> {h['name']}{':' + hn if hn else ''}"

        refs = {}
        for ref, scope in ((tn, ts), (hn, hs), (ln, None)):
            if ref and ref not in refs:
                refs[ref] = net.candidates(ref, scope)
                if not refs[ref]:
                    problems.append(f'{what}: no net named {ref} in {args.top}')
        if any(r and not refs[r] for r in (tn, hn, ln)):
            continue

        pairs = [(tn, ln), (ln, hn)] if ln else [(tn, hn)]
        checkable = [(a, b) for a, b in pairs if a and b]
        for a, b in checkable:
            if not net.feeds(refs[a], refs[b]):
                problems.append(f'{what}: {a} doesn\'t feed {b} in the RTL'
                                + (f' (wire labeled {ln})' if ln else ''))
        if not checkable:
            unchecked += 1
            skipped.append(what + (f' [{ln}]' if ln else ''))
        elif len(checkable) == len(pairs) and tn and hn:
            full += 1
        else:
            half += 1

    print(f'{args.dot}: {full} wires checked end to end, {half} at one end '
          f'(the other is unnamed or external), {unchecked} unchecked')
    if args.list_unchecked:
        for w in skipped:
            print('  unchecked: ' + w)
    for p in problems:
        print('  ' + p)
    if problems:
        sys.exit(f'{len(problems)} wires don\'t match the RTL')
    print('Every checked wire is a real connection in the RTL')


def main():
    argv = sys.argv[1:]
    if argv and argv[0] in ('names', 'wiring'):
        return names_main(argv[1:]) if argv[0] == 'names' else wiring_main(argv[1:])
    if argv:
        sys.exit(__doc__)
    external = [x for b in ('bus', 'memory', 'bridge', 'led', 'counter') for x in ('--external', f'OUTSIDE_{b}')]
    checks = [['names'], ['wiring'] + external, ['wiring', '--top', 'top_level', '-D', 'TARGET_FPGA']]
    with concurrent.futures.ThreadPoolExecutor() as pool:
        runs = list(pool.map(lambda c: subprocess.run([sys.executable, os.path.abspath(__file__)] + c, text=True,
                                                      stdout=subprocess.PIPE, stderr=subprocess.STDOUT), checks))
    for r in runs:
        print(r.stdout, end='')
    sys.exit(any(r.returncode for r in runs))


if __name__ == '__main__':
    main()
