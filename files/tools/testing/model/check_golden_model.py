#!/usr/bin/env python3
"""Check the golden model (tools/testing/model/golden_model.py) against expected files it didn't make: every
test program with a .pcs (and .after.dmem, .bus) must come out the same. The model's mistakes
would hide in tests built on it, so this keeps it honest.

    check_golden_model.py      exit 1 if any program differs, a FROM_MODEL program's expected files are
                      out of date, MULS gets a hand-computed case wrong, or no program is found

Only programs with a .pcs are run: those with just a .results.dmem (c/, interrupts/,
benchmarks/02-04, most of custom/) aren't. Expected files that come from this model can't
check it, so those programs never count as agreeing. The stress programs are skipped
(tools/testing/generate/generate_programs.py stress --check, step 3 of just test-all, keeps them up to date).
generate_programs.py custom's FROM_MODEL programs (custom/21_mulStalls) are rerun only to check that
their expected files match the model's output on their .imem. None of the programs compared
runs a MULS, so MULS gets its own check: hand-computed products and flags (muls_cases()).
"""

import glob
import os
import re
import sys

TESTING = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(TESTING, d) for d in ['model', 'generate', 'run']]
import golden_model as iss   # noqa: E402
from generate_programs import FROM_MODEL, program_base, run_model   # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
NORMAL = re.compile(r'^(fetch|read +addr=\S+ \(normal\))')


def body(path, drop_normal=False):
    if not os.path.exists(path):
        return None
    lines = [l.strip() for l in open(path) if l.strip() and not l.strip().startswith('//')]
    return [l for l in lines if not (drop_normal and NORMAL.match(l))]


# MULS Rdm, Rn, Rdm: (Rn, Rdm, C and V before) -> (Rdm after, N, Z). Every product is worked
# out by hand, not by Python's *, so a slip in the model's MULS can't hide in its own arithmetic.
MULS_CASES = [
    (3, 7, 0, 0, 21, 0, 0),
    (0x1234_5678, 0, 1, 1, 0, 0, 1),                    # zero: Z, and C and V kept at 1
    (0xFFFF_FFFF, 0xFFFF_FFFF, 0, 1, 1, 0, 0),          # (2^32 - 1)^2 = 2^64 - 2^33 + 1
    (0x0001_0000, 0x0001_0000, 1, 0, 0, 0, 1),          # 2^32: only the low 32 bits are kept
    (0x8000_0000, 1, 0, 0, 0x8000_0000, 1, 0),          # N from bit 31
    (0xFFFF_FFFD, 5, 1, 1, 0xFFFF_FFF1, 1, 0),          # -3 * 5 = -15
    (0x7FFF_FFFF, 2, 0, 0, 0xFFFF_FFFE, 1, 0),          # signed overflow: V still kept at 0
    (0x0000_FFFF, 0x0001_0001, 0, 0, 0xFFFF_FFFF, 1, 0),  # 65535 * 65537 = 2^32 - 1
    (0xDEAD_BEEF, 0x10, 1, 0, 0xEADB_EEF0, 1, 0),       # * 16: shifts out the top hex digit
    (0x8000_0000, 0x8000_0000, 0, 0, 0, 0, 1),          # 2^62
]


def muls_cases():
    """Each MULS_CASES case on the model, twice: a product of two different values as
    MULS r2, r5, r2 both ways round (Rn = a, Rdm = b, then Rn = b, Rdm = a), and a square as
    MULS r2, r5, r2 and as MULS r3, r3, r3 (Rn = Rdm). N and Z start as the opposite of what's
    expected, so a MULS that fails to set or to clear either one shows; C and V must be kept.
    Hand-encoded (0x4340 | Rn << 3 | Rdm), so program_builder isn't trusted either.
    -> (how many runs, the failures)."""
    runs, bad = 0, []
    for a, b, c, v, product, n, z in MULS_CASES:
        if a != b:
            setups = [(5, 2, {5: a, 2: b}), (5, 2, {5: b, 2: a})]
        else:
            setups = [(5, 2, {5: a, 2: b}), (3, 3, {3: a})]
        for rn, rdm, regs in setups:
            runs += 1
            what = (f'MULS r{rdm}, r{rn}, r{rdm} with '
                    + ' '.join(f'r{r}={x:#010x}' for r, x in regs.items())
                    + f' NZCV={1 - n}{1 - z}{c}{v}')
            word = 0x4340 | rn << 3 | rdm
            try:
                m = iss.Machine({0: word & 0xFF, 1: word >> 8, 2: 0x00, 3: 0xDE})  # MULS; udf #0
                for r, x in regs.items():
                    m.r[r] = x
                m.n, m.z, m.c, m.v = 1 - n, 1 - z, c, v
                m.run()
            except Exception as e:       # (any: a crash here mustn't hide the other results)
                bad.append(f'{what}: the model raised {type(e).__name__}: {e}')
                continue
            got = (m.r[rdm], int(m.n), int(m.z), int(m.c), int(m.v))
            kept = all(m.r[r] == x for r, x in regs.items() if r != rdm)
            if got != (product, n, z, c, v) or not kept:
                bad.append(f'{what}: got r{rdm}={got[0]:#010x} NZCV={"".join(map(str, got[1:]))}'
                           + ('' if kept else ', Rn changed')
                           + f', expected r{rdm}={product:#010x} NZCV={n}{z}{c}{v}')
    return runs, bad


def crashed(e):
    """An exception from the model, for a FAIL line."""
    return f'the model stopped on it: {type(e).__name__}: {e}'


def from_model_mismatches(prog):
    """A FROM_MODEL program's .pcs and .results.dmem against a fresh run of run_model() on its
    .imem: which differ ([] if none), or a crash. What the files say is the model's own output,
    so a match only shows that they were rebuilt since the .imem or the model last changed."""
    base = program_base(prog)
    try:
        m = run_model(prog)
    except Exception as e:               # (any: a crash here mustn't hide the rest of the report)
        return [crashed(e)]
    differ = []
    if body(base + '.pcs') != [f'pc={p:08x}' for p in m.pcs]:
        differ.append('.pcs')
    results = body(base + '.results.dmem')
    if not results:
        differ.append('.results.dmem (no bytes in it)')
    for line in results:
        fields = line.split()            # "@<offset> <byte>", maybe with a // comment after
        try:
            same = m.sram.get(int(fields[0].lstrip('@'), 16)) == int(fields[1], 16)
        except (IndexError, ValueError):
            same = False                 # (a line that isn't a byte: report it, don't crash)
        if not same:
            differ.append('.results.dmem')
            break
    return differ


def main():
    ok, bad, skipped, setup, fresh = 0, [], [], [], 0
    progs = os.path.join(ROOT, 'test_programs')
    pattern = glob.escape(progs)         # (a [ or ] in the checkout's path isn't a pattern)
    muls_runs, muls_bad = muls_cases()   # (first: whether the model's MULS is right shapes the
                                         # advice for FROM_MODEL programs below)
    stale = {}
    for prog in FROM_MODEL:
        base = program_base(prog)
        missing = [ext for ext in ('.imem', '.pcs', '.results.dmem')
                   if not os.path.exists(base + ext)]
        if not os.path.isdir(os.path.join(progs, prog)):
            setup.append(f'{prog}: in generate_programs.py custom\'s FROM_MODEL, but no such program')
        elif missing:
            setup.append(f'{prog}: in FROM_MODEL, but it has no {" or ".join(missing)}')
        else:
            stale[prog] = from_model_mismatches(prog)
            fresh += not stale[prog]
    for d in sorted(glob.glob(os.path.join(pattern, '*', '[0-9]*_*/'))):
        prog = os.path.relpath(d, progs).replace(os.sep, '/')
        if prog.startswith('stress/') or prog in FROM_MODEL:
            continue                     # (counted in the summary)
        name = re.sub(r'^\d+_', '', os.path.basename(d.rstrip('/')))
        base = d + name
        if not (os.path.exists(base + '.imem') and os.path.exists(base + '.pcs')):
            continue
        try:
            m = iss.load_program(base)
            m.run()
        except iss.Unmodeled as e:
            # It takes an exception, or runs CPS/MRS/MSR: the model has neither
            skipped.append(f'{os.path.relpath(d, ROOT)}: {e}')
            continue
        except iss.Unpredictable as e:
            bad.append(f'{os.path.relpath(d, ROOT)}: {e}')
            continue
        except Exception as e:           # (a bug in the model, or a bad .imem: report it)
            bad.append(f'{os.path.relpath(d, ROOT)}: {crashed(e)}')
            continue
        diffs = []
        if body(base + '.pcs') != [f'pc={p:08x}' for p in m.pcs]:
            diffs.append('pcs')
        exp = body(base + '.after.dmem')
        if exp is not None and exp != [f'@{o:08x} {b:02x}' for o, b in sorted(m.sram.items())]:
            diffs.append('after.dmem')
        exp = body(base + '.bus', True)
        if exp is not None and exp != [l for l in m.bus if not NORMAL.match(l)]:
            diffs.append('bus')
        if diffs:
            bad.append(f'{os.path.relpath(d, ROOT)}: {", ".join(diffs)} differ')
        else:
            ok += 1
    if ok + len(bad) + len(skipped) == 0:
        setup.append(f'no programs with a .imem and a .pcs found under {progs}')
    # A FROM_MODEL program whose files no longer match the model: its .imem changed (rerun
    # generate_programs.py custom), or the model did. Rerunning would copy a model bug into the files, so
    # that's advised only when the model passes everything else here. Even then, a FROM_MODEL
    # program reads COUNT, which no other program here does, so a change to the model's counter
    # would show only in it.
    model_ok = not (bad or muls_bad)
    for prog, differ in stale.items():
        if not differ:
            continue
        if differ[0].startswith('the model stopped'):
            setup.append(f'{prog}: {differ[0]}')
            continue
        what = f'{prog}: {", ".join(differ)} differ from the model\'s output on its .imem'
        if model_ok:
            setup.append(f'{what}. The model passes every other check here, so most likely the '
                         f'.imem changed: rerun tools/testing/generate/generate_programs.py custom {prog}. (Unless '
                         f'golden_model.py\'s counter (COUNT) changed: only this program reads it '
                         f'here. Check git diff tools/testing/model/golden_model.py first.)')
        else:
            setup.append(f'{what}. The model fails other checks here (below): fix it first; '
                         f'don\'t rerun generate_programs.py custom, which would copy its output in')
    stress = sum(1 for d in glob.glob(os.path.join(pattern, 'stress', '[0-9]*_*/'))
                 if os.path.exists(d + re.sub(r'^\d+_', '', os.path.basename(d.rstrip('/')))
                                   + '.imem'))
    for s in skipped:
        print('SKIP', s)
    if stress:
        print(f'SKIP test_programs/stress/ ({stress} programs): their expected files come from '
              f'this model (generate_programs.py stress --check keeps them up to date)')
    for b in setup + bad + muls_bad:
        print('FAIL', b)
    print(f'golden model: {ok} programs agree with their expected files, {len(bad)} differ, '
          f'{len(skipped)} skipped (exceptions, which the model doesn\'t have); '
          f'expected files from the model: {fresh} of {len(FROM_MODEL)} match it; '
          f'MULS: {muls_runs - len(muls_bad)} of {muls_runs} runs of the {len(MULS_CASES)} '
          f'hand-computed products agree')
    sys.exit(1 if bad or setup or muls_bad else 0)


if __name__ == '__main__':
    main()
