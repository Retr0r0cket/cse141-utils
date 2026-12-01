#!/usr/bin/env python3
"""Area, timing and the score.

    python3 tools/fpga <command> [args...]      (<command> --help for its own)
"""
import os
import sys

COMMANDS = {
    'area': ('area.sh', 'synthesize; the area, whole and per module'),
    'fmax': ('fmax.py', 'place and route seeds in parallel (--official: in the Linux container)'),
    'timing': ('analyze_timing.py', 'the slowest paths, or logic depth'),
    'score': ('compute_score.py', 'area x time^2'),
    'heavy': ('run_exclusive.sh', 'run a command under the one-heavy-job lock'),
}


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        print(__doc__)
        for name, (_, what) in COMMANDS.items():
            print(f'  {name:10} {what}')
        sys.exit(0 if sys.argv[1:] in (['-h'], ['--help']) else 2)
    script = os.path.join(here, COMMANDS[sys.argv[1]][0])
    runner = ['bash'] if script.endswith('.sh') else [sys.executable]
    os.execvp(runner[0], runner + [script] + sys.argv[2:])


if __name__ == '__main__':
    main()
