#!/usr/bin/env python3
"""Everything that tests the core.

    python3 tools/testing <command> [args...]      (<command> --help for its own)
"""
import os
import sys

COMMANDS = {
    'all': ('run/test_all.sh', 'the whole suite (just test-all)'),
    'programs': ('run/run_test_programs.py', 'every test program: RTL, restart, --ahb, --netlist'),
    'fuzz': ('fuzz/fuzz_random_programs.py', 'random programs against the model or another core'),
    'generate': ('generate/generate_programs.py', 'make stress/ and the expected files of custom/'),
    'model': ('model/check_golden_model.py', 'check the golden model'),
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
