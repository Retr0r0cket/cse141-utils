#!/usr/bin/env python3
"""The expected files of our handwritten exception and interrupt programs in test_programs/custom/
(week 9): each one's .results.dmem and .irqs, with the addresses in them taken from the program's
own symbols, so they never go stale by hand.

    custom_expected.py [program ...]     e.g. custom/13_irqAtHints (default: every one below)

For each program it runs `just assemble` (which writes the .imem and build/asm/<program>.elf),
reads the ELF's symbols with arm-none-eabi-nm, and writes the files. The golden model has no
exceptions, so what each program must leave in SRAM is written out here, from its .s file's
header; the addresses (a faulting instruction's, where an interrupt is raised) come from its
labels. custom/21_mulStalls has no exceptions, so its .pcs and .results.dmem come from the
golden model, with a stand-in COUNT (the program never branches on it). Run it after changing
any of these programs' .s.
"""

import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import thumb_iss  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REBUILD = '(Addresses from the ELF\'s symbols: tools/custom_expected.py rebuilds this file.)'

# The programs whose expected files (.pcs, .results.dmem) come from the golden model itself,
# through run_model(). tools/check_iss.py doesn't count them as agreeing with the model (that
# would check the model against its own output); it only checks that their files are up to date
# with their .imem. run_model() refuses any program not listed here.
FROM_MODEL = {
    'custom/21_mulStalls': '.pcs and .results.dmem come from the golden model (custom_expected.py)',
}


def program_base(prog):
    """'custom/21_mulStalls' -> <repo>/test_programs/custom/21_mulStalls/mulStalls"""
    return os.path.join(ROOT, 'test_programs', prog, re.sub(r'^\d+_', '', os.path.basename(prog)))


def run_model(prog):
    """The golden model on a FROM_MODEL program's .imem, with COUNT always read as 0: no
    FROM_MODEL program's PCs, nor the words its .results.dmem checks, depend on COUNT.
    -> the Machine, halted. A program not in FROM_MODEL is refused, so none can take its
    expected files from the model without tools/check_iss.py knowing."""
    if prog not in FROM_MODEL:
        raise ValueError(f'{prog}: not in FROM_MODEL (custom_expected.py): add it there before '
                         'making its expected files with the model')
    m = thumb_iss.load_program(program_base(prog))
    m.counter = lambda machine: 0
    m.run()
    return m


class Program:
    def __init__(self, prog):
        self.prog = prog
        self.name = re.sub(r'^\d+_', '', os.path.basename(prog))
        self.base = program_base(prog)
        asm = subprocess.run(['just', 'assemble', prog], cwd=ROOT, capture_output=True, text=True)
        if asm.returncode:
            sys.exit(f'just assemble {prog} failed:\n{asm.stdout}{asm.stderr}')
        elf = os.path.join(ROOT, 'build', 'asm', prog.replace('/', '_') + '.elf')
        nm = subprocess.run(['arm-none-eabi-nm', elf], capture_output=True, text=True, check=True)
        self.syms = {f[2]: int(f[0], 16) for f in (line.split() for line in nm.stdout.splitlines())
                     if len(f) == 3}

    def results(self, words, header):
        """.results.dmem: {SRAM offset: word}, little-endian bytes."""
        lines = [f'// {h}' for h in header]
        for off in sorted(words):
            lines += [f'@{off + b:08x} {words[off] >> (8 * b) & 0xFF:02x}' for b in range(4)]
        self.write('.results.dmem', lines)

    def irqs(self, events, header):
        """.irqs: one event per line, with {label} for a label's address."""
        addr = {k: f'0x{v:08x}' for k, v in self.syms.items()}
        self.write('.irqs', [f'// {h}' for h in header + [REBUILD]] + [e.format(**addr) for e in events])

    def write(self, ext, lines):
        with open(self.base + ext, 'w') as f:
            f.write('\n'.join(lines) + '\n')
        print(f'wrote {os.path.relpath(self.base + ext, ROOT)}')


def it_faults(p):
    words = {0: 19, 0x60: 19, 0x64: 0x11, 0x68: 0x22, 0x6c: 0x33, 0x70: 0x44, 0x74: 0x55,
             0x78: 0x6000_0000}
    for i in range(19):
        words[4 + 4 * i] = p.syms[f'it_{i:02d}']
    p.results(words, [
        'Expected: 19 HardFaults (0x20000000), each logged with its IT\'s address',
        '(0x20000004 up: it_00 to it_18, from the ELF), the 19 ADDs after them each run',
        'once (0x20000060), r0-r3 and r12 kept (0x64-0x74), and the APSR, Z and C',
        '(0x78). The rest of SRAM (the stack) isn\'t checked.'])


def misc_control_faults(p):
    bad = sorted(v for k, v in p.syms.items() if k.startswith('und_'))
    words = {0: len(bad), 0x60: len(bad)}
    for i, a in enumerate(bad):
        words[4 + 4 * i] = a
    p.results(words, [
        f'Expected: {len(bad)} HardFaults (0x20000000), each logged with its instruction\'s',
        'address (0x20000004 up: und_00 ..., from the ELF), none for the DSB, DMB and ISB',
        f'beside them, and the {len(bad)} ADDs after them each run once (0x20000060). The',
        'rest of SRAM (the stack) isn\'t checked.'])


def wfi_wake(p):
    p.results({0: 0x600D_600D, 4: 0xF, 8: 1, 12: 1, 16: 1, 20: 1, 0x18: 0xF}, [
        'Expected: the pass word (0x20000000), every handler\'s flag (0x04: 0xf), each',
        'handler run exactly once (0x08 IRQ0, 0x0c IRQ2, 0x10 SysTick, 0x14 IRQ1), and every',
        'loop woken before its timeout (0x18: 0xf). The rest of SRAM (the stack) isn\'t checked.'])
    p.irqs(['irq0 at pc {wfi_irq0} nth 4',
            'irq2 at pc {wfe_irq2} nth 2 delay 10 until pc {IRQ2_Handler}'], [
        '1. IRQ0, a pulse, when the WFI at wfi_irq0 is in execute the 4th time.',
        '2. IRQ2, 10 cycles after the WFE at wfe_irq2 is in execute the 2nd time, held',
        '   until its handler is in execute.'])


def barriers_in_handlers(p):
    p.results({0: 0x600D_600D, 4: 0x82, 8: 0x41, 0x0c: 1, 0x10: 0x3b, 0x14: 1,
               0x18: p.syms['udf_1'], 0x1c: 3}, [
        'Expected: the pass word (0x20000000: main\'s registers and flags back after each',
        'return), the SVC handler\'s words (0x04: 0x82, 0x08: 0x41), IRQ0\'s one run and its',
        'LED value (0x0c: 1, 0x10: 0x3b), the HardFault\'s one run and the UDF\'s address',
        '(0x14: 1, 0x18: udf_1, from the ELF), and main\'s three ADDs (0x1c: 3). The rest of',
        'SRAM (the stack) isn\'t checked.'])
    p.irqs(['irq0 at pc {dmb_irq0} nth 3'], [
        'IRQ0, a pulse, when the DMB at dmb_irq0 is in execute the 3rd time.'])


def irq_at_hints(p):
    p.results({0: 0x600D_600D, 4: 18, 8: 9, 12: 9, 0x10: 34, 0x14: 17, 0x18: 0}, [
        'Expected: the pass word (0x20000000), 18 handler runs (0x04), 9 each for IRQ0',
        'and IRQ2 (0x08, 0x0c), every ADD run once (0x10: 34), no run while PRIMASK was set',
        '(0x14: 17), and no wait timed out (0x18: 0). The rest of SRAM (the stack) isn\'t',
        'checked.'])
    p.irqs(['irq0 at pc {h01}', 'irq2 at pc {before02}', 'irq0 at pc {h03} delay 1',
            'irq2 at pc {h04} delay 2', 'irq2 at pc {h05}', 'irq0 at pc {h06}', 'irq2 at pc {h07}',
            'irq0 at pc {h08}', 'irq2 at pc {h09}', 'irq0 at pc {h10}', 'irq2 at pc {h11}',
            'irq0 at pc {h12}', 'irq2 at pc {h13} delay 1', 'irq0 at pc {h14} delay 2',
            'irq2 at pc {h15}', 'irq0 at pc {h16}', 'irq2 at pc {h16}', 'irq0 at pc {h17}'], [
        'A pulse on IRQ0 or IRQ2 the cycle after each case\'s hint or barrier is in',
        'execute (with delay: 1 or 2 cycles later). Case 2 is at the instruction before its',
        'WFI; case 16 raises both lines at once. In the order of irqAtHints.s\'s cases 1-17.'])


M32 = 0xFFFF_FFFF


def mul_stalls(p):
    """The golden model runs it, with COUNT always 0, so every case's (cycles - expected) is
    nonzero and LED 0 is written with 0: but the PCs and the products don't depend on COUNT."""
    m = run_model(p.prog)
    sram = lambda off: sum(m.sram[off + b] << (8 * b) for b in range(4))
    cases = sum(1 for k in p.syms if re.fullmatch(r'CYC\d+', k))
    words = {8 * i: sram(8 * i) for i in range(cases)}
    words[0x304], words[0x308] = sram(0x304), sram(0x308)
    p.results(words, [
        f'Expected: each of the {cases} cases\' product (0x20000000 + 8 * case; the word after',
        'each, its cycles, isn\'t checked), and the words cases 13 and 14 stored (0x20000304,',
        '0x20000308). From the golden model (tools/custom_expected.py), which agrees with',
        'candidates 1 and 2. The rest of SRAM isn\'t checked.'])
    header = ['From the golden model (tools/custom_expected.py), COUNT read as 0: the PCs don\'t',
              'depend on it.']
    p.write('.pcs', [f'// {h}' for h in header]
            + ['// Expected PC of each instruction the core runs, in order, and the halt last.']
            + [f'pc={pc:08x}' for pc in m.pcs])
    p.write('.led_on', [
        '// LED 0 must come on (at any cycle): the program writes it with 1 only if every',
        '// case took exactly its cycles (the CYC values in mulStalls.s, candidate 1\'s at zero',
        '// waits). Checked only without waits (the AHB-Lite suite skips .led_on with waits).',
        '0 1000000 0'])


def mul_exceptions(p):
    a, b = 0x1234_5678, 0x9ABC_DEF1
    r0, r1, r2, r3 = 0x10001, b, a, 3           # part 2's chain, in program order
    r0 = r0 * r1 & M32                          # m1
    r1 = r1 * r2 & M32                          # m2
    r3 = (r3 + 1) * r0 & M32                    # pre_m3, m3
    r3 = r3 + 1 & M32                           # pre_m4
    r2 = r2 * r3 & M32                          # m4
    r0 = r0 * r1 & M32                          # m5
    r0 = r0 * r0 & M32                          # m6
    for _ in range(4):
        r1 = r1 * r3 & M32                      # lm
    r2 = r2 * r0 & M32                          # m7
    r2 = r2 * r2 & M32                          # m8
    acc = 1
    for _ in range(7):                          # 4 IRQ0 runs, 3 IRQ2 runs
        acc = (3 * acc + 1) ** 2 & M32
    p.results({0: 0x600D_600D, 4: (a * b) ** 2 & M32, 8: a * b & M32, 0x0c: 7, 0x10: 4, 0x14: 3,
               0x18: acc, 0x1c: r0, 0x20: r1, 0x24: r2, 0x28: r3}, [
        'Expected: the pass word (0x20000000: C and V kept, N and Z the MUL\'s), the SVC',
        'handler\'s (A * B)^2 (0x04), main\'s A * B after the SVC (0x08), main\'s 7 ADDs (0x0c),',
        '4 IRQ0 and 3 IRQ2 runs (0x10, 0x14), the handlers\' accumulator (0x18), and r0-r3',
        'after the chain of MULs (0x1c-0x28), each MUL run exactly once. The rest of SRAM',
        '(the stack) isn\'t checked.'])
    p.irqs(['irq0 at pc {pre_m1}', 'irq2 at pc {m2}', 'irq0 at pc {pre_m3}',
            'irq2 at pc {pre_m4} delay 1', 'irq0 at pc {m5}', 'irq2 at pc {lm} nth 3 for 3',
            'irq0 at pc {m7} for 4'], [
        'In the order of mulExceptions.s\'s part 2: IRQ0 high while m1 is in execute; IRQ2',
        'the cycle after m2; IRQ0 while m3 waits for r3; IRQ2 a cycle after that, at m4;',
        'IRQ0 after m5, so m6 runs right after the return; IRQ2 at the loop\'s MUL, its 3rd',
        'time, for 3 cycles; IRQ0 at m7, for 4 cycles.'])


PROGRAMS = {
    'custom/09_itFaults': it_faults,
    'custom/10_miscControlFaults': misc_control_faults,
    'custom/11_wfiWake': wfi_wake,
    'custom/12_barriersInHandlers': barriers_in_handlers,
    'custom/13_irqAtHints': irq_at_hints,
    'custom/21_mulStalls': mul_stalls,
    'custom/22_mulExceptions': mul_exceptions,
}


def main():
    names = [a.strip('/').removeprefix('test_programs/') for a in sys.argv[1:]] or list(PROGRAMS)
    for prog in names:
        if prog not in PROGRAMS:
            sys.exit(f'{prog}: not one of {", ".join(PROGRAMS)}')
        PROGRAMS[prog](Program(prog))


if __name__ == '__main__':
    main()
