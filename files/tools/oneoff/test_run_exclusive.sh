#!/usr/bin/env bash
# Tests for tools/fpga/run_exclusive.sh's lock, in a throwaway git repository, so they never touch this
# repository's lock (about 30 s):
#
#   tools/oneoff/test_run_exclusive.sh [run_exclusive.sh to test]      (default: tools/fpga/run_exclusive.sh)
set -u
H=${1:-$(dirname "$0")/../fpga/run_exclusive.sh}
H=$(cd "$(dirname "$H")" && pwd)/$(basename "$H")
T=$(mktemp -d "${TMPDIR:-/tmp}/heavytest.XXXXXX")
cd "$T" && git init -q repo && cd repo && git commit -q --allow-empty -m x
git worktree add -q ../wt 2>/dev/null
fails=0
ok()   { echo "ok    $*"; }
bad()  { echo "FAIL  $*"; fails=$((fails + 1)); }
now()  { perl -MTime::HiRes=time -e 'printf "%.2f\n", time'; }
# A job that notices another job inside the lock at the same time
JOB='mkdir "$0/inside" 2>/dev/null || echo OVERLAP >> "$0/log"; sleep "$1"; rmdir "$0/inside"; echo done >> "$0/log"'

# 1. Eight at once, from two worktrees: one at a time, and all of them run
: > "$T/log"
for i in 1 2 3 4 5 6 7 8; do
  if [ $((i % 2)) = 0 ]; then d=../wt; else d=.; fi
  (cd $d && "$H" sh -c "$JOB" "$T" 0.5 2>/dev/null) &
done
wait
n=$(grep -c done "$T/log"); o=$(grep -c OVERLAP "$T/log")
[ "$n" = 8 ] && [ "$o" = 0 ] && ok "8 concurrent jobs in 2 worktrees ran one at a time" || bad "8 concurrent: $n done, $o overlaps"

# 2. Issue #24 case 1, a lock left by a killed holder: two waiters take it in turn
"$H" sleep 30 & k=$!; sleep 1
disown $k                                      # (no "Killed: 9" from the shell)
: > "$T/log"
("$H" sh -c "$JOB" "$T" 2 2>/dev/null) & a=$!
("$H" sh -c "$JOB" "$T" 2 2>/dev/null) & b=$!
sleep 1; kill -9 $k; t0=$(now); wait $a $b; t1=$(now)
o=$(grep -c OVERLAP "$T/log"); n=$(grep -c done "$T/log")
dt=$(echo "$t1 - $t0" | bc)
[ "$o" = 0 ] && [ "$n" = 2 ] && [ "$(echo "$dt >= 3.9 && $dt < 8" | bc)" = 1 ] \
  && ok "holder killed with -9: the two waiters ran one after the other (${dt}s)" || bad "stale takeover: $n done, $o overlaps, ${dt}s"

# 3. Issue #24 case 2: run_exclusive.sh's process killed with -9 while its child still runs: the lock is
#    held until the child ends
"$H" sh -c 'sleep 4 & wait' & k=$!; sleep 1; disown $k
kill -9 $k; t0=$(now)
"$H" true 2>/dev/null; t1=$(now)
dt=$(echo "$t1 - $t0" | bc)
[ "$(echo "$dt >= 2.5" | bc)" = 1 ] && ok "a surviving child keeps the lock (next job waited ${dt}s)" || bad "child didn't keep the lock: waited ${dt}s"

# 4. Issue #24 case 3: killed while taking the lock: the next one doesn't wait
"$H" sleep 30 & k=$!; disown $k; kill -9 $k 2>/dev/null; sleep 0.2
t0=$(now); HEAVY_WAIT=20 "$H" true; r=$?; t1=$(now)
dt=$(echo "$t1 - $t0" | bc)
[ $r = 0 ] && [ "$(echo "$dt < 3" | bc)" = 1 ] && ok "killed right after starting: next job ran at once (${dt}s)" || bad "after a kill at start: exit $r, ${dt}s"

# 5. HEAVY_WAIT runs out: exit 75, the command never runs, and it names the holder
"$H" sleep 6 & k=$!; sleep 1
msg=$(HEAVY_WAIT=2 "$H" touch "$T/ran" 2>&1); r=$?
[ $r = 75 ] && [ ! -e "$T/ran" ] && echo "$msg" | grep -q "waiting for: .*sleep 6" \
  && ok "HEAVY_WAIT: exit 75, command not run, names the holder" || bad "HEAVY_WAIT: exit $r; $msg"
kill $k; wait $k 2>/dev/null

# 6. The command's exit status, and its PID (exec): the PID in heavy.what is the job's own
"$H" sh -c 'exit 3'; r=$?
[ $r = 3 ] && ok "passes the exit status through" || bad "exit status: $r"
"$H" sh -c 'echo $$ > "$0/jobpid"; sleep 1' "$T" & k=$!; sleep 0.5
w=$(cat .git/heavy.what); wait $k
case "$w" in *"pid $(cat "$T/jobpid"):"*) ok "heavy.what names the job's own PID ($w)";; *) bad "heavy.what: '$w' vs job pid $(cat "$T/jobpid")";; esac

# 7. Nested run_exclusive.sh inside a heavy job doesn't deadlock
HEAVY_WAIT=3 "$H" sh -c "\"$H\" true"; r=$?
[ $r = 0 ] && ok "nested run_exclusive.sh runs at once" || bad "nested: exit $r"

# 8. Killed (SIGTERM) while waiting: gives up, and the holder keeps the lock
"$H" sleep 3 & k=$!; sleep 0.5
"$H" touch "$T/ran2" 2>/dev/null & w=$!; sleep 1; kill -TERM $w; wait $w 2>/dev/null; r=$?
"$H" true; t=$?
wait $k
[ $r != 0 ] && [ ! -e "$T/ran2" ] && [ $t = 0 ] && ok "SIGTERM while waiting: exits (status $r), command not run" || bad "SIGTERM while waiting: $r"

# 9. Outside a git repository
(cd / && "$H" true 2>/dev/null); r=$?
[ $r = 2 ] && ok "outside a repository: exit 2" || bad "outside a repository: exit $r"

rm -rf "$T"
echo "$fails failed"
exit $fails
