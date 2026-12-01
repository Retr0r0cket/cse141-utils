#!/usr/bin/env python3
"""Generated test programs (generate_programs.py stress, fuzz_random_programs.py), assembled by the course's toolchain
(arm-none-eabi-as and -ld, as `just assemble` uses). This only writes assembly text: labels, the
instructions by name, and helpers to build constants and capture the flags.

    a = Asm()
    a.movs(0, 5); a.label('top'); a.subs_imm8(0, 1); a.bcond('ne', 'top'); a.halt()
    text = a.imem(['a comment for the header'])

Where the assembler would choose another encoding than the one a test is for (a hint that isn't
a NOP, ADDS #imm3 with Rd = Rn, CMP of two low registers in T2), the line is a raw .inst.

The programs have a layout of their own, not startup/vectors.s's: every vector but reset points
at FAULT_STUB, a halt, so an unexpected exception stops at once (and fails the .pcs).
"""
import os
import shutil
import subprocess
import tempfile

COND = ['eq', 'ne', 'cs', 'cc', 'mi', 'pl', 'vs', 'vc', 'hi', 'ls', 'ge', 'lt', 'gt', 'le']
SP_RESET = 0x2000_0400
VECTORS = 19
FAULT_STUB = 4 * VECTORS            # 0x4c: udf #0
CODE_BASE = FAULT_STUB + 4          # 0x50: reset (after the stub and a nop to align)

# The registers flag capture uses: 8, 4, 2, 1, 0 (set by Asm.prologue)
FLAG_N, FLAG_Z, FLAG_C, FLAG_V, ZERO = 8, 9, 10, 11, 12


def tool(name):
    return shutil.which(name) or name


class Asm:
    def __init__(self):
        self.lines = []             # (the assembly, its size in bytes)
        self.n = 0
        self.at = CODE_BASE

    # ---- plumbing -------------------------------------------------------------------------

    def fresh(self, stem='L'):
        self.n += 1
        return f'{stem}{self.n}'

    def emit(self, text, size=2):
        self.lines.append((text, size))
        self.at += size

    def label(self, name):
        self.lines.append((f'{name}:', 0))

    def raw(self, value, note):
        self.emit(f'.inst.n 0x{value:04x}  @ {note}')

    def align4(self):
        if self.at % 4:
            self.raw(0xBF00, 'nop (align)')

    def word(self, value):
        assert self.at % 4 == 0, 'a word must be aligned: align4() first'
        self.emit(f'.word 0x{value & 0xFFFFFFFF:08x}', 4)

    def word_label(self, label, add=0):
        """A word holding a label's address (+ add: 1 for the Thumb bit)."""
        assert self.at % 4 == 0, 'a word must be aligned: align4() first'
        self.emit(f'.word {label} + {add}', 4)

    def ldr_label(self, rt, pool_label):
        """LDR (literal) of the word at pool_label (forward, within 1 KiB)."""
        self.emit(f'ldr r{rt}, {pool_label}')

    def size(self):
        return self.at

    def source(self):
        vectors = [SP_RESET, CODE_BASE | 1] + [FAULT_STUB | 1] * (VECTORS - 2)
        head = ['.syntax unified', '.cpu cortex-m0', '.thumb', '.text'] + [f'.word 0x{v:08x}' for v in vectors]
        return '\n'.join(head + ['udf #0', '.inst.n 0xbf00'] + [t for t, _ in self.lines]) + '\n'

    def imem(self, header):
        """Assemble and link it -> the .imem's text."""
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, 'p')
            with open(path + '.s', 'w') as f:
                f.write(self.source())
            for cmd in (['arm-none-eabi-as', '-mcpu=cortex-m0', '-o', path + '.o', path + '.s'],
                        ['arm-none-eabi-ld', '-Ttext=0', '-e', '0', '-o', path + '.elf', path + '.o'],
                        ['arm-none-eabi-objcopy', '-O', 'binary', '-j', '.text', path + '.elf', path + '.bin']):
                r = subprocess.run([tool(cmd[0])] + cmd[1:], capture_output=True, text=True)
                if r.returncode:
                    raise RuntimeError(f'{cmd[0]} failed:\n{r.stderr[:2000]}')
            with open(path + '.bin', 'rb') as f:
                code = f.read()
        # A line the assembler sized otherwise would shift everything after it
        assert len(code) == self.at, f'{len(code)} bytes assembled, {self.at} expected'
        out = [f'// {line}' for line in header] + ['@00000000']

        def put(at, size, text):
            out.append(' '.join(f'{b:02X}' for b in code[at:at + size]).ljust(12) + f'// {at:04x}: {text}')
        for i in range(VECTORS):
            put(4 * i, 4, 'SP at reset' if i == 0 else 'Reset' if i == 1 else f'vector {i}')
        put(FAULT_STUB, 2, 'udf #0  (every unexpected exception lands here)')
        put(FAULT_STUB + 2, 2, 'nop (align)')
        at = CODE_BASE
        for text, size in self.lines:
            if size:
                put(at, size, text)
            else:
                out.append(f'// {text}')
            at += size
        return '\n'.join(out) + '\n'

    # ---- instructions ---------------------------------------------------------------------

    def movs(self, rd, imm):       self.emit(f'movs r{rd}, #{imm}')
    def cmp_imm(self, rn, imm):    self.emit(f'cmp r{rn}, #{imm}')
    def adds_imm8(self, rd, imm):  self.raw(0x3000 | rd << 8 | imm, f'adds r{rd}, #{imm}')
    def subs_imm8(self, rd, imm):  self.raw(0x3800 | rd << 8 | imm, f'subs r{rd}, #{imm}')
    def adds_reg(self, rd, rn, rm): self.emit(f'adds r{rd}, r{rn}, r{rm}')
    def subs_reg(self, rd, rn, rm): self.emit(f'subs r{rd}, r{rn}, r{rm}')
    def adds_imm3(self, rd, rn, imm): self.raw(0x1C00 | imm << 6 | rn << 3 | rd, f'adds r{rd}, r{rn}, #{imm}')
    def subs_imm3(self, rd, rn, imm): self.raw(0x1E00 | imm << 6 | rn << 3 | rd, f'subs r{rd}, r{rn}, #{imm}')
    # (n is the encoding's imm5: 0 is a shift by 32 for LSRS and ASRS)
    def lsls_imm(self, rd, rm, n): self.emit(f'lsls r{rd}, r{rm}, #{n}')
    def lsrs_imm(self, rd, rm, n): self.emit(f'lsrs r{rd}, r{rm}, #{n or 32}')
    def asrs_imm(self, rd, rm, n): self.emit(f'asrs r{rd}, r{rm}, #{n or 32}')

    def dp(self, name, rdn, rm):
        if name == 'rsbs':
            self.emit(f'rsbs r{rdn}, r{rm}, #0')
        elif name == 'muls':
            self.muls(rdn, rm)
        else:
            self.emit(f'{name} r{rdn}, r{rm}')

    def add_hi(self, rdn, rm): self.raw(0x4400 | (rdn >> 3) << 7 | rm << 3 | rdn & 7, f'add r{rdn}, r{rm}')
    def cmp_hi(self, rn, rm):  self.raw(0x4500 | (rn >> 3) << 7 | rm << 3 | rn & 7, f'cmp r{rn}, r{rm}')
    def mov_hi(self, rd, rm):  self.emit(f'mov r{rd}, r{rm}')
    def bx(self, rm):          self.emit(f'bx r{rm}')
    def blx(self, rm):         self.emit(f'blx r{rm}')
    def ldr_lit(self, rt, imm8): self.emit(f'ldr r{rt}, [pc, #{4 * imm8}]')
    def adr(self, rd, imm8):     self.emit(f'add r{rd}, pc, #{4 * imm8}')
    def ldst_reg(self, name, rt, rn, rm): self.emit(f'{name} r{rt}, [r{rn}, r{rm}]')
    def ldst_imm(self, name, rt, rn, offset): self.emit(f'{name} r{rt}, [r{rn}, #{offset}]')
    def ldr_sp(self, rt, offset):    self.emit(f'ldr r{rt}, [sp, #{offset}]')
    def str_sp(self, rt, offset):    self.emit(f'str r{rt}, [sp, #{offset}]')
    def add_rd_sp(self, rd, offset): self.emit(f'add r{rd}, sp, #{offset}')
    def add_sp(self, offset):        self.emit(f'add sp, #{offset}')
    def sub_sp(self, offset):        self.emit(f'sub sp, #{offset}')

    @staticmethod
    def _reg_list(regs, extra=None):
        assert regs or extra, 'an empty register list'
        return '{' + ', '.join([f'r{r}' for r in sorted(set(regs))] + ([extra] if extra else [])) + '}'

    def push(self, regs, lr=False): self.emit(f'push {self._reg_list(regs, "lr" if lr else None)}')
    def pop(self, regs, pc=False):  self.emit(f'pop {self._reg_list(regs, "pc" if pc else None)}')
    def stm(self, rn, regs):        self.emit(f'stm r{rn}!, {self._reg_list(regs)}')
    def ldm(self, rn, regs):        self.emit(f'ldm r{rn}{"" if rn in regs else "!"}, {self._reg_list(regs)}')
    def ext(self, name, rd, rm):    self.emit(f'{name} r{rd}, r{rm}')
    def rev(self, name, rd, rm):    self.emit(f'{name} r{rd}, r{rm}')
    def muls(self, rdm, rn):        self.emit(f'muls r{rdm}, r{rn}, r{rdm}')

    def hint(self, k):
        """The hint bfk0: NOP, YIELD, WFE, WFI, SEV (0-4), or an unallocated one (5-15)."""
        assert 0 <= k < 16, k
        self.raw(0xBF00 | k << 4, ['nop', 'yield', 'wfe', 'wfi', 'sev'][k] if k < 5 else f'hint #{k}')

    def nop(self):    self.hint(0)
    def yield_(self): self.hint(1)
    def wfe(self):    self.hint(2)
    def wfi(self):    self.hint(3)
    def sev(self):    self.hint(4)

    def barrier(self, name, option=0xF):
        """DMB, DSB or ISB with a raw option (the assembler only knows the named ones)."""
        op = {'dsb': 4, 'dmb': 5, 'isb': 6}[name]
        self.emit(f'.inst.w 0xf3bf8f{op}{option:x}  @ {name} #{option}', 4)

    def dmb(self, option=0xF): self.barrier('dmb', option)
    def dsb(self, option=0xF): self.barrier('dsb', option)
    def isb(self, option=0xF): self.barrier('isb', option)

    def halt(self): self.emit('udf #0  @ halt')
    # UDF #1, not #0 (the halt): the golden model refuses it, so a test that runs one fails
    def trap(self): self.emit('udf #1  @ must never run')

    def b(self, label):           self.emit(f'b.n {label}')
    def bcond(self, cond, label): self.emit(f'b{cond}.n {label}')
    def bl(self, label):          self.emit(f'bl {label}', 4)

    # ---- helpers --------------------------------------------------------------------------

    def const(self, rd, value):
        """rd = value (32 bits), with MOVS/LSLS/ADDS (flags change)."""
        value &= 0xFFFFFFFF
        if value < 256:
            self.movs(rd, value)
            return
        if value == 0xFFFFFFFF:
            self.movs(rd, 0)
            self.dp('mvns', rd, rd)
            return
        bs = [value >> s & 0xFF for s in (24, 16, 8, 0)]
        while bs[0] == 0:
            bs.pop(0)
        self.movs(rd, bs[0])
        for b in bs[1:]:
            self.lsls_imm(rd, rd, 8)
            if b:
                self.adds_imm8(rd, b)

    def prologue(self, base=0x2000_0000):
        """r6 = base (results go there, 4 bytes at a time); r8-r12 = 8, 4, 2, 1, 0."""
        for reg, v in ((FLAG_N, 8), (FLAG_Z, 4), (FLAG_C, 2), (FLAG_V, 1), (ZERO, 0)):
            self.movs(0, v)
            self.mov_hi(reg, 0)
        self.const(6, base)

    def capture_flags(self, rd):
        """rd = N*8 + Z*4 + C*2 + V, without changing the flags (high-register ADD and MOV)."""
        self.mov_hi(rd, ZERO)
        for cond, reg in (('pl', FLAG_N), ('ne', FLAG_Z), ('cc', FLAG_C), ('vc', FLAG_V)):
            skip = self.fresh('f')
            self.bcond(cond, skip)
            self.add_hi(rd, reg)
            self.label(skip)

    def save(self, rt):
        """Store rt at [r6], and move r6 on (ADDS: the flags change)."""
        self.ldst_imm('str', rt, 6, 0)
        self.adds_imm8(6, 4)

    def save_flags(self, scratch=7):
        self.capture_flags(scratch)
        self.save(scratch)
