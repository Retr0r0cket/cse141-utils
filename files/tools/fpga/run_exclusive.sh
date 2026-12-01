#!/usr/bin/env bash
# Run a heavy job (synthesis, place and route, a netlist simulation, the official Docker
# build) only when no other one is running, in any worktree of this repository.
#
#   tools/fpga/run_exclusive.sh <command> [args...]      e.g. tools/fpga/run_exclusive.sh just fpga fmax 24 --jobs 4
#
# Diego's M1 MacBook Air has 8 GB: two place-and-route runs at once (or one beside Docker's
# VM) swap, and their timing is no longer comparable. So every worktree takes the same lock:
# flock(2) on heavy.flock in the repository's shared git directory. It waits for the lock,
# printing who holds it (heavy.what, beside it), then becomes the command (exec).
#
# test_all.sh, run_test_programs.py, fuzz_random_programs.py, area.sh and fmax.py run themselves
# through this, so it's only needed by hand for other commands. Outside a git repository (a
# scratch copy) they run without a lock.
#
# The kernel holds the lock for as long as any process has the lock file open: the command
# and every child that inherits its file descriptor (9). So the lock is never stale. It is
# released when the job really ends, however it ends (even kill -9), and not before: a child
# still running after its parent was killed keeps it. (A child that closes the file descriptors
# it inherits, as Python's subprocess does by default, doesn't keep it.)
#
# HEAVY_WAIT (seconds, default 7200) is the longest it waits before giving up (exit 75). A
# run_exclusive.sh run inside a heavy job (HEAVY_HELD is set) runs its command straight away.

set -u

if [ $# -lt 1 ]; then
  echo "usage: $0 <command> [args...]" >&2
  exit 2
fi

# Inside a heavy job already: this process holds the lock (file descriptor 9).
if [ -n "${HEAVY_HELD:-}" ]; then
  exec "$@"
fi

common=$(git rev-parse --git-common-dir 2>/dev/null) || {
  case "$*" in
    *test_all.sh*|*run_test_programs.py*|*fuzz_random_programs.py*|*area.sh*|*fmax.py*) export HEAVY_HELD=1; exec "$@" ;;
  esac
  echo "$0: not in a git repository" >&2; exit 2
}
common=$(cd "$common" && pwd)
label="$(date '+%a %H:%M') in $(basename "$(git rev-parse --show-toplevel)") ($(git rev-parse --abbrev-ref HEAD)), pid $$: $*"

exec 9>>"$common/heavy.flock" || exit 2

# Python takes the lock on the file descriptor it inherits (9). A flock belongs to the open
# file, not to the process, so the lock stays held after Python exits, by this shell and then
# by the command it becomes.
python3 - "$common/heavy.what" "$label" "${HEAVY_WAIT:-7200}" <<'EOF' || exit $?
import fcntl, os, sys, time

what, label, wait_max = sys.argv[1], sys.argv[2], float(sys.argv[3])
start, said = time.monotonic(), None
while True:
    try:
        fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
        break
    except BlockingIOError:
        pass
    try:
        holder = open(what).read().strip()
    except OSError:
        holder = '(unknown)'
    if holder != said:
        print(f'run_exclusive.sh: waiting for: {holder}', file=sys.stderr)
        said = holder
    waited = time.monotonic() - start
    if waited >= wait_max:
        print(f'run_exclusive.sh: gave up after {waited:.0f}s waiting for: {holder}', file=sys.stderr)
        sys.exit(75)
    time.sleep(1)

tmp = f'{what}.{os.getpid()}'
with open(tmp, 'w') as f:
    f.write(label + '\n')
os.replace(tmp, what)
if said is not None:
    print(f'run_exclusive.sh: got the lock after {time.monotonic() - start:.0f}s', file=sys.stderr)
EOF

export HEAVY_HELD=1
exec "$@"
